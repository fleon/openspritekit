#if SPRITEKIT_SHIM
import CRealityGL
import Foundation
import RealityKitShim
import SpriteKitShim

/// Draws `RealityFrame`s with GLES 3, on the thread and in the context it is
/// called on. It binds what it needs each frame and leaves its state behind:
/// a renderer it shares the context with sets its own again.
public final class RealityGLRenderer: RealityExecutor {
    private var abilities = GLAbilities()
    private var isReady = false
    private let programs = GLPrograms()
    private var targets: [GLTarget.Shape: GLTarget] = [:]
    private var layers: [GLTarget.Shape: GLTexture] = [:]
    private var shine: GLObject?
    private var tone: GLObject?
    private var frameBuffer: GLObject?
    private var drawBuffer: GLObject?
    private var emptyArray: GLObject?
    private var coverFramebuffer: GLObject?
    private var drawBytes: [UInt8] = []

    public init() {}

    /// The GPU's own name for itself.
    public var gpu: String { prepare(); return abilities.renderer }

    /// Puts it in charge of what every `RealityRenderer` draws.
    public func register() { RealityExecution.executor = self }

    /// After the context is lost: everything is made again as it is needed.
    public func contextLost() {
        GLObject.context += 1
        isReady = false
        targets = [:]
        layers = [:]
    }

    /// The GL name of the texture behind one drawn into. 0 if nothing has
    /// been.
    public func name(of texture: any MTLTexture) -> UInt32 {
        ((texture as? RuntimeTexture)?.backing as? GLTexture)?.object.name ?? 0
    }

    // MARK: A frame

    public func draw(_ frame: RealityFrame, into texture: RuntimeTexture) throws {
        prepare()
        GLObject.deleteDropped()
        let output = try GLTexture.behind(texture, abilities)
        let view = frame.viewport
        // The tone curve is for what is drawn and not the background, so then
        // the two are put together after it.
        let isWhole = view.x == 0 && view.y == 0 && view.width == texture.width && view.height == texture.height
        let needsLayer = frame.isToneMapped || frame.background == nil || !isWhole
        let pixels = needsLayer ? (abilities.floatTargets ? GLPixels.float : .encodedBytes) : output.format
        let most = pixels == .float ? abilities.floatSamples : abilities.byteSamples
        let shape = GLTarget.Shape(width: view.width, height: view.height, pixels: pixels, samples: min(frame.samples, most))
        let target = target(shape)
        let layer = needsLayer ? layer(shape) : output

        setState()
        try target.begin(into: layer.object)
        glViewport(0, 0, GLsizei(view.width), GLsizei(view.height))
        let clear = needsLayer ? SIMD4<Float>() : frame.background ?? SIMD4()
        glClearColor(clear.x, clear.y, clear.z, clear.w)
        glClear(GLbitfield(GL_COLOR_BUFFER_BIT | GL_DEPTH_BUFFER_BIT))
        try draw(frame)
        target.end()
        if needsLayer { try composite(layer, over: frame.background, isToneMapped: frame.isToneMapped, into: output, at: view, height: texture.height) }
        glBindVertexArray(0)
        glBindFramebuffer(gl(GL_FRAMEBUFFER), 0)
    }

    private func setState() {
        glDisable(gl(GL_BLEND))
        glDisable(gl(GL_SCISSOR_TEST))
        glDisable(gl(GL_STENCIL_TEST))
        glEnable(gl(GL_DEPTH_TEST))
        glDepthFunc(gl(GL_LEQUAL))
        glDepthMask(1)
        // The picture is drawn upside down, which turns every triangle round.
        // A mirrored model's are left the wrong way round, as on Apple: it
        // shows its insides.
        glFrontFace(gl(GL_CW))
        glColorMask(1, 1, 1, 1)
        bind(shine, to: Shaders.shineUnit)
        bind(tone, to: Shaders.toneUnit)
    }

    private func bind(_ texture: GLObject?, to unit: Int32) {
        glActiveTexture(gl(GL_TEXTURE0 + unit))
        glBindTexture(gl(GL_TEXTURE_2D), texture?.name ?? 0)
        glBindSampler(GLuint(unit), 0)
    }

    private func draw(_ frame: RealityFrame) throws {
        guard !frame.draws.isEmpty else { return }
        let stride = send(frame)
        var program: GLProgram?, mesh: LowLevelMesh?
        var culling: SurfaceDescription.Culling?, reads = true, writes = true
        for (index, draw) in frame.draws.enumerated() {
            let surface = draw.surface
            let wanted = try programs.program(surface.shading == .lit ? .lit : .unlit(isToneMapped: surface.isToneMapped))
            if wanted !== program {
                program = wanted
                glUseProgram(wanted.object.name)
            }
            if draw.mesh !== mesh {
                mesh = draw.mesh
                GLMesh.bind(draw.mesh)
            }
            if surface.culling != culling {
                culling = surface.culling
                switch surface.culling {
                case .none: glDisable(gl(GL_CULL_FACE))
                case .front, .back:
                    glEnable(gl(GL_CULL_FACE))
                    glCullFace(gl(surface.culling == .front ? GL_FRONT : GL_BACK))
                }
            }
            if surface.readsDepth != reads {
                reads = surface.readsDepth
                glDepthFunc(gl(reads ? GL_LEQUAL : GL_ALWAYS))
            }
            if surface.writesDepth != writes {
                writes = surface.writesDepth
                glDepthMask(GLboolean(writes ? 1 : 0))
            }
            glBindBufferRange(gl(GL_UNIFORM_BUFFER), Shaders.drawBinding, drawBuffer?.name ?? 0, index * stride, DrawBlock.size)
            glDrawElements(
                gl(draw.part.topology.gl), GLsizei(draw.part.indexCount),
                gl(draw.mesh.descriptor.indexType == .uint16 ? GL_UNSIGNED_SHORT : GL_UNSIGNED_INT),
                UnsafeRawPointer(bitPattern: draw.part.indexOffset)
            )
        }
        // The next clear needs it on.
        glDepthMask(1)
    }

    /// The `Draw` block, as std140 lays it out.
    private enum DrawBlock {
        static let size = 160
    }

    /// Sends what the shaders read, and answers how far apart the draws'
    /// blocks are.
    private func send(_ frame: RealityFrame) -> Int {
        var head: [SIMD4<Float>] = []
        // Upside down, so that the first row is the picture's top, as Metal's
        // is.
        let flip = float4x4(diagonal: SIMD4(1, -1, 1, 1)) * frame.viewProjection
        head += [flip.columns.0, flip.columns.1, flip.columns.2, flip.columns.3, SIMD4(frame.cameraPosition, 1)]
        let lights = frame.lights.prefix(Shaders.maximumLights)
        head.append(SIMD4(Float(bitPattern: UInt32(lights.count)), 0, 0, 0))
        for light in lights { head += [SIMD4(light.direction, 0), SIMD4(light.color, 0)] }
        // The block is bound whole, so it is sent whole.
        head += [SIMD4<Float>](repeating: SIMD4(), count: 6 + Shaders.maximumLights * 2 - head.count)
        glBindBuffer(gl(GL_UNIFORM_BUFFER), frameBuffer?.name ?? 0)
        head.withUnsafeBytes { glBufferData(gl(GL_UNIFORM_BUFFER), GLsizeiptr($0.count), $0.baseAddress, gl(GL_STREAM_DRAW)) }
        glBindBufferBase(gl(GL_UNIFORM_BUFFER), Shaders.frameBinding, frameBuffer?.name ?? 0)

        let alignment = abilities.uniformAlignment
        let stride = (DrawBlock.size + alignment - 1) / alignment * alignment
        let size = stride * frame.draws.count
        if drawBytes.count < size { drawBytes = [UInt8](repeating: 0, count: size) }
        drawBytes.withUnsafeMutableBytes { bytes in
            for (index, draw) in frame.draws.enumerated() {
                let placement = frame.placements[draw.placement], surface = draw.surface
                let block = (bytes.baseAddress ?? UnsafeMutableRawPointer(bitPattern: 16)!).advanced(by: index * stride).assumingMemoryBound(to: SIMD4<Float>.self)
                (block[0], block[1], block[2], block[3]) = placement.world.columns
                block[4] = SIMD4(placement.normal.columns.0, 0)
                block[5] = SIMD4(placement.normal.columns.1, 0)
                block[6] = SIMD4(placement.normal.columns.2, 0)
                block[7] = SIMD4(surface.baseColor, surface.roughness)
                block[8] = SIMD4(surface.emissive, surface.metallic)
                block[9] = SIMD4(surface.specular, 0, 0, 0)
            }
            glBindBuffer(gl(GL_UNIFORM_BUFFER), drawBuffer?.name ?? 0)
            glBufferData(gl(GL_UNIFORM_BUFFER), GLsizeiptr(size), bytes.baseAddress, gl(GL_STREAM_DRAW))
        }
        return stride
    }

    /// Puts a drawn layer into the output, over the background or what is
    /// there.
    private func composite(_ layer: GLTexture, over background: SIMD4<Float>?, isToneMapped: Bool, into output: GLTexture, at view: (x: Int, y: Int, width: Int, height: Int), height: Int) throws {
        glBindFramebuffer(gl(GL_FRAMEBUFFER), coverFramebuffer?.name ?? 0)
        glFramebufferTexture2D(gl(GL_FRAMEBUFFER), gl(GL_COLOR_ATTACHMENT0), gl(GL_TEXTURE_2D), output.object.name, 0)
        glViewport(GLint(view.x), GLint(view.y), GLsizei(view.width), GLsizei(view.height))
        glDisable(gl(GL_DEPTH_TEST))
        glDisable(gl(GL_CULL_FACE))
        if background == nil {
            glEnable(gl(GL_BLEND))
            glBlendFunc(gl(GL_ONE), gl(GL_ONE_MINUS_SRC_ALPHA))
        }
        let program = try programs.program(.composite(isToneMapped: isToneMapped))
        glUseProgram(program.object.name)
        bind(layer.object, to: Shaders.layerUnit)
        let color = background ?? SIMD4()
        glUniform2i(program.place(of: "u_origin"), GLint(view.x), GLint(view.y))
        glUniform4f(program.place(of: "u_background"), color.x, color.y, color.z, color.w)
        glBindVertexArray(emptyArray?.name ?? 0)
        glDrawArrays(gl(GL_TRIANGLES), 0, 3)
        glDisable(gl(GL_BLEND))
        bind(nil, to: Shaders.layerUnit)
    }

    // MARK: What it keeps

    private func target(_ shape: GLTarget.Shape) -> GLTarget {
        if let target = targets[shape], !target.isLost { return target }
        // Sizes change while a window does, and each target is large.
        if targets.count >= 3 { targets = [:] }
        let target = GLTarget(shape, abilities)
        targets[shape] = target
        return target
    }

    private func layer(_ shape: GLTarget.Shape) -> GLTexture {
        if let layer = layers[shape], !layer.object.isLost { return layer }
        if layers.count >= 3 { layers = [:] }
        let layer = GLTexture(width: shape.width, height: shape.height, format: shape.pixels)
        layers[shape] = layer
        return layer
    }

    private func prepare() {
        guard !isReady else { return }
        isReady = true
        abilities = GLAbilities.current()
        frameBuffer = GLObject(.buffer)
        drawBuffer = GLObject(.buffer)
        emptyArray = GLObject(.vertexArray)
        coverFramebuffer = GLObject(.framebuffer)
        var shining: [Float] = []
        for (i, value) in LightTables.bounced.enumerated() { shining += [value, LightTables.reflected[i / LightTables.cosines]] }
        shine = table(shining, width: LightTables.cosines, height: LightTables.roughnesses, channels: 2)
        tone = table(LightTables.tone + LightTables.untone, width: LightTables.tone.count, height: 2, channels: 1)
    }

    /// A small table of numbers, read between its entries.
    private func table(_ values: [Float], width: Int, height: Int, channels: Int) -> GLObject {
        let texture = GLObject(.texture)
        glActiveTexture(gl(GL_TEXTURE0))
        glBindTexture(gl(GL_TEXTURE_2D), texture.name)
        glPixelStorei(gl(GL_UNPACK_ALIGNMENT), 4)
        glTexImage2D(
            gl(GL_TEXTURE_2D), 0, channels == 2 ? GL_RG16F : GL_R16F, GLsizei(width), GLsizei(height), 0,
            gl(channels == 2 ? GL_RG : GL_RED), gl(GL_FLOAT), values
        )
        for (name, value) in [(GL_TEXTURE_MIN_FILTER, GL_LINEAR), (GL_TEXTURE_MAG_FILTER, GL_LINEAR), (GL_TEXTURE_WRAP_S, GL_CLAMP_TO_EDGE), (GL_TEXTURE_WRAP_T, GL_CLAMP_TO_EDGE)] {
            glTexParameteri(gl(GL_TEXTURE_2D), gl(name), value)
        }
        return texture
    }

    // MARK: Measuring

    private var fences: [GLsync?] = []

    /// Waits until the GPU is at most `frames` behind, as a display's queue
    /// would: frame times then come to what the GPU keeps up with.
    public func wait(framesBehind frames: Int) {
        fences.append(glFenceSync(gl(GL_SYNC_GPU_COMMANDS_COMPLETE), 0))
        glFlush()
        while fences.count > frames {
            let fence = fences.removeFirst()
            _ = glClientWaitSync(fence, GLbitfield(GL_SYNC_FLUSH_COMMANDS_BIT), 5_000_000_000)
            glDeleteSync(fence)
        }
    }

    // MARK: Reading back

    /// What a texture holds, as linear RGBA floats, its top row first. For
    /// tests and the parity run: it waits for the GPU.
    public func read(_ texture: RuntimeTexture) throws -> [Float] {
        prepare()
        let mine = try GLTexture.behind(texture, abilities)
        glBindFramebuffer(gl(GL_FRAMEBUFFER), coverFramebuffer?.name ?? 0)
        glFramebufferTexture2D(gl(GL_FRAMEBUFFER), gl(GL_COLOR_ATTACHMENT0), gl(GL_TEXTURE_2D), mine.object.name, 0)
        defer { glBindFramebuffer(gl(GL_FRAMEBUFFER), 0) }
        let count = texture.width * texture.height * 4
        if mine.format == .float {
            var values = [Float](repeating: 0, count: count)
            glReadPixels(0, 0, GLsizei(texture.width), GLsizei(texture.height), gl(GL_RGBA), gl(GL_FLOAT), &values)
            return values
        }
        var bytes = [UInt8](repeating: 0, count: count)
        glReadPixels(0, 0, GLsizei(texture.width), GLsizei(texture.height), gl(GL_RGBA), gl(GL_UNSIGNED_BYTE), &bytes)
        return bytes.map { Float($0) / 255 }
    }
}
#endif
