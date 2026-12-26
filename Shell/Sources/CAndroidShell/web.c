// The web's half of the shell's C (WebAssembly in a browser, `Web/`): what
// the renderer needs of `shim.c`'s Android half, the few SDL calls it makes
// answered over WASI and the page, and the Swift concurrency runtime's jobs
// run between frames.
//
// There is no SDL here: SDL3 has no WASI port, and a browser page needs
// little of it. The renderer keeps naming SDL's types and calling these
// functions (loading a file, listing a folder, the clock), so they are
// defined here with SDL's own signatures and nothing in Swift changes.
#ifdef __wasi__
#include "include/CAndroidShell.h"
#include <dirent.h>
#include <errno.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <time.h>

const char *ska_log_tag = "SpriteKit";

/* Standard error is the browser's console (the host's WASI). */
void ska_log(int priority, const char *tag, const char *message) {
    const char *level = priority >= ANDROID_LOG_ERROR ? "E" : priority >= ANDROID_LOG_WARN ? "W" : "I";
    fprintf(stderr, "%s %s: %s\n", level, tag, message);
    fflush(stderr);
}

/* No properties on the web: a run is configured by the page's URL
   (`ShellArguments`, from `?args=`). */
int ska_property(const char *name, char *out, int capacity) {
    (void)name;
    if (capacity > 0) { out[0] = '\0'; }
    return 0;
}

int64_t ska_monotonic_ns(void) {
    struct timespec now;
    clock_gettime(CLOCK_MONOTONIC, &now);
    return (int64_t)now.tv_sec * 1000000000 + now.tv_nsec;
}

/* One context, on the frame thread: a browser shares none with another. */
void *ska_gl_share_create(void) { return NULL; }
int ska_gl_share_make_current(void *share) { (void)share; return 0; }
void ska_gl_share_release(void *share) { (void)share; }
void ska_gl_share_destroy(void *share) { (void)share; }

/* No libdispatch: `DispatchQueue` is WASIDispatch's, run by the shell. */
bool ska_owns_main_queue(void) { return false; }
void ska_drain_main_queue(void) {}

// MARK: - The concurrency runtime's executors

/* As `shim.c` explains: the runtime's SerialExecutorRef, and the main
   executor's hook, which wasm links statically by name. */
typedef struct {
    const void *identity;
    uintptr_t implementation;
} SkaExecutorRef;

typedef SkaExecutorRef (__attribute__((swiftcall)) *SkaGetMainOriginal)(void);
typedef SkaExecutorRef (__attribute__((swiftcall)) *SkaGetMainHook)(SkaGetMainOriginal);
extern SkaGetMainHook swift_task_getMainExecutor_hook;

static SkaExecutorRef ska_main_executor;

static SkaExecutorRef __attribute__((swiftcall))
ska_get_main_executor(SkaGetMainOriginal original) {
    (void)original;
    return ska_main_executor;
}

/* The global executor's jobs (a `Task`'s, and `Task.sleep`'s wake-ups),
   which WASI's cooperative executor would run only from an `async` main
   that never returns. Kept here (the wake-ups without threads through
   `GlobalExecutor.swift`, for no hook sees them) and, without threads, run by
   `ska_web_run_jobs` between frames, as the frame loop runs the main
   actor's. With threads (`_REENTRANT`, `-pthread`) the runtime is the
   multithreaded one with these hooks as its global executor
   (`Web/Scripts/threads-sdk.sh`), and the jobs run on threads of their own,
   as libdispatch's global queues run them elsewhere. */
typedef struct SkaJob SkaJob;
typedef void (__attribute__((swiftcall)) *SkaEnqueueOriginal)(SkaJob *);
typedef void (__attribute__((swiftcall)) *SkaEnqueueHook)(SkaJob *, SkaEnqueueOriginal);
typedef void (__attribute__((swiftcall)) *SkaDelayOriginal)(unsigned long long, SkaJob *);
typedef void (__attribute__((swiftcall)) *SkaDelayHook)(unsigned long long, SkaJob *, SkaDelayOriginal);
typedef void (__attribute__((swiftcall)) *SkaDeadlineOriginal)(long long, long long, long long, long long, int, SkaJob *);
typedef void (__attribute__((swiftcall)) *SkaDeadlineHook)(long long, long long, long long, long long, int, SkaJob *, SkaDeadlineOriginal);
extern SkaEnqueueHook swift_task_enqueueGlobal_hook;
extern SkaDelayHook swift_task_enqueueGlobalWithDelay_hook;
extern SkaDeadlineHook swift_task_enqueueGlobalWithDeadline_hook;
extern void __attribute__((swiftcall)) swift_job_run(SkaJob *job, SkaExecutorRef executor);

typedef struct {
    SkaJob *job;
    int64_t due; /* ska_monotonic_ns; 0 for now */
} SkaPending;

static SkaPending *ska_jobs;
static size_t ska_job_count, ska_job_capacity;

#ifdef _REENTRANT
#include <pthread.h>
static pthread_mutex_t ska_jobs_lock = PTHREAD_MUTEX_INITIALIZER;
static pthread_cond_t ska_jobs_changed = PTHREAD_COND_INITIALIZER;
static int ska_job_threads;
/* Enough for a game's tasks; the host's pool has a worker for each
   (`Web/Host/src/threads.ts`). */
#define SKA_JOB_THREADS 2
static void *ska_job_thread(void *unused);
#endif

static void ska_push_job_locked(SkaJob *job, int64_t due);

static void ska_push_job(SkaJob *job, int64_t due) {
#ifdef _REENTRANT
    pthread_mutex_lock(&ska_jobs_lock);
    ska_push_job_locked(job, due);
    if (ska_job_threads < SKA_JOB_THREADS) {
        pthread_t thread;
        if (pthread_create(&thread, NULL, ska_job_thread, NULL) == 0) {
            pthread_detach(thread);
            ska_job_threads++;
        }
    }
    pthread_cond_broadcast(&ska_jobs_changed);
    pthread_mutex_unlock(&ska_jobs_lock);
#else
    ska_push_job_locked(job, due);
#endif
}

static void ska_push_job_locked(SkaJob *job, int64_t due) {
    if (ska_job_count == ska_job_capacity) {
        size_t capacity = ska_job_capacity ? ska_job_capacity * 2 : 64;
        SkaPending *grown = realloc(ska_jobs, capacity * sizeof *grown);
        if (!grown) { abort(); }
        ska_jobs = grown;
        ska_job_capacity = capacity;
    }
    ska_jobs[ska_job_count++] = (SkaPending){ job, due };
}

/* A wait too long to count never ends. */
static int64_t ska_due_after(uint64_t delay) {
    int64_t now = ska_monotonic_ns();
    return delay < (uint64_t)(INT64_MAX - now) ? now + (int64_t)delay : INT64_MAX;
}

void ska_web_enqueue_job(void *job, uint64_t delay) {
    ska_push_job(job, delay ? ska_due_after(delay) : 0);
}

static void __attribute__((swiftcall)) ska_enqueue_global(SkaJob *job, SkaEnqueueOriginal original) {
    (void)original;
    ska_push_job(job, 0);
}

static void __attribute__((swiftcall))
ska_enqueue_global_with_delay(unsigned long long delay, SkaJob *job, SkaDelayOriginal original) {
    (void)original;
    ska_push_job(job, ska_due_after(delay));
}

/* Both of Swift's clocks are CLOCK_MONOTONIC on WASI. */
static void __attribute__((swiftcall))
ska_enqueue_global_with_deadline(long long sec, long long nsec, long long tsec, long long tnsec, int clock,
                                 SkaJob *job, SkaDeadlineOriginal original) {
    (void)tsec; (void)tnsec; (void)clock; (void)original;
    ska_push_job(job, (int64_t)sec * 1000000000 + nsec);
}

int ska_set_main_executor(const void *identity, uintptr_t implementation) {
    ska_main_executor.identity = identity;
    ska_main_executor.implementation = implementation;
    swift_task_getMainExecutor_hook = ska_get_main_executor;
    swift_task_enqueueGlobal_hook = ska_enqueue_global;
    swift_task_enqueueGlobalWithDelay_hook = ska_enqueue_global_with_delay;
    swift_task_enqueueGlobalWithDeadline_hook = ska_enqueue_global_with_deadline;
    return 1;
}

#ifdef _REENTRANT
/* Takes the first job that's due, waiting until one is. */
static void *ska_job_thread(void *unused) {
    (void)unused;
    SkaExecutorRef generic = { NULL, 0 };
    pthread_mutex_lock(&ska_jobs_lock);
    for (;;) {
        int64_t now = ska_monotonic_ns(), earliest = INT64_MAX;
        SkaJob *job = NULL;
        for (size_t index = 0; index < ska_job_count; index++) {
            if (ska_jobs[index].due <= now) {
                job = ska_jobs[index].job;
                memmove(&ska_jobs[index], &ska_jobs[index + 1], (ska_job_count - index - 1) * sizeof *ska_jobs);
                ska_job_count--;
                break;
            }
            if (ska_jobs[index].due < earliest) { earliest = ska_jobs[index].due; }
        }
        if (job) {
            pthread_mutex_unlock(&ska_jobs_lock);
            swift_job_run(job, generic);
            pthread_mutex_lock(&ska_jobs_lock);
        } else if (earliest == INT64_MAX) {
            pthread_cond_wait(&ska_jobs_changed, &ska_jobs_lock);
        } else {
            /* The condition's clock is the wall clock: the wait, from now. */
            struct timespec until;
            clock_gettime(CLOCK_REALTIME, &until);
            int64_t at = (int64_t)until.tv_sec * 1000000000 + until.tv_nsec + (earliest - now);
            until.tv_sec = at / 1000000000;
            until.tv_nsec = at % 1000000000;
            pthread_cond_timedwait(&ska_jobs_changed, &ska_jobs_lock, &until);
        }
    }
    return NULL;
}

/* The jobs run on their own threads. */
int ska_web_run_jobs(void) { return 0; }
#else
int ska_web_run_jobs(void) {
    if (ska_job_count == 0) { return 0; }
    int64_t now = ska_monotonic_ns();
    /* Take what's due out first: a job may enqueue more as it runs. */
    size_t due = 0;
    SkaJob *ready[256];
    for (size_t index = 0; index < ska_job_count && due < 256;) {
        if (ska_jobs[index].due <= now) {
            ready[due++] = ska_jobs[index].job;
            memmove(&ska_jobs[index], &ska_jobs[index + 1], (ska_job_count - index - 1) * sizeof *ska_jobs);
            ska_job_count--;
        } else {
            index++;
        }
    }
    SkaExecutorRef generic = { NULL, 0 };
    for (size_t index = 0; index < due; index++) { swift_job_run(ready[index], generic); }
    return (int)due;
}
#endif

// MARK: - SDL, as far as the renderer reaches

/* Each thread's own, as SDL's is. */
static _Thread_local char ska_sdl_error[256];

const char *SDL_GetError(void) { return ska_sdl_error; }

void SDL_free(void *memory) { free(memory); }

Uint64 SDL_GetTicksNS(void) {
    static int64_t start;
    if (!start) { start = ska_monotonic_ns(); }
    return (Uint64)(ska_monotonic_ns() - start);
}

/* The page's devicePixelRatio. */
float SDL_GetWindowDisplayScale(SDL_Window *window) {
    (void)window;
    float scale = ska_web_display_scale();
    return scale > 0 ? scale : 1;
}

bool SDL_GL_SwapWindow(SDL_Window *window) {
    (void)window;
    return true;
}

/* `path` from the file system's root, where the game's files are: into
   `out` when it's relative, else `path` itself. wasi-libc resolves a
   relative path in one static buffer every thread shares (posix.c's
   `find_relpath`), so with threads two opens at once could each open the
   other's file: a page of art read as another's. An absolute path never
   touches that buffer. */
static const char *ska_absolute(const char *path, char *out, size_t size) {
    if (path[0] == '/') { return path; }
    if (path[0] == 0 || strcmp(path, ".") == 0) { return "/"; }
    if (path[0] == '.' && path[1] == '/') { path += 2; }
    if ((size_t)snprintf(out, size, "/%s", path) >= size) { return NULL; }
    return out;
}

void *SDL_LoadFile(const char *file, size_t *datasize) {
    if (datasize) { *datasize = 0; }
    char absolute[1024];
    const char *opened = ska_absolute(file, absolute, sizeof absolute);
    FILE *stream = opened ? fopen(opened, "rb") : NULL;
    if (!stream) {
        snprintf(ska_sdl_error, sizeof ska_sdl_error, "Couldn't open %s: %s", file, strerror(errno));
        return NULL;
    }
    size_t capacity = 64 * 1024, size = 0;
    unsigned char *bytes = malloc(capacity + 1);
    while (bytes) {
        size_t read = fread(bytes + size, 1, capacity - size, stream);
        size += read;
        if (read == 0) { break; }
        if (size == capacity) {
            capacity *= 2;
            unsigned char *grown = realloc(bytes, capacity + 1);
            if (!grown) { free(bytes); bytes = NULL; break; }
            bytes = grown;
        }
    }
    int failed = ferror(stream) ? errno : 0;
    fclose(stream);
    if (!bytes) {
        snprintf(ska_sdl_error, sizeof ska_sdl_error, "Out of memory reading %s", file);
        return NULL;
    }
    if (failed && size == 0) {
        free(bytes);
        snprintf(ska_sdl_error, sizeof ska_sdl_error, "Couldn't read %s: %s", file, strerror(failed));
        return NULL;
    }
    bytes[size] = 0;
    if (datasize) { *datasize = size; }
    return bytes;
}

bool SDL_EnumerateDirectory(const char *path, SDL_EnumerateDirectoryCallback callback, void *userdata) {
    char absolute[1024];
    const char *opened = ska_absolute(path, absolute, sizeof absolute);
    DIR *directory = opened ? opendir(opened) : NULL;
    if (!directory) {
        snprintf(ska_sdl_error, sizeof ska_sdl_error, "Couldn't open directory %s", path);
        return false;
    }
    struct dirent *entry;
    while ((entry = readdir(directory)) != NULL) {
        if (strcmp(entry->d_name, ".") == 0 || strcmp(entry->d_name, "..") == 0) { continue; }
        if (callback(userdata, path, entry->d_name) != SDL_ENUM_CONTINUE) { break; }
    }
    closedir(directory);
    return true;
}

/* The folder's own entries, in one allocation SDL_free releases, as SDL's
   is. The renderer passes no pattern and keeps only direct entries. */
char **SDL_GlobDirectory(const char *path, const char *pattern, SDL_GlobFlags flags, int *count) {
    (void)pattern; (void)flags;
    if (count) { *count = 0; }
    char absolute[1024];
    const char *opened = ska_absolute(path, absolute, sizeof absolute);
    DIR *directory = opened ? opendir(opened) : NULL;
    if (!directory) { return NULL; }
    size_t entries = 0, text = 0;
    struct dirent *entry;
    while ((entry = readdir(directory)) != NULL) {
        if (strcmp(entry->d_name, ".") == 0 || strcmp(entry->d_name, "..") == 0) { continue; }
        entries++;
        text += strlen(entry->d_name) + 1;
    }
    rewinddir(directory);
    char **list = malloc((entries + 1) * sizeof *list + text);
    if (!list) { closedir(directory); return NULL; }
    char *at = (char *)(list + entries + 1);
    size_t index = 0;
    while ((entry = readdir(directory)) != NULL && index < entries) {
        if (strcmp(entry->d_name, ".") == 0 || strcmp(entry->d_name, "..") == 0) { continue; }
        size_t length = strlen(entry->d_name) + 1;
        memcpy(at, entry->d_name, length);
        list[index++] = at;
        at += length;
    }
    list[index] = NULL;
    closedir(directory);
    if (count) { *count = (int)index; }
    return list;
}

/* The page keeps what the game saves (`Web/Host`, `storage.ts`). */
char *SDL_GetPrefPath(const char *org, const char *app) {
    (void)org; (void)app;
    mkdir("/data", 0755);
    return strdup("/data/");
}

/* navigator.languages, as SDL's locales: one allocation, as SDL's is. */
SDL_Locale **SDL_GetPreferredLocales(int *count) {
    if (count) { *count = 0; }
    char languages[512];
    int length = ska_web_languages(languages, (int)sizeof languages);
    if (length <= 0) { return NULL; }
    if (length >= (int)sizeof languages) { length = (int)sizeof languages - 1; }
    languages[length] = '\0';
    size_t entries = 1;
    for (int index = 0; index < length; index++) { if (languages[index] == ',') { entries++; } }
    SDL_Locale **list = malloc((entries + 1) * sizeof *list + entries * sizeof(SDL_Locale) + (size_t)length + 1);
    if (!list) { return NULL; }
    SDL_Locale *locales = (SDL_Locale *)(list + entries + 1);
    char *text = (char *)(locales + entries);
    memcpy(text, languages, (size_t)length + 1);
    size_t found = 0;
    for (char *tag = strtok(text, ","); tag && found < entries; tag = strtok(NULL, ",")) {
        /* SDL splits a tag into its language and country: `pt-BR`. */
        char *country = strchr(tag, '-');
        if (country) { *country++ = '\0'; }
        locales[found] = (SDL_Locale){ tag, country };
        list[found] = &locales[found];
        found++;
    }
    list[found] = NULL;
    if (count) { *count = (int)found; }
    return list;
}

/* The page's gamepads come in as events (`Web/Host`); nothing to open. */
SDL_Gamepad *SDL_OpenGamepad(SDL_JoystickID instance_id) {
    (void)instance_id;
    return NULL;
}

void SDL_CloseGamepad(SDL_Gamepad *gamepad) { (void)gamepad; }
#endif /* __wasi__ */
