#if SPRITEKIT_SHIM
import CRealityGL
import RealityKitShim
import SpriteKitShim

/// A texture of the game's on the GPU.
final class GLTexture {
    let object = GLObject(.texture)
    let format: GLPixels
    /// The frame it was last drawn in, for a layer.
    var lastUsed = 0

    let width: Int
    let height: Int

    init(width: Int, height: Int, format: GLPixels) {
        self.width = width
        self.height = height
        self.format = format
        glBindTexture(gl(GL_TEXTURE_2D), object.name)
        glTexStorage2D(gl(GL_TEXTURE_2D), 1, gl(format.storage), GLsizei(width), GLsizei(height))
        for (name, value) in [(GL_TEXTURE_MIN_FILTER, GL_LINEAR), (GL_TEXTURE_MAG_FILTER, GL_LINEAR), (GL_TEXTURE_WRAP_S, GL_CLAMP_TO_EDGE), (GL_TEXTURE_WRAP_T, GL_CLAMP_TO_EDGE)] {
            glTexParameteri(gl(GL_TEXTURE_2D), gl(name), value)
        }
    }

    /// The one behind `texture`, made if it has none.
    static func behind(_ texture: RuntimeTexture, _ abilities: GLAbilities) throws -> GLTexture {
        if let mine = texture.backing as? GLTexture, !mine.object.isLost { return mine }
        guard let format = GLPixels(texture.pixelFormat, abilities) else { throw RealityGLError("nothing is drawn into a \(texture.pixelFormat) texture") }
        let mine = GLTexture(width: texture.width, height: texture.height, format: format)
        texture.backing = mine
        // GLES doesn't promise that a new texture is clear.
        let framebuffer = GLObject(.framebuffer)
        glBindFramebuffer(gl(GL_FRAMEBUFFER), framebuffer.name)
        glFramebufferTexture2D(gl(GL_FRAMEBUFFER), gl(GL_COLOR_ATTACHMENT0), gl(GL_TEXTURE_2D), mine.object.name, 0)
        glDisable(gl(GL_SCISSOR_TEST))
        glColorMask(1, 1, 1, 1)
        glClearColor(0, 0, 0, 0)
        glClear(GLbitfield(GL_COLOR_BUFFER_BIT))
        glBindFramebuffer(gl(GL_FRAMEBUFFER), 0)
        return mine
    }
}

nonisolated struct GLPixels: Hashable {
    /// The sized format.
    var storage: Int32

    static let float = GLPixels(storage: GL_RGBA16F)
    static let bytes = GLPixels(storage: GL_RGBA8)
    static let encodedBytes = GLPixels(storage: GL_SRGB8_ALPHA8)

    private init(storage: Int32) { self.storage = storage }

    init?(_ format: MTLPixelFormat, _ abilities: GLAbilities) {
        switch format {
        // Without float targets, the encoded bytes keep the dark end smooth;
        // light over 1 is lost.
        case .rgba16Float: self = abilities.floatTargets ? .float : .encodedBytes
        case .rgba8Unorm, .bgra8Unorm: self = .bytes
        case .rgba8Unorm_srgb, .bgra8Unorm_srgb: self = .encodedBytes
        case .r8Unorm, .rg8Unorm, .r16Float, .rg16Float, .invalid, .depth32Float_stencil8, .stencil8: return nil
        }
    }
}

/// What a 3D pass draws into: a texture's colour, with samples and a depth
/// of its own, kept from frame to frame while the size is the same.
final class GLTarget {
    struct Shape: Hashable {
        var width: Int
        var height: Int
        var pixels: GLPixels
        var samples: Int
        /// Whether they are resolved in the GPU's own tile memory.
        var resolvesInTiles = false
    }

    let shape: Shape
    /// Where the pass draws.
    private let drawn = GLObject(.framebuffer)
    /// Where its samples are resolved to, if not in the tile memory.
    private let resolved: GLObject?
    private let color: GLObject?
    private let depth = GLObject(.renderbuffer)
    var resolvesInTiles: Bool { shape.resolvesInTiles }
    /// The frame it was last drawn in.
    var lastUsed = 0
    private var output: UInt64 = 0

    var isLost: Bool { drawn.isLost }

    init(_ shape: Shape) {
        self.shape = shape
        let isSampled = shape.samples > 1, resolvesInTiles = shape.resolvesInTiles
        let width = GLsizei(shape.width), height = GLsizei(shape.height), samples = GLsizei(shape.samples)
        glBindFramebuffer(gl(GL_FRAMEBUFFER), drawn.name)
        if isSampled, !resolvesInTiles {
            let color = GLObject(.renderbuffer)
            glBindRenderbuffer(gl(GL_RENDERBUFFER), color.name)
            glRenderbufferStorageMultisample(gl(GL_RENDERBUFFER), samples, gl(shape.pixels.storage), width, height)
            glFramebufferRenderbuffer(gl(GL_FRAMEBUFFER), gl(GL_COLOR_ATTACHMENT0), gl(GL_RENDERBUFFER), color.name)
            self.color = color
            resolved = GLObject(.framebuffer)
        } else {
            color = nil
            resolved = nil
        }
        glBindRenderbuffer(gl(GL_RENDERBUFFER), depth.name)
        if resolvesInTiles {
            reality_gl_renderbuffer_tile_samples(samples, gl(GL_DEPTH_COMPONENT24), width, height)
        } else if isSampled {
            glRenderbufferStorageMultisample(gl(GL_RENDERBUFFER), samples, gl(GL_DEPTH_COMPONENT24), width, height)
        } else {
            glRenderbufferStorage(gl(GL_RENDERBUFFER), gl(GL_DEPTH_COMPONENT24), width, height)
        }
        glFramebufferRenderbuffer(gl(GL_FRAMEBUFFER), gl(GL_DEPTH_ATTACHMENT), gl(GL_RENDERBUFFER), depth.name)
    }

    /// Binds it, to draw what will end up in `texture`.
    func begin(into texture: GLObject) throws {
        if output != texture.id {
            output = texture.id
            if let resolved {
                glBindFramebuffer(gl(GL_FRAMEBUFFER), resolved.name)
                glFramebufferTexture2D(gl(GL_FRAMEBUFFER), gl(GL_COLOR_ATTACHMENT0), gl(GL_TEXTURE_2D), texture.name, 0)
            }
            glBindFramebuffer(gl(GL_FRAMEBUFFER), drawn.name)
            if resolvesInTiles {
                reality_gl_framebuffer_tile_samples(texture.name, GLsizei(shape.samples))
            } else if resolved == nil {
                glFramebufferTexture2D(gl(GL_FRAMEBUFFER), gl(GL_COLOR_ATTACHMENT0), gl(GL_TEXTURE_2D), texture.name, 0)
            }
            let status = glCheckFramebufferStatus(gl(GL_FRAMEBUFFER))
            guard status == gl(GL_FRAMEBUFFER_COMPLETE) else {
                output = 0
                throw RealityGLError("a \(shape) target isn't complete: 0x\(String(status, radix: 16))")
            }
        }
        glBindFramebuffer(gl(GL_FRAMEBUFFER), drawn.name)
    }

    /// Resolves the samples, and lets go of what no one reads: a tiled GPU
    /// then never writes it out.
    func end() {
        var leftovers = [gl(GL_DEPTH_ATTACHMENT), gl(GL_COLOR_ATTACHMENT0)]
        if let resolved {
            glBindFramebuffer(gl(GL_DRAW_FRAMEBUFFER), resolved.name)
            let width = GLint(shape.width), height = GLint(shape.height)
            glBlitFramebuffer(0, 0, width, height, 0, 0, width, height, GLbitfield(GL_COLOR_BUFFER_BIT), gl(GL_NEAREST))
            glInvalidateFramebuffer(gl(GL_READ_FRAMEBUFFER), 2, &leftovers)
        } else {
            glInvalidateFramebuffer(gl(GL_FRAMEBUFFER), 1, &leftovers)
        }
    }
}
#endif
