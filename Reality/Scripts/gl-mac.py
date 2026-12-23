#!/usr/bin/env python3
"""Writes the GLES 3 declarations a Mac build needs (CRealityGL/include/gl_mac.h).

A Mac has no GLES headers, and the port's tests and parity run call ANGLE's
functions, looked up at run time. This takes just the calls and constants
Sources/RealityGLES and Parity/Port use out of Khronos's gl3.h, given as the
one argument (the NDK's sysroot has it). Run it again when either calls
something new.
"""
import pathlib
import re
import sys

package = pathlib.Path(__file__).resolve().parent.parent
header = pathlib.Path(sys.argv[1]).read_text()
swift = "\n".join(p.read_text() for folder in ("Sources/RealityGLES", "Parity/Port") for p in sorted((package / folder).glob("*.swift")))
calls = {name for name in re.findall(r"\b(gl[A-Z]\w*)\(", swift)}
constants = set(re.findall(r"\bGL_[A-Z0-9_]+\b", swift))

# Khronos's licence asks for its notice in every copy.
notice = re.search(r"/\*\n\*\* Copyright.*?\*/", header, re.S).group(0)
lines = [
    "/* Written by Scripts/gl-mac.py from Khronos's gl3.h (MIT licence): the",
    "   GLES 3 calls RealityGLES makes, for a Mac, which has no such header. */",
    notice,
    "#pragma once",
    "#include <stdint.h>",
    "",
]
for kind, name in [
    ("unsigned int", "GLenum"), ("unsigned char", "GLboolean"), ("unsigned int", "GLbitfield"), ("int", "GLint"),
    ("unsigned int", "GLuint"), ("int", "GLsizei"), ("float", "GLfloat"), ("char", "GLchar"), ("unsigned char", "GLubyte"),
    ("intptr_t", "GLintptr"), ("intptr_t", "GLsizeiptr"),
]:
    lines.append(f"typedef {kind} {name};")
lines += ["typedef uint64_t GLuint64;", "typedef struct __GLsync *GLsync;", ""]
for name, value in re.findall(r"^#define (GL_\w+)\s+(0x[0-9A-Fa-f]+(?:ull)?|\d+)\s*$", header, re.M):
    if name in constants:
        lines.append(f"#define {name} {value}")
        constants.discard(name)
lines += ["", "/* F(result, name, parameters, arguments) */", "#define REALITY_GL_CALLS(F) \\"]
for result, name, parameters in re.findall(r"^GL_APICALL (.*?)\s*GL_APIENTRY (gl\w+) \((.*)\);$", header, re.M):
    if name not in calls:
        continue
    calls.discard(name)
    arguments = [] if parameters == "void" else [re.search(r"(\w+)$", p.strip()).group(1) for p in parameters.split(",")]
    lines.append(f"    F({result}, {name}, ({parameters}), ({', '.join(arguments)})) \\")
lines += ["", "#define REALITY_GL_DECLARE(result, name, parameters, arguments) result name parameters;", "REALITY_GL_CALLS(REALITY_GL_DECLARE)", ""]
missing = calls | {c for c in constants if not c.startswith("GL_EXT")}
if missing:
    sys.exit("not in the header: " + ", ".join(sorted(missing)))
(package / "Sources/CRealityGL/include/gl_mac.h").write_text("\n".join(lines))
