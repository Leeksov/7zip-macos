#define __STDC_WANT_LIB_EXT1__ 1
#include "Engine.h"
#include <cerrno>
#include <csignal>
#include <cstring>
#include <mutex>
#include <spawn.h>
#include <string>
#include <string_view>
#include <sys/resource.h>
#include <sys/socket.h>
#include <sys/wait.h>
#include <unistd.h>
#include <vector>
#include <crt_externs.h>

struct SZEngine {
    std::mutex job, state;
    pid_t pid = -1;
    bool paused = false, cancelling = false, background = false;
    int interactiveInput = -1;
    uint64_t generation = 0;
};

SZEngine *sz_create() { return new SZEngine; }
void sz_free(SZEngine *engine) { delete engine; }

uint64_t sz_generation(SZEngine *engine) {
    std::lock_guard<std::mutex> lock(engine->state);
    return engine->generation;
}

// Both signaling and reaping are protected by state. The PID cannot be
// recycled while another thread is about to send a signal.
int sz_toggle_pause(SZEngine *engine) {
    std::lock_guard<std::mutex> lock(engine->state);
    if (engine->pid <= 0 || engine->cancelling) return 0;
    if (kill(engine->pid, engine->paused ? SIGCONT : SIGSTOP) == 0)
        engine->paused = !engine->paused;
    return engine->paused;
}

void sz_set_background(SZEngine *engine, int enabled) {
    std::lock_guard<std::mutex> lock(engine->state);
    engine->background = enabled != 0;
    if (engine->pid > 0)
        setpriority(PRIO_DARWIN_PROCESS, engine->pid, enabled ? PRIO_DARWIN_BG : 0);
}

void sz_resume(SZEngine *engine) {
    std::lock_guard<std::mutex> lock(engine->state);
    if (engine->pid > 0 && engine->paused && kill(engine->pid, SIGCONT) == 0)
        engine->paused = false;
}

void sz_cancel(SZEngine *engine) {
    std::lock_guard<std::mutex> lock(engine->state);
    ++engine->generation;
    // Allow the console engine to remove temporary files on interruption.
    if (engine->interactiveInput >= 0) shutdown(engine->interactiveInput, SHUT_WR);
    if (engine->pid > 0) {
        engine->cancelling = true;
        if (engine->paused) kill(engine->pid, SIGCONT);
        engine->paused = false;
        kill(engine->pid, SIGINT);
    }
}

namespace {
struct Pipe {
    int fd[2] = {-1,-1};
    void closeEnd(int index) {
        if (fd[index] >= 0) close(fd[index]);
        fd[index] = -1;
    }
    ~Pipe() { closeEnd(0); closeEnd(1); }
};

// The console flushes each question before reading a single line. An encrypted
// ZIP may ask to replace a file *before* asking for the password. Supplying
// both answers in advance could turn a one-character password into consent.
struct Dialogue {
    static constexpr std::string_view passwordPrompt = "\nEnter password:";
    static constexpr std::string_view header = "\nWould you like to replace the existing file:\n";
    static constexpr std::string_view choices =
        "\n? (Y)es / (N)o / (A)lways / (S)kip all / A(u)to rename all / (Q)uit? ";
    std::string pending;

    bool endsWith(std::string_view suffix) const {
        return pending.size() >= suffix.size() &&
            pending.compare(pending.size() - suffix.size(), suffix.size(), suffix) == 0;
    }

    void consume(int fd, const char *data, size_t size, const char *password,
                 SZOverwrite ask, void *context) {
        pending.append(data, size);
        // Keep enough history for both paths and their metadata across reads.
        if (pending.size() > 131072) pending.erase(0, pending.size() - 65536);
        char line[2048];
        size_t length = 0;
        if (endsWith(passwordPrompt)) {
            if (!password || !*password) {
                shutdown(fd, SHUT_WR);
                return;
            }
            length = strlen(password);
            memcpy(line, password, length);
        } else if (endsWith(choices)) {
            const auto start = pending.rfind(header);
            int answer = 'q';
            if (start != std::string::npos) {
                const auto end = pending.size() - choices.size();
                if (end > start + header.size())
                    answer = ask(context, pending.data() + start + 1, end - start - 1);
            }
            line[length++] = answer > 0 && answer < 128 && strchr("ynasuq", answer)
                ? static_cast<char>(answer) : 'q';
        } else {
            return;
        }
        pending.clear();
        line[length++] = '\n';
        ssize_t sent;
        do { sent = send(fd, line, length, MSG_DONTWAIT); } while (sent < 0 && errno == EINTR);
        memset_s(line, sizeof(line), 0, sizeof(line));
        if (sent != static_cast<ssize_t>(length)) shutdown(fd, SHUT_WR);
    }
};

struct Spawn {
    posix_spawn_file_actions_t actions = nullptr;
    posix_spawnattr_t attrs = nullptr;
    ~Spawn() {
        if (actions) posix_spawn_file_actions_destroy(&actions);
        if (attrs) posix_spawnattr_destroy(&attrs);
    }
};
}

int sz_run(SZEngine *engine, char *const argv[], const char *cwd,
           const char *password, SZOutput output, void *context) {
    return sz_run_checked(engine, sz_generation(engine), argv, cwd, password, output, context);
}

int sz_run_checked(SZEngine *engine, uint64_t generation, char *const argv[],
                   const char *cwd, const char *password, SZOutput output, void *context) {
    return sz_run_interactive(engine, generation, argv, cwd, password, output, nullptr, context);
}

int sz_run_interactive(SZEngine *engine, uint64_t generation, char *const argv[],
                       const char *cwd, const char *password, SZOutput output,
                       SZOverwrite overwrite, void *context) {
    std::lock_guard<std::mutex> job(engine->job);
    Pipe input, result;
    if (password && (strlen(password) > 2047 || strpbrk(password, "\r\n"))) return -EINVAL;
    if (pipe(result.fd)) return -errno;
    if (overwrite) {
        // Suppress SIGPIPE locally if cancellation closes the channel mid-dialogue.
        int enabled = 1;
        if (socketpair(AF_UNIX, SOCK_STREAM, 0, input.fd) ||
            setsockopt(input.fd[1], SOL_SOCKET, SO_NOSIGPIPE, &enabled, sizeof(enabled)))
            return -errno;
    } else if (pipe(input.fd)) return -errno;

    // Header-encrypted updates can prompt once to open and again to write.
    // Preload before spawning so the reader cannot disappear during write.
    if (!overwrite && password && *password) {
        size_t length = strlen(password);
        std::vector<char> lines(2 * (length + 1), '\n');
        memcpy(lines.data(), password, length);
        memcpy(lines.data()+length+1, password, length);
        ssize_t written;
        do { written = write(input.fd[1], lines.data(), lines.size()); }
        while (written < 0 && errno == EINTR);
        int error = written < 0 ? errno : 0;
        memset_s(lines.data(), lines.size(), 0, lines.size());
        if (error || size_t(written) != lines.size()) return error ? -error : -EIO;
    }
    if (!overwrite) input.closeEnd(1);

    Spawn spawn;
    auto actions = &spawn.actions;
    int err;
    if ((err = posix_spawn_file_actions_init(actions)) ||
        (err = posix_spawnattr_init(&spawn.attrs)) ||
        (err = posix_spawnattr_setflags(&spawn.attrs, POSIX_SPAWN_CLOEXEC_DEFAULT)) ||
        (err = posix_spawn_file_actions_addchdir_np(actions, cwd)) ||
        (err = posix_spawn_file_actions_adddup2(actions, input.fd[0], STDIN_FILENO)) ||
        (err = posix_spawn_file_actions_adddup2(actions, result.fd[1], STDOUT_FILENO)) ||
        (err = posix_spawn_file_actions_adddup2(actions, result.fd[1], STDERR_FILENO)))
        return -err;
    {
        std::lock_guard<std::mutex> lock(engine->state);
        if (generation != engine->generation) return 255;
        pid_t child;
        err = posix_spawn(&child, argv[0], actions, &spawn.attrs, argv, *_NSGetEnviron());
        if (err) return -err;
        engine->pid = child;
        if (engine->background) setpriority(PRIO_DARWIN_PROCESS, child, PRIO_DARWIN_BG);
        engine->cancelling = false;
        engine->interactiveInput = input.fd[1];
    }
    input.closeEnd(0);
    result.closeEnd(1);
    Dialogue dialogue;
    char buffer[16384];
    for (;;) {
        ssize_t n = read(result.fd[0], buffer, sizeof(buffer));
        if (n > 0) {
            output(context, buffer, size_t(n));
            if (overwrite && generation == sz_generation(engine))
                dialogue.consume(input.fd[1], buffer, size_t(n), password, overwrite, context);
        } else if (n == 0) break;
        else if (errno != EINTR) { err = errno; break; }
    }
    result.closeEnd(0);
    std::lock_guard<std::mutex> lock(engine->state);
    // A stop may arrive between the child's last close and exit.
    if (engine->paused) kill(engine->pid, SIGCONT);
    engine->paused = false;
    int status;
    while (waitpid(engine->pid, &status, 0) < 0) {
        if (errno != EINTR) { err = errno; break; }
    }
    engine->pid = -1;
    engine->interactiveInput = -1;
    if (generation != engine->generation) return 255;
    if (err) return -err;
    if (WIFEXITED(status)) return WEXITSTATUS(status);
    if (WIFSIGNALED(status)) return 128 + WTERMSIG(status);
    return -EIO;
}
