#define __STDC_WANT_LIB_EXT1__ 1
#include "Engine.h"
#include <cerrno>
#include <csignal>
#include <cstring>
#include <mutex>
#include <spawn.h>
#include <sys/wait.h>
#include <unistd.h>
#include <vector>
#include <crt_externs.h>

struct SZEngine {
    std::mutex job, state;
    pid_t pid = -1;
    uint64_t generation = 0;
};

SZEngine *sz_create() { return new SZEngine; }
void sz_free(SZEngine *engine) { delete engine; }

uint64_t sz_generation(SZEngine *engine) {
    std::lock_guard<std::mutex> lock(engine->state);
    return engine->generation;
}

void sz_cancel(SZEngine *engine) {
    std::lock_guard<std::mutex> lock(engine->state);
    ++engine->generation;
    // Allow the console engine to remove temporary files on interruption.
    if (engine->pid > 0) kill(engine->pid, SIGINT);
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
    std::lock_guard<std::mutex> job(engine->job);
    Pipe input, result;
    if (pipe(input.fd) || pipe(result.fd)) return -errno;

    // Header-encrypted updates can prompt once to open and again to write.
    // Preload before spawning so the reader cannot disappear during write.
    if (password && *password) {
        size_t length = strlen(password);
        if (length > 2047 || strpbrk(password, "\r\n")) return -EINVAL;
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
    input.closeEnd(1);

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
    }
    input.closeEnd(0);
    result.closeEnd(1);
    char buffer[16384];
    for (;;) {
        ssize_t n = read(result.fd[0], buffer, sizeof(buffer));
        if (n > 0) output(context, buffer, size_t(n));
        else if (n == 0) break;
        else if (errno != EINTR) { err = errno; break; }
    }
    result.closeEnd(0);
    std::lock_guard<std::mutex> lock(engine->state);
    int status;
    while (waitpid(engine->pid, &status, 0) < 0) {
        if (errno != EINTR) { err = errno; break; }
    }
    engine->pid = -1;
    if (generation != engine->generation) return 255;
    if (err) return -err;
    if (WIFEXITED(status)) return WEXITSTATUS(status);
    if (WIFSIGNALED(status)) return 128 + WTERMSIG(status);
    return -EIO;
}
