import CAndroidShell
import Foundation
import GLESRenderer
import SpriteKitShim
import ShellCore

/// `RenderDevice` over GLES 3.
///
/// Every GL call in the runtime lives in this module. `GLESRenderer` next door
/// stays free of them, which is why its batching, shader translation and
/// projection can be tested on a Mac with no context at all.
public nonisolated final class GLDevice: RenderDevice {

    public init() {}

    /// Bytes every live texture this device made takes on the GPU (RGBA8's
    /// four a texel, a compressed texture's blocks, levels included), by
    /// name: the frame report's texture memory. Render targets aren't counted.
    private var textureSizes: [UInt32: Int] = [:]
    public private(set) var liveTextureBytes = 0

    func countTexture(_ name: UInt32, bytes: Int) {
        guard name != 0 else { return }
        liveTextureBytes += bytes - (textureSizes[name] ?? 0)
        textureSizes[name] = bytes
    }

    // MARK: Textures

    public func createTexture(width: Int, height: Int, pixels: Data?) -> UInt32 {
        var name: GLuint = 0
        glGenTextures(1, &name)
        guard name != 0 else {
            Log.error("glGenTextures gave 0")
            return 0
        }
        glBindTexture(GLenum(GL_TEXTURE_2D), name)

        // The art is premultiplied RGBA8 at 3x. Clamp, because an atlas page
        // holds many images and repeat would bleed one into the next; the
        // packer leaves a gutter for the same reason. Pages that must tile —
        // a ground texture, say — are packed whole and get repeat below.
        glTexParameteri(GLenum(GL_TEXTURE_2D), GLenum(GL_TEXTURE_MIN_FILTER), GL_LINEAR)
        glTexParameteri(GLenum(GL_TEXTURE_2D), GLenum(GL_TEXTURE_MAG_FILTER), GL_LINEAR)
        glTexParameteri(GLenum(GL_TEXTURE_2D), GLenum(GL_TEXTURE_WRAP_S), GL_CLAMP_TO_EDGE)
        glTexParameteri(GLenum(GL_TEXTURE_2D), GLenum(GL_TEXTURE_WRAP_T), GL_CLAMP_TO_EDGE)

        // Rows are tightly packed RGBA8, so one byte alignment rather than
        // the default four: a page whose width is not a multiple of four
        // would otherwise be read with a skew that grows down the image.
        glPixelStorei(GLenum(GL_UNPACK_ALIGNMENT), 1)

        // GL_RGBA8 rather than GL_RGBA. ES 3.0 treats the unsized form as a
        // hint and the driver may pick its own channel order for it — on the
        // emulator's ANGLE/SwiftShader it hands back BGRA, which turns the
        // cream to cyan. The sized format is unambiguous.
        if let pixels, !pixels.isEmpty {
            // PNG stores the top row first; GL takes the first row as v = 0,
            // which is the *bottom* of the texture. The asset index already
            // reports textureRect with a bottom-left origin, so uploading the
            // rows as they come would flip the page a second time and every
            // quad would sample a mirrored patch of the atlas — plausible
            // looking art, from the wrong asset.
            let upright = Premultiply.flippedRows(pixels, width: width, height: height)
            FrameCosts.time(.uploads) {
                upright.withUnsafeBytes { raw in
                    glTexImage2D(
                        GLenum(GL_TEXTURE_2D), 0, GL_RGBA8,
                        GLsizei(width), GLsizei(height), 0,
                        GLenum(GL_RGBA), GLenum(GL_UNSIGNED_BYTE), raw.baseAddress
                    )
                }
            }
        } else {
            glTexImage2D(
                GLenum(GL_TEXTURE_2D), 0, GL_RGBA8,
                GLsizei(width), GLsizei(height), 0,
                GLenum(GL_RGBA), GLenum(GL_UNSIGNED_BYTE), nil
            )
        }

        glBindTexture(GLenum(GL_TEXTURE_2D), 0)
        countTexture(name, bytes: width * height * 4)
        return name
    }

    public func createTexture(width: Int, height: Int, bottomFirst pixels: Data) -> UInt32 {
        let name = createTexture(width: width, height: height, pixels: nil)
        guard name != 0 else { return 0 }
        writeRows(name, width: width, y: 0, rowCount: height, pixels: pixels, byteOffset: 0)
        return name
    }

    public func writeRows(_ name: UInt32, width: Int, y: Int, rowCount: Int, pixels: Data, byteOffset: Int) {
        guard rowCount > 0, byteOffset >= 0, pixels.count >= byteOffset + width * rowCount * 4 else { return }
        FrameCosts.time(.uploads) {
            glBindTexture(GLenum(GL_TEXTURE_2D), name)
            glPixelStorei(GLenum(GL_UNPACK_ALIGNMENT), 1)
            pixels.withUnsafeBytes { raw in
                glTexSubImage2D(
                    GLenum(GL_TEXTURE_2D), 0, 0, GLint(y), GLsizei(width), GLsizei(rowCount),
                    GLenum(GL_RGBA), GLenum(GL_UNSIGNED_BYTE), raw.baseAddress?.advanced(by: byteOffset)
                )
            }
            glBindTexture(GLenum(GL_TEXTURE_2D), 0)
        }
    }

    /// Switches a page to repeat wrapping. The asset index marks the pages
    /// that hold one whole tiling image; an atlas page must never be set this
    /// way or its neighbours bleed in.
    public func copyRegion(of source: UInt32, x: Int, y: Int, width: Int, height: Int) -> UInt32 {
        guard width > 0, height > 0 else { return 0 }
        let copy = createTexture(width: width, height: height, pixels: nil)
        guard copy != 0 else { return 0 }
        var bound: GLint = 0
        glGetIntegerv(GLenum(GL_FRAMEBUFFER_BINDING), &bound)
        var framebuffers: [GLuint] = [0, 0]
        glGenFramebuffers(2, &framebuffers)
        glBindFramebuffer(GLenum(GL_READ_FRAMEBUFFER), framebuffers[0])
        glFramebufferTexture2D(GLenum(GL_READ_FRAMEBUFFER), GLenum(GL_COLOR_ATTACHMENT0), GLenum(GL_TEXTURE_2D), source, 0)
        glBindFramebuffer(GLenum(GL_DRAW_FRAMEBUFFER), framebuffers[1])
        glFramebufferTexture2D(GLenum(GL_DRAW_FRAMEBUFFER), GLenum(GL_COLOR_ATTACHMENT0), GLenum(GL_TEXTURE_2D), copy, 0)
        let complete = glCheckFramebufferStatus(GLenum(GL_READ_FRAMEBUFFER)) == GLenum(GL_FRAMEBUFFER_COMPLETE)
            && glCheckFramebufferStatus(GLenum(GL_DRAW_FRAMEBUFFER)) == GLenum(GL_FRAMEBUFFER_COMPLETE)
        if complete {
            // A blit is scissored like a draw, and a copy is asked for in the
            // middle of one: the first draw of a shaded sprite cuts its image
            // out (`ResourceCache.cutOut`), and if that draw is a band of an
            // effect's blur, the band's scissor is on. Only the part of the
            // copy inside it would be written, the rest left clear, and the
            // cut-out is kept: the image drew as nothing from then on.
            var scissored: GLint = 0
            glGetIntegerv(GLenum(GL_SCISSOR_TEST), &scissored)
            if scissored != 0 { glDisable(GLenum(GL_SCISSOR_TEST)) }
            glBlitFramebuffer(
                GLint(x), GLint(y), GLint(x + width), GLint(y + height),
                0, 0, GLint(width), GLint(height),
                GLbitfield(GL_COLOR_BUFFER_BIT), GLenum(GL_NEAREST)
            )
            if scissored != 0 { glEnable(GLenum(GL_SCISSOR_TEST)) }
        }
        glBindFramebuffer(GLenum(GL_FRAMEBUFFER), GLuint(bound))
        glDeleteFramebuffers(2, &framebuffers)
        guard complete else {
            Log.error("copying a texture's region: framebuffer incomplete")
            deleteTexture(copy)
            return 0
        }
        return copy
    }

    public func setRepeats(_ name: UInt32) {
        glBindTexture(GLenum(GL_TEXTURE_2D), name)
        glTexParameteri(GLenum(GL_TEXTURE_2D), GLenum(GL_TEXTURE_WRAP_S), GL_REPEAT)
        glTexParameteri(GLenum(GL_TEXTURE_2D), GLenum(GL_TEXTURE_WRAP_T), GL_REPEAT)
        glBindTexture(GLenum(GL_TEXTURE_2D), 0)
    }

    public func deleteTexture(_ name: UInt32) {
        liveTextureBytes -= textureSizes.removeValue(forKey: name) ?? 0
        var name = name
        glDeleteTextures(1, &name)
    }

    /// Rows bottom first, as GL takes them: no flip, unlike `createTexture`'s PNG rows.
    public func updateTexture(_ name: UInt32, width: Int, height: Int, pixels: Data) {
        guard pixels.count >= width * height * 4 else { return }
        var bound: GLint = 0
        glGetIntegerv(GLenum(GL_TEXTURE_BINDING_2D), &bound)
        glBindTexture(GLenum(GL_TEXTURE_2D), name)
        glPixelStorei(GLenum(GL_UNPACK_ALIGNMENT), 1)
        pixels.withUnsafeBytes { raw in
            glTexSubImage2D(GLenum(GL_TEXTURE_2D), 0, 0, 0, GLsizei(width), GLsizei(height), GLenum(GL_RGBA), GLenum(GL_UNSIGNED_BYTE), raw.baseAddress)
        }
        glBindTexture(GLenum(GL_TEXTURE_2D), GLuint(bound))
    }

    // MARK: Compressed textures

    /// Whether the context lists `GL_KHR_texture_compression_astc_ldr`
    /// (or the OES extension that includes it). GLES 3.0 promises only
    /// ETC2, but every GPU this game is likely to meet takes ASTC: Mali
    /// since the T6xx, Adreno since the 4xx, PowerVR since Series 6XT, and
    /// the emulator (which decodes it in software where its host can't).
    /// Read once, on the frame thread with the context current, the first
    /// time it's asked (`SceneRenderer.init`).
    public static let astcSupported: Bool = {
        var count: GLint = 0
        glGetIntegerv(GLenum(GL_NUM_EXTENSIONS), &count)
        var found = false
        for index in 0 ..< max(0, count) {
            guard let name = glGetStringi(GLenum(GL_EXTENSIONS), GLuint(index)) else { continue }
            let text = String(cString: UnsafeRawPointer(name).assumingMemoryBound(to: CChar.self))
            if text == "GL_KHR_texture_compression_astc_ldr" || text == "GL_OES_texture_compression_astc" { found = true }
        }
        Log.info("\(count) GL extensions; ASTC \(found ? "supported" : "not supported")")
        return found
    }()

    public var supportsASTC: Bool { Self.astcSupported }

    public func createTexture(compressed page: CompressedPage, levels: Int) -> UInt32 {
        let levels = max(1, min(levels, page.levels.count))
        var name: GLuint = 0
        glGenTextures(1, &name)
        guard name != 0 else {
            Log.error("glGenTextures gave 0")
            return 0
        }
        glBindTexture(GLenum(GL_TEXTURE_2D), name)
        // Trilinear where there are levels: the art is 3x, drawn smaller on
        // most screens and at a lower render scale smaller still, and a page
        // sampled at one level only aliases and reads more memory than it
        // shows. Atlas pages ship three levels and gutters a level-2 texel
        // wide (as the packer must make them), so no level pulls in a
        // neighbour.
        glTexParameteri(GLenum(GL_TEXTURE_2D), GLenum(GL_TEXTURE_MIN_FILTER), levels > 1 ? GL_LINEAR_MIPMAP_LINEAR : GL_LINEAR)
        glTexParameteri(GLenum(GL_TEXTURE_2D), GLenum(GL_TEXTURE_MAG_FILTER), GL_LINEAR)
        glTexParameteri(GLenum(GL_TEXTURE_2D), GLenum(GL_TEXTURE_WRAP_S), GL_CLAMP_TO_EDGE)
        glTexParameteri(GLenum(GL_TEXTURE_2D), GLenum(GL_TEXTURE_WRAP_T), GL_CLAMP_TO_EDGE)
        glTexParameteri(GLenum(GL_TEXTURE_2D), GLenum(GL_TEXTURE_MAX_LEVEL), GLint(levels - 1))
        while glGetError() != GLenum(GL_NO_ERROR) {}
        FrameCosts.time(.uploads) {
            for level in 0 ..< levels {
                let size = page.size(ofLevel: level)
                page.levels[level].withUnsafeBytes { raw in
                    glCompressedTexImage2D(
                        GLenum(GL_TEXTURE_2D), GLint(level), GLenum(page.format),
                        GLsizei(size.width), GLsizei(size.height), 0,
                        GLsizei(raw.count), raw.baseAddress
                    )
                }
            }
        }
        let error = glGetError()
        glBindTexture(GLenum(GL_TEXTURE_2D), 0)
        countTexture(name, bytes: page.levels.prefix(levels).reduce(0) { $0 + $1.count })
        guard error == GLenum(GL_NO_ERROR) else {
            Log.error("compressed upload \(page.width)x\(page.height) (format 0x\(String(page.format, radix: 16))) failed: 0x\(String(error, radix: 16))")
            deleteTexture(name)
            return 0
        }
        return name
    }

    public func generateMipmaps(_ name: UInt32, levels: Int) {
        glBindTexture(GLenum(GL_TEXTURE_2D), name)
        if levels > 0 {
            glTexParameteri(GLenum(GL_TEXTURE_2D), GLenum(GL_TEXTURE_MAX_LEVEL), GLint(levels - 1))
        }
        FrameCosts.time(.uploads) { glGenerateMipmap(GLenum(GL_TEXTURE_2D)) }
        if let base = textureSizes[name] {
            // RGBA8 levels: each a quarter of the last (a full chain, or `levels`).
            var bytes = base, level = base
            for _ in 1 ..< (levels > 0 ? levels : 16) { level /= 4; bytes += level }
            countTexture(name, bytes: bytes)
        }
        glTexParameteri(GLenum(GL_TEXTURE_2D), GLenum(GL_TEXTURE_MIN_FILTER), GL_LINEAR_MIPMAP_LINEAR)
        glBindTexture(GLenum(GL_TEXTURE_2D), 0)
    }

    // MARK: Render targets

    /// Read once: GLES 3.0 guarantees 2048, and an effect node covering a
    /// tablet's whole screen wants more than that.
    public lazy var maximumTextureSide: Int = {
        var value: GLint = 0
        glGetIntegerv(GLenum(GL_MAX_TEXTURE_SIZE), &value)
        return value > 0 ? Int(value) : 2048
    }()

    public func createRenderTarget(width: Int, height: Int, stencil: Bool) -> RenderTargetHandle? {
        guard width > 0, height > 0 else { return nil }

        var texture: GLuint = 0
        glGenTextures(1, &texture)
        guard texture != 0 else {
            Log.error("render target: glGenTextures gave 0")
            return nil
        }
        glBindTexture(GLenum(GL_TEXTURE_2D), texture)
        // Linear, because an effect's texture is sampled by the composite and
        // by whatever the game points at it; clamped, because sampling past
        // the edge of an effect's own bounds must fade out rather than wrap
        // the far side in.
        glTexParameteri(GLenum(GL_TEXTURE_2D), GLenum(GL_TEXTURE_MIN_FILTER), GL_LINEAR)
        glTexParameteri(GLenum(GL_TEXTURE_2D), GLenum(GL_TEXTURE_MAG_FILTER), GL_LINEAR)
        glTexParameteri(GLenum(GL_TEXTURE_2D), GLenum(GL_TEXTURE_WRAP_S), GL_CLAMP_TO_EDGE)
        glTexParameteri(GLenum(GL_TEXTURE_2D), GLenum(GL_TEXTURE_WRAP_T), GL_CLAMP_TO_EDGE)
        glTexImage2D(
            GLenum(GL_TEXTURE_2D), 0, GL_RGBA8,
            GLsizei(width), GLsizei(height), 0,
            GLenum(GL_RGBA), GLenum(GL_UNSIGNED_BYTE), nil
        )
        glBindTexture(GLenum(GL_TEXTURE_2D), 0)

        var framebuffer: GLuint = 0
        glGenFramebuffers(1, &framebuffer)
        guard framebuffer != 0 else {
            Log.error("render target: glGenFramebuffers gave 0")
            glDeleteTextures(1, &texture)
            return nil
        }
        glBindFramebuffer(GLenum(GL_FRAMEBUFFER), framebuffer)
        glFramebufferTexture2D(
            GLenum(GL_FRAMEBUFFER), GLenum(GL_COLOR_ATTACHMENT0),
            GLenum(GL_TEXTURE_2D), texture, 0
        )

        var stencilBuffer: GLuint = 0
        if stencil {
            glGenRenderbuffers(1, &stencilBuffer)
            glBindRenderbuffer(GLenum(GL_RENDERBUFFER), stencilBuffer)
            // GL_STENCIL_INDEX8 is the only stencil-only format ES 3.0 makes
            // renderable; depth-stencil would cost a depth buffer the whole
            // port has no use for (the draw order is the z order).
            glRenderbufferStorage(
                GLenum(GL_RENDERBUFFER), GLenum(GL_STENCIL_INDEX8),
                GLsizei(width), GLsizei(height)
            )
            glFramebufferRenderbuffer(
                GLenum(GL_FRAMEBUFFER), GLenum(GL_STENCIL_ATTACHMENT),
                GLenum(GL_RENDERBUFFER), stencilBuffer
            )
            glBindRenderbuffer(GLenum(GL_RENDERBUFFER), 0)
        }

        let status = glCheckFramebufferStatus(GLenum(GL_FRAMEBUFFER))
        glBindFramebuffer(GLenum(GL_FRAMEBUFFER), 0)
        guard status == GLenum(GL_FRAMEBUFFER_COMPLETE) else {
            Log.error("render target \(width)x\(height) incomplete: 0x\(String(status, radix: 16))")
            glDeleteFramebuffers(1, &framebuffer)
            glDeleteTextures(1, &texture)
            if stencilBuffer != 0 { glDeleteRenderbuffers(1, &stencilBuffer) }
            return nil
        }

        return RenderTargetHandle(
            framebuffer: framebuffer, texture: texture, stencil: stencilBuffer,
            width: width, height: height
        )
    }

    public func deleteRenderTarget(_ target: RenderTargetHandle) {
        var framebuffer = target.framebuffer
        var texture = target.texture
        var stencil = target.stencil
        if framebuffer != 0 { glDeleteFramebuffers(1, &framebuffer) }
        if texture != 0 { glDeleteTextures(1, &texture) }
        if stencil != 0 { glDeleteRenderbuffers(1, &stencil) }
    }

    // MARK: Programs

    public func createProgram(vertex: String, fragment: String) -> UInt32 {
        FrameCosts.time(.programs) { build(vertex: vertex, fragment: fragment) }
    }

    /// Where linked programs are kept between launches, when it's on.
    var programCache: ProgramCache?

    private func build(vertex: String, fragment: String) -> UInt32 {
        let create = { () -> GLuint in
            let program = glCreateProgram()
            if program == 0 { Log.error("glCreateProgram gave 0") }
            return program
        }
        if let programCache {
            return programCache.program(vertex: vertex, fragment: fragment, create: create) {
                link($0, vertex: vertex, fragment: fragment)
            }
        }
        let program = create()
        guard program != 0 else { return 0 }
        guard link(program, vertex: vertex, fragment: fragment) else {
            glDeleteProgram(program)
            return 0
        }
        return program
    }

    /// Compiles both stages into `program` and links it; the caller deletes
    /// it if this fails.
    private func link(_ program: GLuint, vertex: String, fragment: String) -> Bool {
        guard let vs = compile(vertex, kind: GLenum(GL_VERTEX_SHADER), label: "vertex") else { return false }
        defer { glDeleteShader(vs) }
        guard let fs = compile(fragment, kind: GLenum(GL_FRAGMENT_SHADER), label: "fragment") else { return false }
        defer { glDeleteShader(fs) }

        glAttachShader(program, vs)
        glAttachShader(program, fs)

        // Fixed locations, so the batcher's vertex layout needs no lookup and
        // every program shares one vertex array setup.
        glBindAttribLocation(program, Attribute.position, "a_position")
        glBindAttribLocation(program, Attribute.texCoord, "a_tex_coord")
        glBindAttribLocation(program, Attribute.colorMix, "a_color_mix")
        glBindAttribLocation(program, Attribute.blend, "a_blend")

        glLinkProgram(program)

        var linked: GLint = 0
        glGetProgramiv(program, GLenum(GL_LINK_STATUS), &linked)
        guard linked == GL_TRUE else {
            Log.error("link failed: \(programLog(program))")
            return false
        }
        return true
    }

    public func deleteProgram(_ name: UInt32) {
        glDeleteProgram(name)
    }

    private func compile(_ source: String, kind: GLenum, label: String) -> GLuint? {
        let shader = glCreateShader(kind)
        guard shader != 0 else {
            Log.error("glCreateShader(\(label)) gave 0")
            return nil
        }
        var bytes = Array(source.utf8CString)
        var length = GLint(bytes.count - 1)
        bytes.withUnsafeMutableBufferPointer { buffer in
            var pointer: UnsafePointer<GLchar>? = UnsafePointer(buffer.baseAddress)
            glShaderSource(shader, 1, &pointer, &length)
        }
        glCompileShader(shader)

        var compiled: GLint = 0
        glGetShaderiv(shader, GLenum(GL_COMPILE_STATUS), &compiled)
        guard compiled == GL_TRUE else {
            // The translated source goes to logcat with the error: the game's
            // shaders are assembled at run time, so the text that failed is
            // not in any file to go and read.
            Log.error("\(label) shader failed: \(shaderLog(shader))")
            Log.error("source was:\n\(source)")
            glDeleteShader(shader)
            return nil
        }
        return shader
    }

    private func shaderLog(_ shader: GLuint) -> String {
        var length: GLint = 0
        glGetShaderiv(shader, GLenum(GL_INFO_LOG_LENGTH), &length)
        guard length > 0 else { return "(no log)" }
        var buffer = [GLchar](repeating: 0, count: Int(length))
        glGetShaderInfoLog(shader, length, nil, &buffer)
        return String(cString: buffer)
    }

    private func programLog(_ program: GLuint) -> String {
        var length: GLint = 0
        glGetProgramiv(program, GLenum(GL_INFO_LOG_LENGTH), &length)
        guard length > 0 else { return "(no log)" }
        var buffer = [GLchar](repeating: 0, count: Int(length))
        glGetProgramInfoLog(program, length, nil, &buffer)
        return String(cString: buffer)
    }

    /// Fixed vertex attribute slots, matching the batcher's interleaving and
    /// the names `ShaderTranslator.spriteVertexShader` declares.
    public enum Attribute {
        public static let position: GLuint = 0
        public static let texCoord: GLuint = 1
        public static let colorMix: GLuint = 2
        public static let blend: GLuint = 3
    }
}
