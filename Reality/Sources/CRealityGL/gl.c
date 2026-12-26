#include "CRealityGL.h"

#ifdef REALITY_GL

#if defined(__APPLE__)

#include <dlfcn.h>
#include <stdio.h>
#include <string.h>
#include <stdlib.h>

#define DEFINE_POINTER(result, name, parameters, arguments) static result(*p_##name) parameters;
REALITY_GL_CALLS(DEFINE_POINTER)

#define DEFINE_CALL(result, name, parameters, arguments) \
    result name parameters { return p_##name arguments; }
REALITY_GL_CALLS(DEFINE_CALL)

typedef void *(*FindProc)(const char *);
static FindProc find_proc;
static void *proc(const char *name) { return find_proc ? find_proc(name) : 0; }

// macOS stops what a GPU was sent at once when it isn't done after ten seconds,
// and drops the picture. A virtual Mac's GPU, as a CI runner has, takes a second
// or so over the first draw with each program, and a frame may have a dozen new
// ones: so the first draw with each is sent off by itself.
static unsigned char has_drawn[4096];
static GLuint current;
static void (*link_program)(GLuint);
static void (*use_program)(GLuint);
static void (*draw_arrays)(GLenum, GLint, GLsizei);
static void (*draw_elements)(GLenum, GLsizei, GLenum, const void *);
static void (*draw_instanced)(GLenum, GLsizei, GLenum, const void *, GLsizei);

static void send_first_draw(void) {
    if (current >= sizeof has_drawn || has_drawn[current]) return;
    has_drawn[current] = 1;
    p_glFlush();
}
static void link_new(GLuint program) {
    // Names are used again.
    if (program < sizeof has_drawn) has_drawn[program] = 0;
    link_program(program);
}
static void use_and_note(GLuint program) {
    current = program;
    use_program(program);
}
static void draw_arrays_and_send(GLenum mode, GLint first, GLsizei count) {
    draw_arrays(mode, first, count);
    send_first_draw();
}
static void draw_elements_and_send(GLenum mode, GLsizei count, GLenum type, const void *indices) {
    draw_elements(mode, count, type, indices);
    send_first_draw();
}
static void draw_instanced_and_send(GLenum mode, GLsizei count, GLenum type, const void *indices, GLsizei instances) {
    draw_instanced(mode, count, type, indices, instances);
    send_first_draw();
}

int reality_gl_between = 0;
static void (*bind_framebuffer)(GLenum, GLuint);
static void bind_after(GLenum target, GLuint name) {
    if (reality_gl_between == 1) p_glFlush();
    if (reality_gl_between == 2) { GLsync sync = p_glFenceSync(0x9117, 0); p_glClientWaitSync(sync, 1, 20000000000ull); p_glDeleteSync(sync); }
    bind_framebuffer(target, name);
}

static void send_first_draws(void) {
    bind_framebuffer = p_glBindFramebuffer;
    p_glBindFramebuffer = bind_after;
    memset(has_drawn, 0, sizeof has_drawn);
    current = 0;
    link_program = p_glLinkProgram;
    use_program = p_glUseProgram;
    draw_arrays = p_glDrawArrays;
    draw_elements = p_glDrawElements;
    draw_instanced = p_glDrawElementsInstanced;
    p_glLinkProgram = link_new;
    p_glUseProgram = use_and_note;
    p_glDrawArrays = draw_arrays_and_send;
    p_glDrawElements = draw_elements_and_send;
    p_glDrawElementsInstanced = draw_instanced_and_send;
}

const char *reality_gl_open(const char *folder) {
    static char problem[512];
    char path[2048];
    snprintf(path, sizeof path, "%s/libGLESv2.dylib", folder);
    void *gles = dlopen(path, RTLD_NOW | RTLD_LOCAL);
    snprintf(path, sizeof path, "%s/libEGL.dylib", folder);
    void *egl = gles ? dlopen(path, RTLD_NOW | RTLD_LOCAL) : 0;
    if (!egl) {
        snprintf(problem, sizeof problem, "no ANGLE in %s: %s", folder, dlerror());
        return problem;
    }
    // Chrome's exports EGL alone, which finds the rest.
    find_proc = (FindProc)dlsym(egl, "eglGetProcAddress");
#define FIND(result, name, parameters, arguments)              \
    p_##name = (result(*) parameters)proc(#name);       \
    if (!p_##name) {                                           \
        snprintf(problem, sizeof problem, "ANGLE has no " #name); \
        return problem;                                        \
    }
    REALITY_GL_CALLS(FIND)
    send_first_draws();
    // As much of EGL as making one context takes.
    typedef void *Handle;
    Handle (*get_display)(unsigned, void *, const int *) = (Handle(*)(unsigned, void *, const int *))proc("eglGetPlatformDisplayEXT");
    unsigned (*initialize)(Handle, int *, int *) = (unsigned (*)(Handle, int *, int *))dlsym(egl, "eglInitialize");
    unsigned (*choose)(Handle, const int *, Handle *, int, int *) = (unsigned (*)(Handle, const int *, Handle *, int, int *))dlsym(egl, "eglChooseConfig");
    Handle (*make_context)(Handle, Handle, Handle, const int *) = (Handle(*)(Handle, Handle, Handle, const int *))dlsym(egl, "eglCreateContext");
    Handle (*make_surface)(Handle, Handle, const int *) = (Handle(*)(Handle, Handle, const int *))dlsym(egl, "eglCreatePbufferSurface");
    unsigned (*make_current)(Handle, Handle, Handle, Handle) = (unsigned (*)(Handle, Handle, Handle, Handle))dlsym(egl, "eglMakeCurrent");
    int (*get_error)(void) = (int (*)(void))dlsym(egl, "eglGetError");
    if (!get_display || !initialize || !choose || !make_context || !make_surface || !make_current || !get_error) return "ANGLE's EGL lacks a call";

    // EGL_PLATFORM_ANGLE_ANGLE, with its type set to Metal.
    const int metal[] = {0x3203, 0x3489, 0x3038};
    Handle display = get_display(0x3202, 0, metal);
    if (!display || !initialize(display, 0, 0)) {
        snprintf(problem, sizeof problem, "ANGLE has no Metal display: 0x%x", get_error());
        return problem;
    }
    // A pbuffer surface, ES 3.
    const int wanted[] = {0x3033, 0x0001, 0x3040, 0x0040, 0x3024, 8, 0x3023, 8, 0x3022, 8, 0x3021, 8, 0x3038};
    Handle config = 0;
    int count = 0;
    if (!choose(display, wanted, &config, 1, &count) || count < 1) return "ANGLE has no ES 3 config";
    const int version[] = {0x3098, 3, 0x3038}, size[] = {0x3057, 16, 0x3056, 16, 0x3038};
    Handle context = make_context(display, config, 0, version), surface = make_surface(display, config, size);
    if (!context || !surface || !make_current(display, surface, surface, context)) {
        snprintf(problem, sizeof problem, "ANGLE's context can't be made current: 0x%x", get_error());
        return problem;
    }
    return 0;
}

#elif defined(__wasi__)

static void *proc(const char *name) { return 0; }

#else

#include <EGL/egl.h>
static void *proc(const char *name) { return (void *)eglGetProcAddress(name); }

#ifdef __ANDROID__
const char *reality_gl_open_headless(void) {
    EGLDisplay display = eglGetDisplay(EGL_DEFAULT_DISPLAY);
    if (!eglInitialize(display, 0, 0)) return "no EGL display";
    // EGL_OPENGL_ES3_BIT.
    const EGLint wanted[] = {EGL_SURFACE_TYPE, EGL_PBUFFER_BIT, EGL_RENDERABLE_TYPE, 0x0040, EGL_NONE};
    const EGLint version[] = {EGL_CONTEXT_CLIENT_VERSION, 3, EGL_NONE}, size[] = {EGL_WIDTH, 16, EGL_HEIGHT, 16, EGL_NONE};
    EGLConfig config;
    EGLint count = 0;
    if (!eglChooseConfig(display, wanted, &config, 1, &count) || count < 1) return "no ES 3 config";
    EGLContext context = eglCreateContext(display, config, EGL_NO_CONTEXT, version);
    EGLSurface surface = eglCreatePbufferSurface(display, config, size);
    if (!context || !surface || !eglMakeCurrent(display, surface, surface, context)) return "the context can't be made current";
    return 0;
}
#endif

#endif

static void (*renderbuffer_samples)(GLenum, GLsizei, GLenum, GLsizei, GLsizei);
static void (*framebuffer_samples)(GLenum, GLenum, GLenum, GLuint, GLint, GLsizei);

int reality_gl_load_tile_resolve(void) {
    renderbuffer_samples = (void (*)(GLenum, GLsizei, GLenum, GLsizei, GLsizei))proc("glRenderbufferStorageMultisampleEXT");
    framebuffer_samples = (void (*)(GLenum, GLenum, GLenum, GLuint, GLint, GLsizei))proc("glFramebufferTexture2DMultisampleEXT");
    return renderbuffer_samples && framebuffer_samples;
}

// GL_RENDERBUFFER, GL_FRAMEBUFFER, GL_COLOR_ATTACHMENT0 and GL_TEXTURE_2D.
void reality_gl_renderbuffer_tile_samples(GLsizei samples, GLenum format, GLsizei width, GLsizei height) {
    if (renderbuffer_samples) renderbuffer_samples(0x8D41, samples, format, width, height);
}

void reality_gl_framebuffer_tile_samples(GLuint texture, GLsizei samples) {
    if (framebuffer_samples) framebuffer_samples(0x8D40, 0x8CE0, 0x0DE1, texture, 0, samples);
}

#endif
