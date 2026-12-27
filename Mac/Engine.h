#pragma once
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct SZEngine SZEngine;
typedef void (*SZOutput)(void *context, const char *bytes, size_t count);
SZEngine *sz_create(void);
void sz_free(SZEngine *engine);
void sz_cancel(SZEngine *engine);
// A checkpoint spans related operations, including gaps between subprocesses.
uint64_t sz_generation(SZEngine *engine);
int sz_run_checked(SZEngine *engine, uint64_t generation, char *const argv[],
                   const char *cwd, const char *password, SZOutput output, void *context);
// Synchronous. Returns a 7-Zip status or a negated POSIX error.
int sz_run(SZEngine *engine, char *const argv[], const char *cwd,
           const char *password, SZOutput output, void *context);

#ifdef __cplusplus
}
#endif
