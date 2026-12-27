#pragma once
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct SZEngine SZEngine;
typedef void (*SZOutput)(void *context, const char *bytes, size_t count);
// Synchronous callback. Return y/n/a/s/u/q as one ASCII character.
typedef int (*SZOverwrite)(void *context, const char *prompt, size_t count);
SZEngine *sz_create(void);
void sz_free(SZEngine *engine);
void sz_cancel(SZEngine *engine);
int sz_toggle_pause(SZEngine *engine);
void sz_resume(SZEngine *engine);
void sz_set_background(SZEngine *engine, int enabled);
// A checkpoint spans related operations, including gaps between subprocesses.
uint64_t sz_generation(SZEngine *engine);
int sz_run_checked(SZEngine *engine, uint64_t generation, char *const argv[],
                   const char *cwd, const char *password, SZOutput output, void *context);
int sz_run_interactive(SZEngine *engine, uint64_t generation, char *const argv[],
                       const char *cwd, const char *password, SZOutput output,
                       SZOverwrite overwrite, void *context);
// Synchronous. Returns a 7-Zip status or a negated POSIX error.
int sz_run(SZEngine *engine, char *const argv[], const char *cwd,
           const char *password, SZOutput output, void *context);

#ifdef __cplusplus
}
#endif
