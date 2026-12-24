#if SPRITEKIT_SHIM
import CRealityGL
import Foundation
import PlatformServices

/// A GL object, deleted once nothing holds it. What holds it may go on any
/// thread, so its name waits for the next frame.
nonisolated final class GLObject: @unchecked Sendable {
    enum Kind {
        case buffer, texture, vertexArray, framebuffer, renderbuffer, program, sampler
    }

    let kind: Kind
    let name: GLuint
    /// Never the same twice, where GL gives a deleted object's name again.
    let id: UInt64
    private let context: Int

    init(_ kind: Kind) {
        var name: GLuint = 0
        switch kind {
        case .buffer: glGenBuffers(1, &name)
        case .texture: glGenTextures(1, &name)
        case .vertexArray: glGenVertexArrays(1, &name)
        case .framebuffer: glGenFramebuffers(1, &name)
        case .renderbuffer: glGenRenderbuffers(1, &name)
        case .program: name = glCreateProgram()
        case .sampler: glGenSamplers(1, &name)
        }
        self.kind = kind
        self.name = name
        id = GLObject.ids.withLock { $0 += 1; return $0 }
        context = GLObject.context
    }

    /// One made elsewhere, for the context that is current.
    init(_ kind: Kind, taking name: GLuint) {
        (self.kind, self.name) = (kind, name)
        id = GLObject.ids.withLock { $0 += 1; return $0 }
        context = GLObject.context
    }

    private static let ids = Locked<UInt64>(0)

    /// Goes up when the context is lost, and every name in it with it.
    nonisolated(unsafe) static var context = 0

    var isLost: Bool { context != GLObject.context }

    private static let dropped = Locked<[(Kind, GLuint, Int)]>([])

    deinit {
        let entry = (kind, name, context)
        GLObject.dropped.withLock { $0.append(entry) }
    }

    /// On the GL thread, between frames.
    static func deleteDropped() {
        let names = dropped.withLock { names in
            guard !names.isEmpty else { return names }
            defer { names.removeAll(keepingCapacity: true) }
            return names
        }
        for (kind, name, context) in names where context == GLObject.context {
            var name = name
            switch kind {
            case .buffer: glDeleteBuffers(1, &name)
            case .texture: glDeleteTextures(1, &name)
            case .vertexArray: glDeleteVertexArrays(1, &name)
            case .framebuffer: glDeleteFramebuffers(1, &name)
            case .renderbuffer: glDeleteRenderbuffers(1, &name)
            case .program: glDeleteProgram(name)
            case .sampler: glDeleteSamplers(1, &name)
            }
        }
    }
}

nonisolated func gl(_ constant: Int32) -> GLenum { GLenum(constant) }

/// What the context can do beyond ES 3.0.
nonisolated struct GLAbilities {
    /// Whether a half-float texture can be drawn into.
    var floatTargets = false
    /// Whether samples can be resolved in a tiled GPU's own memory, with no
    /// multisampled copy in the phone's.
    var tileResolve = false
    /// The most samples a half-float target and an RGBA8 one take.
    var floatSamples = 1
    var byteSamples = 1
    var uniformAlignment = 256
    /// The most looks a slanting surface's texture may take. 1 without them.
    var anisotropy: Float = 1
    /// Whether a program says that it is linked before it is waited for.
    var linksBeside = false
    var renderer = ""

    init() {}

    static func current() -> GLAbilities {
        var abilities = GLAbilities()
        var names = Set<String>()
        var count: GLint = 0
        glGetIntegerv(gl(GL_NUM_EXTENSIONS), &count)
        for i in 0..<GLuint(max(0, count)) {
            if let name = glGetStringi(gl(GL_EXTENSIONS), i) { names.insert(String(cString: name)) }
        }
        if let name = glGetString(gl(GL_RENDERER)) { abilities.renderer = String(cString: name) }
        abilities.floatTargets = names.contains("GL_EXT_color_buffer_half_float") || names.contains("GL_EXT_color_buffer_float")
            || names.contains("EXT_color_buffer_float") || names.contains("EXT_color_buffer_half_float")
        abilities.tileResolve = names.contains("GL_EXT_multisampled_render_to_texture") && reality_gl_load_tile_resolve() != 0
        func samples(_ format: Int32) -> Int {
            var most: GLint = 1
            glGetInternalformativ(gl(GL_RENDERBUFFER), gl(format), gl(GL_SAMPLES), 1, &most)
            return max(1, Int(most))
        }
        abilities.byteSamples = samples(GL_RGBA8)
        if abilities.floatTargets { abilities.floatSamples = samples(GL_RGBA16F) }
        var alignment: GLint = 256
        glGetIntegerv(gl(GL_UNIFORM_BUFFER_OFFSET_ALIGNMENT), &alignment)
        abilities.uniformAlignment = max(16, Int(alignment))
        abilities.linksBeside = names.contains("GL_KHR_parallel_shader_compile")
        if names.contains(where: { $0.hasSuffix("EXT_texture_filter_anisotropic") }) { glGetFloatv(GLenum(0x84FF), &abilities.anisotropy) }
        while glGetError() != gl(GL_NO_ERROR) {}
        return abilities
    }
}
#endif
