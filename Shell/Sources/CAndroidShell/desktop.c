// The desktop's half of the shell's C (Windows, through SDL3 and ANGLE):
// what the frame thread and the renderer need of `shim.c`'s Android half.
// The web's is `web.c`.
#if !defined(__ANDROID__) && !defined(__wasi__)
#include "include/CAndroidShell.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#ifdef _WIN32
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#else
#include <dlfcn.h>
#endif

const char *ska_log_tag = "SpriteKit";

void ska_log(int priority, const char *tag, const char *message) {
    const char *level = priority >= ANDROID_LOG_ERROR ? "E" : priority >= ANDROID_LOG_WARN ? "W" : "I";
    fprintf(stderr, "%s %s: %s\n", level, tag, message);
    fflush(stderr);
}

/* What a property is on Android is an environment variable here:
   `debug.<app>.slowdown` is SKA_DEBUG_<APP>_SLOWDOWN. */
int ska_property(const char *name, char *out, int capacity) {
    if (capacity <= 0) { return 0; }
    out[0] = '\0';
    char variable[256] = "SKA_";
    size_t at = 4;
    for (const char *c = name; *c && at < sizeof variable - 1; c++, at++) {
        char ch = *c;
        if (ch >= 'a' && ch <= 'z') { ch = (char)(ch - 'a' + 'A'); }
        else if (!((ch >= 'A' && ch <= 'Z') || (ch >= '0' && ch <= '9'))) { ch = '_'; }
        variable[at] = ch;
    }
    variable[at] = '\0';
    const char *value = getenv(variable);
    if (!value) { return 0; }
    int length = (int)strlen(value);
    if (length >= capacity) { length = capacity - 1; }
    memcpy(out, value, (size_t)length);
    out[length] = '\0';
    return length;
}

/* A symbol of one of the toolchain's runtime libraries, by name. */
static void *ska_runtime_symbol(const char *library, const char *name) {
#ifdef _WIN32
    HMODULE module = GetModuleHandleA(library);
    if (!module) { module = LoadLibraryA(library); }
    return module ? (void *)GetProcAddress(module, name) : NULL;
#else
    (void)library;
    return dlsym(RTLD_DEFAULT, name);
#endif
}

/* As `shim.c` explains. */
typedef struct {
    const void *identity;
    uintptr_t implementation;
} SkaExecutorRef;

typedef SkaExecutorRef (__attribute__((swiftcall)) *SkaGetMainOriginal)(void);
typedef SkaExecutorRef (__attribute__((swiftcall)) *SkaGetMainHook)(SkaGetMainOriginal);

static SkaExecutorRef ska_main_executor;

static SkaExecutorRef __attribute__((swiftcall))
ska_get_main_executor(SkaGetMainOriginal original) {
    (void)original;
    return ska_main_executor;
}

int ska_set_main_executor(const void *identity, uintptr_t implementation) {
    SkaGetMainHook *hook = (SkaGetMainHook *)ska_runtime_symbol("swift_Concurrency.dll", "swift_task_getMainExecutor_hook");
    if (hook == NULL) { return 0; }
    ska_main_executor.identity = identity;
    ska_main_executor.implementation = implementation;
    *hook = ska_get_main_executor;
    return 1;
}

bool ska_owns_main_queue(void) {
    void *main = ska_runtime_symbol("dispatch.dll", "_dispatch_main_q");
    void *(*current)(void) = (void *(*)(void))ska_runtime_symbol("dispatch.dll", "dispatch_get_current_queue");
    return main && current && current() == main;
}

void ska_drain_main_queue(void) {
    static void (*drain)(void *);
    if (!drain) { drain = (void (*)(void *))ska_runtime_symbol("dispatch.dll", "_dispatch_main_queue_callback_4CF"); }
    if (drain) { drain(NULL); }
}

int64_t ska_monotonic_ns(void) {
    return (int64_t)SDL_GetTicksNS();
}
#endif /* !__ANDROID__ && !__wasi__ */
