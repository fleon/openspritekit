#ifndef CREALITYGL_H
#define CREALITYGL_H

// The GLES 3 calls, from the platform's own headers: Android's, ANGLE's on
// Windows, and on the web the page's WebGL 2 as imports, as the 2D renderer
// takes them (CAndroidShell.h), once the page has them all: the web is a
// later step (Docs/RealityKit.md, "Order of work"). A Mac has none, so there the tests and the
// parity run open an ANGLE of their own (`reality_gl_open`).

#ifdef __APPLE__
#include <TargetConditionals.h>
#if TARGET_OS_OSX
#include "gl_mac.h"
#define REALITY_GL 1

/// Opens the ANGLE in `folder` (libGLESv2.dylib and libEGL.dylib),
/// over Metal, with a context of its own made current on this
/// thread. Returns what went wrong, or null.
const char *reality_gl_open(const char *folder);
#endif
#elif defined(__wasi__)
#include <GLES3/gl3_webgl.h>
#define REALITY_GL 1
#else
#include <GLES3/gl3.h>
#define REALITY_GL 1
#endif

#ifdef __ANDROID__
/// A context of its own with no window, made current on this thread: for the
/// benchmark, which is run from a shell. Returns what went wrong, or null.
const char *reality_gl_open_headless(void);
#endif

#ifdef REALITY_GL
/// GL_EXT_multisampled_render_to_texture, which is found at run time.
/// Loading returns 0 where there is none.
int reality_gl_load_tile_resolve(void);
/// Storage for a bound renderbuffer that goes with such a texture.
void reality_gl_renderbuffer_tile_samples(GLsizei samples, GLenum format, GLsizei width, GLsizei height);
/// Attaches the texture as the bound framebuffer's colour.
void reality_gl_framebuffer_tile_samples(GLuint texture, GLsizei samples);
#endif

extern int reality_gl_drawn, reality_gl_split, reality_gl_skip;
#endif
