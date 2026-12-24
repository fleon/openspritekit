// The GLES 3 calls the renderer makes (`Shell/Sources/GLESBackend`), made on
// the page's WebGL 2 context. WebGL 2 is GLES 3.0 with objects for names and
// typed arrays for pointers, so each call here turns the module's integer
// names into WebGL objects (one table per kind) and its pointers into views
// on its memory. The module imports each GL call it makes from `webgl`
// (`CAndroidShell.h`): the build checks every one has a function here
// (`Web/Scripts/check-imports.mjs`).

import type { Memory } from "./memory.js";

// GLES enums WebGL leaves out, or answers differently.
const GL_EXTENSIONS = 0x1f03;
const GL_NUM_EXTENSIONS = 0x821d;
const GL_NUM_PROGRAM_BINARY_FORMATS = 0x87fe;
const GL_PROGRAM_BINARY_LENGTH = 0x8741;
const GL_INFO_LOG_LENGTH = 0x8b84;
const GL_SHADER_SOURCE_LENGTH = 0x8b88;
const GL_INVALID_OPERATION = 0x0502;
const GL_MAP_INVALIDATE_RANGE_BIT = 0x0004;
const GL_MAP_INVALIDATE_BUFFER_BIT = 0x0008;

/** Integer names for WebGL's objects, 0 being none, as GL hands them out. */
class Names<T extends object> {
    private objects: (T | null)[] = [null];
    private free: number[] = [];
    private ids = new WeakMap<T, number>();

    add(object: T): number {
        const id = this.free.pop() ?? this.objects.length;
        this.objects[id] = object;
        this.ids.set(object, id);
        return id;
    }

    get(id: number): T | null {
        return this.objects[id] ?? null;
    }

    id(object: T | null): number {
        return object ? (this.ids.get(object) ?? 0) : 0;
    }

    remove(id: number): T | null {
        const object = this.objects[id] ?? null;
        if (object && id !== 0) {
            this.objects[id] = null;
            this.free.push(id);
        }
        return object;
    }
}

/** A mapped buffer's range, in the module's memory until it's unmapped. */
interface Mapping {
    target: number;
    offset: number;
    length: number;
    pointer: number;
}

export interface GLImports {
    imports: Record<string, (...args: never[]) => unknown>;
    /** The GLES extension names the context reports, ASTC's as GLES spells it. */
    extensions: string[];
}

export function makeGL(gl: WebGL2RenderingContext, memory: Memory): GLImports {
    const buffers = new Names<WebGLBuffer>();
    const textures = new Names<WebGLTexture>();
    const framebuffers = new Names<WebGLFramebuffer>();
    const renderbuffers = new Names<WebGLRenderbuffer>();
    const programs = new Names<WebGLProgram>();
    const shaders = new Names<WebGLShader>();
    const vertexArrays = new Names<WebGLVertexArrayObject>();
    const samplers = new Names<WebGLSampler>();
    // A uniform's location is an integer to GL: one per program and name.
    const locations: (WebGLUniformLocation | null)[] = [null];
    const locationIDs = new Map<WebGLProgram, Map<string, number>>();
    const syncs = new Names<WebGLSync>();
    const mappings = new Map<number, Mapping>();
    let error = 0;

    // ASTC, where the GPU has it (phones, Apple silicon), as GLES names it:
    // the renderer takes ASTC pages then and decodes them itself otherwise.
    const extensions: string[] = [];
    if (gl.getExtension("WEBGL_compressed_texture_astc")) extensions.push("GL_KHR_texture_compression_astc_ldr");
    // What 3D draws into and reads, and how it hears that a program is linked
    // without waiting for it (`Reality/`): GLES has these on once it
    // reports them, WebGL once a page asks.
    for (const name of ["EXT_color_buffer_float", "EXT_color_buffer_half_float", "EXT_texture_filter_anisotropic", "KHR_parallel_shader_compile"]) gl.getExtension(name);
    for (const name of gl.getSupportedExtensions() ?? []) {
        if (name !== "WEBGL_compressed_texture_astc") extensions.push(`GL_${name}`);
    }

    // Strings GL returns stay put: allocated once each in the module's memory.
    const strings = new Map<string, number>();
    const cString = (text: string): number => {
        let pointer = strings.get(text);
        if (pointer === undefined) {
            pointer = memory.allocString(text);
            strings.set(text, pointer);
        }
        return pointer;
    };

    const genNames = <T extends object>(table: Names<T>, make: () => T | null) => (count: number, out: number) => {
        const view = memory.i32();
        for (let index = 0; index < count; index++) {
            const object = make();
            view[(out >> 2) + index] = object ? table.add(object) : 0;
        }
    };
    const deleteNames = <T extends object>(table: Names<T>, remove: (object: T) => void) => (count: number, names: number) => {
        const view = memory.i32();
        for (let index = 0; index < count; index++) {
            const object = table.remove(view[(names >> 2) + index]);
            if (object) remove(object);
        }
    };
    const location = (id: number) => (id > 0 ? (locations[id] ?? null) : null);
    const writeLog = (log: string, size: number, lengthOut: number, out: number) => {
        const written = size > 0 ? memory.writeString(log, out, size) : 0;
        if (lengthOut) memory.i32()[lengthOut >> 2] = written;
    };
    const boundBuffer = (target: number): WebGLBuffer | null => {
        const binding = target === gl.ELEMENT_ARRAY_BUFFER ? gl.ELEMENT_ARRAY_BUFFER_BINDING
            : target === gl.ARRAY_BUFFER ? gl.ARRAY_BUFFER_BINDING
            : target === gl.UNIFORM_BUFFER ? gl.UNIFORM_BUFFER_BINDING
            : target === gl.PIXEL_UNPACK_BUFFER ? gl.PIXEL_UNPACK_BUFFER_BINDING
            : target === gl.PIXEL_PACK_BUFFER ? gl.PIXEL_PACK_BUFFER_BINDING
            : target === gl.COPY_READ_BUFFER ? gl.COPY_READ_BUFFER_BINDING
            : target === gl.COPY_WRITE_BUFFER ? gl.COPY_WRITE_BUFFER_BINDING
            : 0;
        return binding ? (gl.getParameter(binding) as WebGLBuffer | null) : null;
    };

    const imports: Record<string, (...args: never[]) => unknown> = {
        glActiveTexture: (texture: number) => gl.activeTexture(texture),
        glAttachShader: (program: number, shader: number) => {
            const p = programs.get(program), s = shaders.get(shader);
            if (p && s) gl.attachShader(p, s);
        },
        glBindAttribLocation: (program: number, index: number, name: number) => {
            const p = programs.get(program);
            if (p) gl.bindAttribLocation(p, index, memory.string(name));
        },
        glBindBuffer: (target: number, buffer: number) => gl.bindBuffer(target, buffers.get(buffer)),
        glBindBufferBase: (target: number, index: number, buffer: number) => gl.bindBufferBase(target, index, buffers.get(buffer)),
        glBindBufferRange: (target: number, index: number, buffer: number, offset: number, size: number) =>
            gl.bindBufferRange(target, index, buffers.get(buffer), offset, size),
        glBindFramebuffer: (target: number, framebuffer: number) => gl.bindFramebuffer(target, framebuffers.get(framebuffer)),
        glBindRenderbuffer: (target: number, renderbuffer: number) => gl.bindRenderbuffer(target, renderbuffers.get(renderbuffer)),
        glBindSampler: (unit: number, sampler: number) => gl.bindSampler(unit, samplers.get(sampler)),
        glBindTexture: (target: number, texture: number) => gl.bindTexture(target, textures.get(texture)),
        glBindVertexArray: (array: number) => gl.bindVertexArray(vertexArrays.get(array)),
        glBlendColor: (red: number, green: number, blue: number, alpha: number) => gl.blendColor(red, green, blue, alpha),
        glBlendEquation: (mode: number) => gl.blendEquation(mode),
        glBlendFunc: (source: number, destination: number) => gl.blendFunc(source, destination),
        glBlendFuncSeparate: (source: number, destination: number, sourceAlpha: number, destinationAlpha: number) =>
            gl.blendFuncSeparate(source, destination, sourceAlpha, destinationAlpha),
        glBlitFramebuffer: (sx0: number, sy0: number, sx1: number, sy1: number, dx0: number, dy0: number, dx1: number, dy1: number, mask: number, filter: number) =>
            gl.blitFramebuffer(sx0, sy0, sx1, sy1, dx0, dy0, dx1, dy1, mask, filter),
        glBufferData: (target: number, size: number, data: number, usage: number) => {
            if (data) gl.bufferData(target, memory.u8(), usage, data, size);
            else gl.bufferData(target, size, usage);
        },
        glBufferSubData: (target: number, offset: number, size: number, data: number) =>
            gl.bufferSubData(target, offset, memory.u8(), data, size),
        glCheckFramebufferStatus: (target: number) => gl.checkFramebufferStatus(target),
        glClear: (mask: number) => gl.clear(mask),
        glClearColor: (r: number, g: number, b: number, a: number) => gl.clearColor(r, g, b, a),
        glClearStencil: (s: number) => gl.clearStencil(s),
        // No use waits here: a page can't block. What isn't done isn't.
        glClientWaitSync: (sync: number, flags: number) => {
            const object = syncs.get(sync);
            return object ? gl.clientWaitSync(object, flags, 0) : gl.WAIT_FAILED;
        },
        glColorMask: (r: number, g: number, b: number, a: number) => gl.colorMask(!!r, !!g, !!b, !!a),
        glCompileShader: (shader: number) => {
            const s = shaders.get(shader);
            if (s) gl.compileShader(s);
        },
        glCompressedTexImage2D: (target: number, level: number, format: number, width: number, height: number, border: number, size: number, data: number) =>
            gl.compressedTexImage2D(target, level, format, width, height, border, memory.u8(), data, size),
        glCreateProgram: () => {
            const p = gl.createProgram();
            return p ? programs.add(p) : 0;
        },
        glCreateShader: (type: number) => {
            const s = gl.createShader(type);
            return s ? shaders.add(s) : 0;
        },
        glCullFace: (mode: number) => gl.cullFace(mode),
        glDeleteBuffers: deleteNames(buffers, (b) => gl.deleteBuffer(b)),
        glDeleteFramebuffers: deleteNames(framebuffers, (f) => gl.deleteFramebuffer(f)),
        glDeleteProgram: (program: number) => {
            const p = programs.remove(program);
            if (!p) return;
            locationIDs.get(p)?.forEach((id) => { locations[id] = null; });
            locationIDs.delete(p);
            gl.deleteProgram(p);
        },
        glDeleteRenderbuffers: deleteNames(renderbuffers, (r) => gl.deleteRenderbuffer(r)),
        glDeleteSamplers: deleteNames(samplers, (s) => gl.deleteSampler(s)),
        glDeleteShader: (shader: number) => {
            const s = shaders.remove(shader);
            if (s) gl.deleteShader(s);
        },
        glDeleteSync: (sync: number) => {
            const object = syncs.remove(sync);
            if (object) gl.deleteSync(object);
        },
        glDeleteTextures: deleteNames(textures, (t) => gl.deleteTexture(t)),
        glDeleteVertexArrays: deleteNames(vertexArrays, (v) => gl.deleteVertexArray(v)),
        glDepthFunc: (func: number) => gl.depthFunc(func),
        glDepthMask: (flag: number) => gl.depthMask(!!flag),
        glDisable: (cap: number) => gl.disable(cap),
        glDrawArrays: (mode: number, first: number, count: number) => gl.drawArrays(mode, first, count),
        glDrawBuffers: (count: number, attachments: number) =>
            gl.drawBuffers(Array.from(memory.i32().subarray(attachments >> 2, (attachments >> 2) + count))),
        glDrawElements: (mode: number, count: number, type: number, offset: number) => gl.drawElements(mode, count, type, offset),
        glDrawElementsInstanced: (mode: number, count: number, type: number, offset: number, instances: number) =>
            gl.drawElementsInstanced(mode, count, type, offset, instances),
        glDrawRangeElements: (mode: number, start: number, end: number, count: number, type: number, offset: number) =>
            gl.drawRangeElements(mode, start, end, count, type, offset),
        glEnable: (cap: number) => gl.enable(cap),
        glEnableVertexAttribArray: (index: number) => gl.enableVertexAttribArray(index),
        glFenceSync: (condition: number, flags: number) => {
            const object = gl.fenceSync(condition, flags);
            return object ? syncs.add(object) : 0;
        },
        glFinish: () => gl.finish(),
        glFlush: () => gl.flush(),
        glFramebufferRenderbuffer: (target: number, attachment: number, renderbufferTarget: number, renderbuffer: number) =>
            gl.framebufferRenderbuffer(target, attachment, renderbufferTarget, renderbuffers.get(renderbuffer)),
        glFramebufferTexture2D: (target: number, attachment: number, textureTarget: number, texture: number, level: number) =>
            gl.framebufferTexture2D(target, attachment, textureTarget, textures.get(texture), level),
        glFramebufferTextureLayer: (target: number, attachment: number, texture: number, level: number, layer: number) =>
            gl.framebufferTextureLayer(target, attachment, textures.get(texture), level, layer),
        glFrontFace: (mode: number) => gl.frontFace(mode),
        glGenBuffers: genNames(buffers, () => gl.createBuffer()),
        glGenFramebuffers: genNames(framebuffers, () => gl.createFramebuffer()),
        glGenRenderbuffers: genNames(renderbuffers, () => gl.createRenderbuffer()),
        glGenSamplers: genNames(samplers, () => gl.createSampler()),
        glGenTextures: genNames(textures, () => gl.createTexture()),
        glGenVertexArrays: genNames(vertexArrays, () => gl.createVertexArray()),
        glGenerateMipmap: (target: number) => gl.generateMipmap(target),
        glGetError: () => {
            const own = error;
            error = 0;
            return own || gl.getError();
        },
        glGetFloatv: (name: number, out: number) => {
            const value = gl.getParameter(name) as unknown;
            const view = memory.f32();
            if (typeof value === "number") view[out >> 2] = value;
            else if (value instanceof Float32Array) view.set(value, out >> 2);
        },
        glGetIntegerv: (name: number, out: number) => {
            const view = memory.i32();
            if (name === GL_NUM_EXTENSIONS) { view[out >> 2] = extensions.length; return; }
            // WebGL keeps no program binaries: the renderer's cache stays off.
            if (name === GL_NUM_PROGRAM_BINARY_FORMATS) { view[out >> 2] = 0; return; }
            const value = gl.getParameter(name) as unknown;
            if (value === null || value === undefined) {
                view[out >> 2] = 0;
            } else if (typeof value === "number") {
                view[out >> 2] = value;
            } else if (typeof value === "boolean") {
                view[out >> 2] = value ? 1 : 0;
            } else if (ArrayBuffer.isView(value)) {
                const items = value as unknown as ArrayLike<number | boolean>;
                for (let index = 0; index < items.length; index++) view[(out >> 2) + index] = Number(items[index]);
            } else if (value instanceof WebGLBuffer) {
                view[out >> 2] = buffers.id(value);
            } else if (value instanceof WebGLTexture) {
                view[out >> 2] = textures.id(value);
            } else if (value instanceof WebGLFramebuffer) {
                view[out >> 2] = framebuffers.id(value);
            } else if (value instanceof WebGLRenderbuffer) {
                view[out >> 2] = renderbuffers.id(value);
            } else if (value instanceof WebGLProgram) {
                view[out >> 2] = programs.id(value);
            } else if (value instanceof WebGLVertexArrayObject) {
                view[out >> 2] = vertexArrays.id(value);
            } else if (value instanceof WebGLSampler) {
                view[out >> 2] = samplers.id(value);
            } else {
                view[out >> 2] = 0;
            }
        },
        glGetInternalformativ: (target: number, format: number, name: number, count: number, out: number) => {
            const values = gl.getInternalformatParameter(target, format, name) as Int32Array | null;
            const view = memory.i32();
            for (let index = 0; index < Math.min(count, values?.length ?? 0); index++) view[(out >> 2) + index] = values![index];
        },
        glGetProgramBinary: (_program: number, _size: number, lengthOut: number) => {
            if (lengthOut) memory.i32()[lengthOut >> 2] = 0;
            error = GL_INVALID_OPERATION;
        },
        glGetProgramInfoLog: (program: number, size: number, lengthOut: number, out: number) => {
            const p = programs.get(program);
            writeLog(p ? (gl.getProgramInfoLog(p) ?? "") : "", size, lengthOut, out);
        },
        glGetProgramiv: (program: number, name: number, out: number) => {
            const p = programs.get(program);
            const view = memory.i32();
            if (!p) { view[out >> 2] = 0; return; }
            if (name === GL_INFO_LOG_LENGTH) {
                const log = gl.getProgramInfoLog(p) ?? "";
                view[out >> 2] = log.length ? new TextEncoder().encode(log).length + 1 : 0;
            } else if (name === GL_PROGRAM_BINARY_LENGTH) {
                view[out >> 2] = 0;
            } else {
                view[out >> 2] = Number(gl.getProgramParameter(p, name) ?? 0);
            }
        },
        glGetShaderInfoLog: (shader: number, size: number, lengthOut: number, out: number) => {
            const s = shaders.get(shader);
            writeLog(s ? (gl.getShaderInfoLog(s) ?? "") : "", size, lengthOut, out);
        },
        glGetShaderiv: (shader: number, name: number, out: number) => {
            const s = shaders.get(shader);
            const view = memory.i32();
            if (!s) { view[out >> 2] = 0; return; }
            if (name === GL_INFO_LOG_LENGTH) {
                const log = gl.getShaderInfoLog(s) ?? "";
                view[out >> 2] = log.length ? new TextEncoder().encode(log).length + 1 : 0;
            } else if (name === GL_SHADER_SOURCE_LENGTH) {
                const source = gl.getShaderSource(s) ?? "";
                view[out >> 2] = source.length ? new TextEncoder().encode(source).length + 1 : 0;
            } else {
                view[out >> 2] = Number(gl.getShaderParameter(s, name) ?? 0);
            }
        },
        glGetString: (name: number) => {
            if (name === GL_EXTENSIONS) return cString(extensions.join(" "));
            const value = gl.getParameter(name) as unknown;
            return typeof value === "string" ? cString(value) : 0;
        },
        glGetStringi: (name: number, index: number) =>
            name === GL_EXTENSIONS && index < extensions.length ? cString(extensions[index]) : 0,
        glGetUniformBlockIndex: (program: number, name: number) => {
            const p = programs.get(program);
            return p ? gl.getUniformBlockIndex(p, memory.string(name)) : gl.INVALID_INDEX;
        },
        glGetUniformLocation: (program: number, name: number) => {
            const p = programs.get(program);
            if (!p) return -1;
            const text = memory.string(name);
            let ids = locationIDs.get(p);
            if (!ids) { ids = new Map(); locationIDs.set(p, ids); }
            const known = ids.get(text);
            if (known !== undefined) return known;
            const found = gl.getUniformLocation(p, text);
            if (!found) return -1;
            const id = locations.length;
            locations.push(found);
            ids.set(text, id);
            return id;
        },
        glInvalidateFramebuffer: (target: number, count: number, attachments: number) => {
            const view = memory.i32();
            gl.invalidateFramebuffer(target, Array.from(view.subarray(attachments >> 2, (attachments >> 2) + count)));
        },
        glLinkProgram: (program: number) => {
            const p = programs.get(program);
            if (!p) return;
            gl.linkProgram(p);
            // Locations are the link's: forget the old ones.
            locationIDs.get(p)?.forEach((id) => { locations[id] = null; });
            locationIDs.delete(p);
        },
        // WebGL maps no buffers: the range lives in the module's memory until
        // it's unmapped, then goes to the buffer in one upload.
        glMapBufferRange: (target: number, offset: number, length: number, access: number) => {
            const pointer = memory.alloc(length);
            if (!pointer) return 0;
            if (!(access & (GL_MAP_INVALIDATE_RANGE_BIT | GL_MAP_INVALIDATE_BUFFER_BIT))) {
                // What's there already, for a caller that reads or keeps part of it.
                gl.getBufferSubData(target, offset, memory.u8(), pointer, length);
            }
            mappings.set(target, { target, offset, length, pointer });
            return pointer;
        },
        glPixelStorei: (name: number, value: number) => gl.pixelStorei(name, value),
        glProgramBinary: () => { error = GL_INVALID_OPERATION; },
        glProgramParameteri: () => {},
        glReadBuffer: (source: number) => gl.readBuffer(source),
        glReadPixels: (x: number, y: number, width: number, height: number, format: number, type: number, out: number) => {
            const view = memory.view(type);
            gl.readPixels(x, y, width, height, format, type, view, out / view.BYTES_PER_ELEMENT);
        },
        glRenderbufferStorage: (target: number, format: number, width: number, height: number) =>
            gl.renderbufferStorage(target, format, width, height),
        glRenderbufferStorageMultisample: (target: number, samples: number, format: number, width: number, height: number) =>
            gl.renderbufferStorageMultisample(target, samples, format, width, height),
        glSamplerParameterf: (sampler: number, name: number, value: number) => {
            const s = samplers.get(sampler);
            if (s) gl.samplerParameterf(s, name, value);
        },
        glSamplerParameteri: (sampler: number, name: number, value: number) => {
            const s = samplers.get(sampler);
            if (s) gl.samplerParameteri(s, name, value);
        },
        glScissor: (x: number, y: number, width: number, height: number) => gl.scissor(x, y, width, height),
        glShaderSource: (shader: number, count: number, sources: number, lengths: number) => {
            const s = shaders.get(shader);
            if (!s) return;
            const view = memory.i32();
            let text = "";
            for (let index = 0; index < count; index++) {
                const pointer = view[(sources >> 2) + index];
                const length = lengths ? view[(lengths >> 2) + index] : -1;
                text += length >= 0 ? memory.string(pointer, length) : memory.string(pointer);
            }
            gl.shaderSource(s, text);
        },
        glStencilFunc: (func: number, ref: number, mask: number) => gl.stencilFunc(func, ref, mask),
        glStencilMask: (mask: number) => gl.stencilMask(mask),
        glStencilOp: (fail: number, zfail: number, zpass: number) => gl.stencilOp(fail, zfail, zpass),
        glTexImage2D: (target: number, level: number, internalFormat: number, width: number, height: number, border: number, format: number, type: number, pixels: number) => {
            if (pixels) {
                const view = memory.view(type);
                gl.texImage2D(target, level, internalFormat, width, height, border, format, type, view, pixels / view.BYTES_PER_ELEMENT);
            } else {
                gl.texImage2D(target, level, internalFormat, width, height, border, format, type, null);
            }
        },
        glTexParameteri: (target: number, name: number, value: number) => gl.texParameteri(target, name, value),
        glTexStorage2D: (target: number, levels: number, format: number, width: number, height: number) =>
            gl.texStorage2D(target, levels, format, width, height),
        glTexStorage3D: (target: number, levels: number, format: number, width: number, height: number, depth: number) =>
            gl.texStorage3D(target, levels, format, width, height, depth),
        glTexSubImage2D: (target: number, level: number, x: number, y: number, width: number, height: number, format: number, type: number, pixels: number) => {
            const view = memory.view(type);
            gl.texSubImage2D(target, level, x, y, width, height, format, type, view, pixels / view.BYTES_PER_ELEMENT);
        },
        glUniform1f: (at: number, x: number) => gl.uniform1f(location(at), x),
        glUniform1i: (at: number, x: number) => gl.uniform1i(location(at), x),
        glUniform2f: (at: number, x: number, y: number) => gl.uniform2f(location(at), x, y),
        glUniform2i: (at: number, x: number, y: number) => gl.uniform2i(location(at), x, y),
        glUniform3f: (at: number, x: number, y: number, z: number) => gl.uniform3f(location(at), x, y, z),
        glUniform3i: (at: number, x: number, y: number, z: number) => gl.uniform3i(location(at), x, y, z),
        glUniform4f: (at: number, x: number, y: number, z: number, w: number) => gl.uniform4f(location(at), x, y, z, w),
        glUniform4fv: (at: number, count: number, values: number) => gl.uniform4fv(location(at), memory.f32(), values >> 2, count * 4),
        glUniformBlockBinding: (program: number, index: number, binding: number) => {
            const p = programs.get(program);
            if (p) gl.uniformBlockBinding(p, index, binding);
        },
        glUniformMatrix2fv: (at: number, count: number, transpose: number, values: number) =>
            gl.uniformMatrix2fv(location(at), !!transpose, memory.f32(), values >> 2, count * 4),
        glUniformMatrix3fv: (at: number, count: number, transpose: number, values: number) =>
            gl.uniformMatrix3fv(location(at), !!transpose, memory.f32(), values >> 2, count * 9),
        glUniformMatrix4fv: (at: number, count: number, transpose: number, values: number) =>
            gl.uniformMatrix4fv(location(at), !!transpose, memory.f32(), values >> 2, count * 16),
        glUnmapBuffer: (target: number) => {
            const mapping = mappings.get(target);
            if (!mapping) return 0;
            mappings.delete(target);
            if (boundBuffer(target)) gl.bufferSubData(target, mapping.offset, memory.u8(), mapping.pointer, mapping.length);
            memory.free(mapping.pointer);
            return 1;
        },
        glUseProgram: (program: number) => gl.useProgram(programs.get(program)),
        glVertexAttribDivisor: (index: number, divisor: number) => gl.vertexAttribDivisor(index, divisor),
        glVertexAttribPointer: (index: number, size: number, type: number, normalized: number, stride: number, offset: number) =>
            gl.vertexAttribPointer(index, size, type, !!normalized, stride, offset),
        glViewport: (x: number, y: number, width: number, height: number) => gl.viewport(x, y, width, height),
    };
    return { imports, extensions };
}
