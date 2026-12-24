#if SPRITEKIT_SHIM
import CRealityGL
import RealityKitShim
import SpriteKitShim

/// Draws `RealityFrame`s with GLES 3, on the thread and in the context it is
/// called on.
///
/// After a frame, what it switched on is off again and every mode it set is
/// GL's default (`restoreState`). What it bound is not: a renderer that shares
/// the context and remembers its own program, vertex array, textures, buffers,
/// blend or clear colour has to forget them and set them again.
public final class RealityGLRenderer: RealityExecutor, SKViewBackdropDevice {
    private var abilities = GLAbilities()
    /// The context that what it keeps is in (`GLObject.context`).
    private var context: Int?
    private let programs = GLPrograms()
    private let textures = GLSurfaceTextures()
    private let skies = GLSkies()
    private var targets: [GLTarget.Shape: GLTarget] = [:]
    private var layers: [GLTarget.Shape: GLTexture] = [:]
    private var shadows: GLShadows?
    private var joints: GLJoints?
    private var shine: GLObject?
    private var tone: GLObject?
    private var frameBuffer: GLObject?
    private var drawBuffer: GLObject?
    private var localBuffer: GLObject?
    private var nearbyBuffer: GLObject?
    /// Where the draws of each run of alike ones stand.
    private var placeBuffer: GLObject?
    private var emptyArray: GLObject?
    private var coverFramebuffer: GLObject?
    private var drawBytes: [UInt8] = []
    /// How many frames it has drawn.
    private var frames = 0
    private var joining = GLMesh.Joining(frame: 0)

    /// Whether a frame is drawn twice: first only how far off everything is,
    /// then the surfaces that show. The picture is the same. It is worth it
    /// where much hides much else and a pixel's shader is long; where the
    /// shader is short, the triangles cost more than they save.
    public var drawsDepthFirst = false

    /// What isn't drawn into while a program it takes isn't there yet: that is
    /// built beside the frames that follow. Whatever else is drawn meanwhile, as
    /// by the game when a clip ends, waits for its own.
    private var patient: RuntimeTexture?
    /// Whether that is what is being drawn into.
    private var holdsFrames = false
    /// Whether it was left as it was.
    private var isHolding = false

    /// Does `work`, which draws into `output`, and answers whether all of it was
    /// drawn, and what puts it on the screen is there too. If not, it can be
    /// once `isReady`.
    func drawIfReady(into output: RuntimeTexture, through effect: RealityPostEffect?, _ work: () throws -> Void) throws -> Bool {
        prepare()
        (patient, holdsFrames, isHolding) = (output, true, false)
        defer { (patient, holdsFrames) = (nil, false) }
        _ = try program(effect.map { .post($0.function) } ?? .present)
        try work()
        return !isHolding
    }

    /// Whether what a frame was left undrawn for is there by now.
    func isReady() throws -> Bool {
        prepare()
        return try programs.areReady()
    }

    /// Goes on with what no frame waits for, a program at a time.
    func buildAhead() { programs.buildAhead(abilities) }

    /// Whether some of that is still to come.
    package var isBuildingAhead: Bool { programs.isBuildingAhead }

    /// Whether any of the shadows of what stands still are kept.
    package var keepsShadows: Bool { shadows?.keepsSome ?? false }

    public init() {}

    /// The GPU's own name for itself.
    public var gpu: String { prepare(); return abilities.renderer }

    /// Puts it in charge of what every `RealityRenderer` draws.
    public func register() {
        RealityExecution.executor = self
        SKView.backdropDevice = self
    }

    public func sweep() { GLObject.deleteDropped() }

    /// Everything is made again as it is needed, in the next context.
    public func contextWillGo() {
        GLObject.context += 1
        forget()
    }

    private func forget() {
        context = nil
        targets = [:]
        layers = [:]
        shadows = nil
        joints = nil
        textures.contextLost()
        skies.contextLost()
        programs.contextLost()
    }

    /// Nil for one that the frame is left undrawn for. `isAlone` is what may be
    /// sent with others like it in another frame, or without them.
    private func program(_ kind: GLPrograms.Kind, isAlone: Bool = false) throws -> GLProgram? {
        guard holdsFrames else { return try programs.program(kind) }
        let program = try programs.ready(kind, isAlone: isAlone, abilities)
        if program == nil { isHolding = true }
        return program
    }

    /// Frees what it draws into, most of the memory it takes, while nothing
    /// is in 3D. The next frame makes it again. On the GL thread, between
    /// frames.
    public func rest() {
        targets = [:]
        layers = [:]
        shadows = nil
        joints = nil
        GLObject.deleteDropped()
    }

    /// The GL name of the texture behind one drawn into. 0 if nothing has
    /// been.
    public func name(of texture: any MTLTexture) -> UInt32 {
        guard let mine = (texture as? RuntimeTexture)?.backing as? GLTexture, !mine.object.isLost else { return 0 }
        return mine.object.name
    }

    // MARK: A frame

    public func draw(_ frame: RealityFrame, into texture: RuntimeTexture) throws {
        holdsFrames = texture === patient
        prepare()
        GLObject.deleteDropped()
        frames += 1
        joining = GLMesh.Joining(frame: frames)
        defer { restoreState() }
        dropUnused()
        let output = try GLTexture.behind(texture, abilities)
        let view = frame.viewport
        // The tone curve is for what is drawn and not the background, so then
        // the two are put together after it. So are they if the background,
        // and nothing else, shows through something.
        let isWhole = view.x == 0 && view.y == 0 && view.width == texture.width && view.height == texture.height
        let needsLayer = frame.isToneMapped || frame.background.map { $0.w < 1 } ?? true || !isWhole || frame.batches.contains { frame.draws[$0.lowerBound].surface.letsBackgroundThrough }
        let pixels = needsLayer ? (abilities.floatTargets ? GLPixels.float : .encodedBytes) : output.format
        let most = pixels == .float ? abilities.floatSamples : abilities.byteSamples
        var shape = GLTarget.Shape(width: view.width, height: view.height, pixels: pixels, samples: min(frame.samples, most))
        let layer = needsLayer ? layer(shape) : output
        let first = depthIndices(of: frame)
        // What fades goes twice.
        let faded = frame.fades.reduce(0) { $0 + frame.draws[$1.solid].reduce(0) { $0 + $1.indexCount } }
        shape.resolvesInTiles = shape.samples > 1 && abilities.tileResolve && frame.indexCount + first + faded <= Self.mostIndicesInTiles
        var target = target(shape)

        // First, as it binds what it sends.
        textures.send(frame)
        if !frame.skies.isEmpty, try skies.programs(for: frame).reduce(true, { try program($1) != nil && $0 }) { try skies.send(frame, programs, abilities, emptyArray: emptyArray) }
        setState()
        let chosen = try choosePrograms(for: frame, hasSamples: shape.samples > 1, hasDepthFirst: first > 0)
        if needsLayer { _ = try program(.composite(isToneMapped: frame.isToneMapped)) }
        let stride = send(frame, needsLayer: needsLayer)
        if !frame.joints.isEmpty {
            let held = joints ?? GLJoints()
            joints = held
            held.send(frame.joints)
        }
        try drawShadows(of: frame, stride: stride)
        // Before anything of the last picture is gone.
        guard !holdsFrames || !isHolding else { return }
        do {
            try target.begin(into: layer.object)
        } catch where target.resolvesInTiles {
            // Promised by the driver and not kept: the usual way, from now on.
            abilities.tileResolve = false
            targets = [:]
            shape.resolvesInTiles = false
            target = self.target(shape)
            try target.begin(into: layer.object)
        }
        glViewport(0, 0, GLsizei(view.width), GLsizei(view.height))
        let clear = needsLayer ? SIMD4<Float>(0, 0, 0, 1) : frame.background ?? SIMD4()
        glClearColor(clear.x, clear.y, clear.z, clear.w)
        glClear(GLbitfield(GL_COLOR_BUFFER_BIT | GL_DEPTH_BUFFER_BIT))
        try draw(frame, with: chosen, stride: stride, needsLayer: needsLayer, hasSamples: shape.samples > 1, hasDepthFirst: first > 0)
        target.end()
        if needsLayer { try composite(layer, over: frame.background, isToneMapped: frame.isToneMapped, into: output, at: view, height: texture.height) }
    }

    /// GL's defaults for all that a frame changes, whether or not it was
    /// drawn to its end.
    private func restoreState() {
        glDisable(gl(GL_DEPTH_TEST))
        glDepthFunc(gl(GL_LESS))
        glDepthMask(1)
        glDisable(gl(GL_CULL_FACE))
        glCullFace(gl(GL_BACK))
        glFrontFace(gl(GL_CCW))
        glDisable(gl(GL_BLEND))
        glBlendFunc(gl(GL_ONE), gl(GL_ZERO))
        glBlendColor(0, 0, 0, 0)
        glDisable(gl(GL_SAMPLE_ALPHA_TO_COVERAGE))
        glDisable(gl(GL_SCISSOR_TEST))
        glUseProgram(0)
        glBindVertexArray(0)
        textures.unbind()
        joints?.unbind()
        glActiveTexture(gl(GL_TEXTURE0))
        glBindFramebuffer(gl(GL_FRAMEBUFFER), 0)
    }

    private func setState() {
        glDisable(gl(GL_BLEND))
        glBlendEquation(gl(GL_FUNC_ADD))
        glBlendFunc(gl(GL_ONE), gl(GL_ONE_MINUS_SRC_ALPHA))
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

    /// Its maps, ready to be read.
    private func drawShadows(of frame: RealityFrame, stride: Int) throws {
        guard !frame.shadows.isEmpty else {
            if let shadows, shadows.lastUsed + Self.keptFrames <= frames { self.shadows = nil }
            return
        }
        // More lights take a larger one, and fewer keep it.
        let maps = if let shadows, !shadows.isLost, shadows.layers >= frame.shadowLayers { shadows } else { try GLShadows(layers: frame.shadowLayers) }
        shadows = maps
        maps.lastUsed = frames
        // The map isn't upside down, so front faces go the usual way round.
        glFrontFace(gl(GL_CCW))
        try maps.draw(frame, with: { [self] in try program($0, isAlone: $1) }, joining: &joining) { [textures, abilities, drawBuffer] program, surface, block in
            textures.bind(surface, for: program, abilities)
            glBindBufferRange(gl(GL_UNIFORM_BUFFER), Shaders.drawBinding, drawBuffer?.name ?? 0, GLintptr(block * stride), GLsizeiptr(DrawBlock.size))
        }
        glFrontFace(gl(GL_CW))
        maps.bind()
    }

    private func bind(_ texture: GLObject?, to unit: Int32) {
        glActiveTexture(gl(GL_TEXTURE0 + unit))
        glBindTexture(gl(GL_TEXTURE_2D), texture?.name ?? 0)
        glBindSampler(GLuint(unit), 0)
    }

    /// What each run is drawn with. Fewer if some of it isn't there.
    private func choosePrograms(for frame: RealityFrame, hasSamples: Bool, hasDepthFirst: Bool) throws -> [GLProgram] {
        var lights = Self.lights(of: frame), chosen: [GLProgram] = []
        chosen.reserveCapacity(frame.batches.count)
        for batch in frame.batches {
            let draw = frame.draws[batch.lowerBound], surface = draw.surface, isAlone = draw.instances == nil, way = draw.mesh.way(isInstanced: !isAlone || batch.count > 1, pose: draw.pose, draw.lacks)
            lights.skies = frame.countSkies(of: draw)
            if let program = try program(kind(of: surface, isFaded: draw.fade >= 0 && frame.fades[draw.fade].opacity < 1, lights, hasSamples: hasSamples, way), isAlone: isAlone) { chosen.append(program) }
            // And what `drawDepth` draws it with, if it does.
            guard hasDepthFirst || draw.fade >= 0, !surface.isBlended || draw.fade >= 0 else { continue }
            _ = try program(Self.hidesAll(surface) ? .depth(way) : kind(of: surface, isFaded: false, lights, hasSamples: hasSamples, way), isAlone: isAlone)
        }
        return chosen
    }

    private static func lights(of frame: RealityFrame) -> Shaders.Lights { Shaders.Lights(haveShadows: !frame.shadows.isEmpty || frame.hasSpotShadows, areLocal: frame.hasLocalLights) }

    /// What isn't seen through leaves an alpha of 1, or none in a layer: there
    /// it is how much shows through (`Shaders.composite`).
    private func draw(_ frame: RealityFrame, with chosen: [GLProgram], stride: Int, needsLayer: Bool, hasSamples: Bool, hasDepthFirst: Bool) throws {
        guard !frame.draws.isEmpty else { return }
        if hasDepthFirst { try drawDepth(of: frame, frame.batches.indices, stride: stride) }
        let lights = Self.lights(of: frame)
        var program: GLProgram?, mesh: LowLevelMesh?, bound: GLMesh?, wasInstanced = false, place = 0
        var culling: SurfaceDescription.Culling?, reads = true, writes = true, mix = Mix.none, fade = -1
        for (index, batch) in frame.batches.enumerated() {
            let draw = frame.draws[batch.lowerBound], surface = draw.surface, isInstanced = draw.instances != nil || batch.count > 1, way = draw.mesh.way(isInstanced: isInstanced, pose: draw.pose, draw.lacks)
            if draw.fade != fade {
                fade = draw.fade
                if fade >= 0, !frame.fades[fade].solid.isEmpty {
                    if !reads { glDepthFunc(gl(GL_LEQUAL)) }
                    if !writes { glDepthMask(1) }
                    Mix.none.set(after: mix, needsLayer: needsLayer)
                    mix = .none
                    let end = frame.batches[index...].firstIndex { $0.lowerBound >= frame.fades[fade].solid.upperBound } ?? frame.batches.count
                    try drawDepth(of: frame, index..<end, isFade: true, stride: stride, place: place, hasSamples: hasSamples, lights)
                    (program, mesh, bound, culling, reads, writes) = (nil, nil, nil, nil, true, true)
                }
            }
            let part = fade < 0 ? 1 : frame.fades[fade].opacity
            // As Apple's: one that lets the background through is blended with
            // whatever is behind it, once it fades.
            let isBlended = surface.isBlended || part < 1 && surface.letsBackgroundThrough
            let wanted = chosen[index]
            if wanted !== program {
                program = wanted
                glUseProgram(wanted.object.name)
            }
            if !surface.isPlain {
                textures.bind(surface, for: wanted, abilities)
                if isBlended, part < 1 { glUniform1f(wanted.place(of: "u_part"), part) }
            }
            if draw.mesh !== mesh || isInstanced != wasInstanced {
                mesh = draw.mesh
                wasInstanced = isInstanced
                bound = GLMesh.bind(draw.mesh, isInstanced: isInstanced)
            }
            if surface.culling != culling {
                culling = surface.culling
                surface.culling.set()
            }
            let wantedMix = Mix(isCut: hasSamples && surface.isCutOut, isBlended: isBlended, part: part)
            if wantedMix != mix {
                wantedMix.set(after: mix, needsLayer: needsLayer)
                mix = wantedMix
            }
            if surface.readsDepth != reads {
                reads = surface.readsDepth
                glDepthFunc(gl(reads ? GL_LEQUAL : GL_ALWAYS))
            }
            if surface.writesDepth != writes {
                writes = surface.writesDepth
                glDepthMask(GLboolean(writes ? 1 : 0))
            }
            if way.joints > 0 { wanted.pose(batch.count > 1 ? -1 : draw.pose) }
            if surface.modifier != nil { wanted.count(draw.counts, areCopies: draw.instances != nil) }
            if draw.sky >= 0 { skies.bind(draw.sky, of: frame, for: wanted) }
            glBindBufferRange(gl(GL_UNIFORM_BUFFER), Shaders.drawBinding, drawBuffer?.name ?? 0, GLintptr(index * stride), GLsizeiptr(DrawBlock.size))
            var instances: GLInstances?
            if let data = draw.instances {
                instances = GLInstances(data)
            } else if batch.count > 1, let placeBuffer {
                instances = GLInstances(buffer: placeBuffer, offset: place * MemoryLayout<float4x4>.stride, count: batch.count)
                place += batch.count
            }
            draw.part.draw(of: draw.mesh, bound, instances)
        }
        // The next clear needs it on.
        glDepthMask(1)
        glDisable(gl(GL_BLEND))
        glDisable(gl(GL_SAMPLE_ALPHA_TO_COVERAGE))
        glBlendFunc(gl(GL_ONE), gl(GL_ONE_MINUS_SRC_ALPHA))
    }

    private func kind(of surface: SurfaceDescription, isFaded: Bool, _ lights: Shaders.Lights, hasSamples: Bool, _ way: Shaders.Way) -> GLPrograms.Kind {
        guard surface.isPlain else {
            var look = SurfaceLook(surface, lights, hasSamples: hasSamples, way)
            look.isFaded = isFaded && (surface.isBlended || surface.letsBackgroundThrough)
            return .surface(look)
        }
        return surface.shading == .lit ? .lit(lights, way) : .unlit(isToneMapped: surface.isToneMapped, way)
    }

    /// How what is drawn is put over what is there.
    private struct Mix: Equatable {
        /// Whether its alpha picks its samples, and doesn't belong in them.
        var isCut: Bool
        var isBlended: Bool
        /// How much there is of what fades. The shaders leave that to the
        /// blending, but for the alpha of what is blended anyway.
        var part: Float

        static let none = Mix(isCut: false, isBlended: false, part: 1)
        private var isOn: Bool { self != .none }

        func set(after last: Mix, needsLayer: Bool) {
            if isOn != last.isOn { isOn ? glEnable(gl(GL_BLEND)) : glDisable(gl(GL_BLEND)) }
            if isCut != last.isCut { isCut ? glEnable(gl(GL_SAMPLE_ALPHA_TO_COVERAGE)) : glDisable(gl(GL_SAMPLE_ALPHA_TO_COVERAGE)) }
            if part < 1 { glBlendColor(0, 0, 0, part) }
            let source = gl(part < 1 ? GL_CONSTANT_ALPHA : GL_ONE)
            if isBlended {
                glBlendFuncSeparate(source, gl(GL_ONE_MINUS_SRC_ALPHA), gl(needsLayer ? GL_ZERO : GL_ONE), gl(GL_ONE_MINUS_SRC_ALPHA))
            } else {
                // What is there hides all behind it unless it is a layer,
                // whose alpha is how much shows through.
                let left = gl(part < 1 ? GL_ONE_MINUS_CONSTANT_ALPHA : GL_ZERO)
                glBlendFuncSeparate(source, left, gl(GL_ZERO), needsLayer ? left : gl(GL_ONE))
            }
        }
    }

    /// Whether something is among what `drawDepth` draws of a whole frame.
    private static func isSolid(_ draw: RealityFrame.Draw) -> Bool { draw.fade < 0 && !draw.surface.isBlended && hidesAll(draw.surface) }
    /// Whether it is all there, without holes, and where its mesh is.
    private static func hidesAll(_ surface: SurfaceDescription) -> Bool { !surface.isCutOut && !surface.hasHoles && surface.modifier == nil }

    /// How many indices `drawDepth` goes through. None if something solid
    /// ignores depth or leaves none: among those the order decides.
    private func depthIndices(of frame: RealityFrame) -> Int {
        guard drawsDepthFirst else { return 0 }
        var count = 0
        for batch in frame.batches {
            let surface = frame.draws[batch.lowerBound].surface
            guard surface.isBlended || surface.readsDepth && surface.writesDepth || frame.draws[batch.lowerBound].fade >= 0 else { return 0 }
            if Self.isSolid(frame.draws[batch.lowerBound]) { count += frame.draws[batch].reduce(0) { $0 + $1.indexCount } }
        }
        return count
    }

    /// What hides what, before any of it is shaded: in the whole frame, or in
    /// some of its runs, that fade as one. `place` is where the places of the
    /// first of them are.
    private func drawDepth(of frame: RealityFrame, _ batches: Range<Int>, isFade: Bool = false, stride: Int, place: Int = 0, hasSamples: Bool = false, _ lights: Shaders.Lights = .init()) throws {
        glColorMask(0, 0, 0, 0)
        defer { glColorMask(1, 1, 1, 1) }
        var program: GLProgram?, mesh: LowLevelMesh?, bound: GLMesh?, wasInstanced = false, hadOutline = false, place = place
        var culling: SurfaceDescription.Culling?
        for index in batches {
            let batch = frame.batches[index], draw = frame.draws[batch.lowerBound], surface = draw.surface, isInstanced = draw.instances != nil || batch.count > 1, way = draw.mesh.way(isInstanced: isInstanced, pose: draw.pose, draw.lacks)
            defer { if draw.instances == nil, batch.count > 1 { place += batch.count } }
            guard isFade ? surface.readsDepth && surface.writesDepth : Self.isSolid(draw) else { continue }
            // Only its own shaders know where it is.
            var lights = lights
            lights.skies = frame.countSkies(of: draw)
            let isWhole = Self.hidesAll(surface), wanted = try programs.program(isWhole ? .depth(way) : kind(of: surface, isFaded: false, lights, hasSamples: hasSamples, way))
            if wanted !== program {
                program = wanted
                glUseProgram(wanted.object.name)
            }
            if !isWhole { textures.bind(surface, for: wanted, abilities) }
            let isCut = hasSamples && surface.isCutOut
            if isCut { glEnable(gl(GL_SAMPLE_ALPHA_TO_COVERAGE)) }
            defer { if isCut { glDisable(gl(GL_SAMPLE_ALPHA_TO_COVERAGE)) } }
            // Joints need all of a vertex.
            let hasOutline = isWhole && way.joints == 0
            if draw.mesh !== mesh || isInstanced != wasInstanced || hasOutline != hadOutline {
                mesh = draw.mesh
                wasInstanced = isInstanced
                hadOutline = hasOutline
                bound = hasOutline ? GLMesh.bindOutline(of: draw.mesh, isInstanced: isInstanced, &joining) : GLMesh.bind(draw.mesh, isInstanced: isInstanced)
            }
            if surface.culling != culling {
                culling = surface.culling
                surface.culling.set()
            }
            if way.joints > 0 { wanted.pose(batch.count > 1 ? -1 : draw.pose) }
            if surface.modifier != nil { wanted.count(draw.counts, areCopies: draw.instances != nil) }
            glBindBufferRange(gl(GL_UNIFORM_BUFFER), Shaders.drawBinding, drawBuffer?.name ?? 0, GLintptr(index * stride), GLsizeiptr(DrawBlock.size))
            var instances: GLInstances?
            if let data = draw.instances {
                instances = GLInstances(data)
            } else if batch.count > 1, let placeBuffer {
                instances = GLInstances(buffer: placeBuffer, offset: place * MemoryLayout<float4x4>.stride, count: batch.count)
            }
            draw.part.draw(of: draw.mesh, bound, instances)
        }
    }

    /// The `Draw` block, as std140 lays it out.
    private enum DrawBlock {
        static let size = 176
    }

    /// Apple's depths go from 1 at the near plane to 0 at the far one.
    static let reversed = float4x4(SIMD4(1, 0, 0, 0), SIMD4(0, 1, 0, 0), SIMD4(0, 0, -0.5, 0), SIMD4(0, 0, 0.5, 1))

    /// Sends what the shaders read, and answers how far apart the draws'
    /// blocks are.
    private func send(_ frame: RealityFrame, needsLayer: Bool) -> Int {
        var head: [SIMD4<Float>] = []
        // Upside down, so that the first row is the picture's top, as Metal's
        // is.
        let flip = float4x4(diagonal: SIMD4(1, -1, 1, 1)) * frame.viewProjection
        let projection = Self.reversed * frame.projection
        for matrix in [flip, frame.view, projection, projection.inverse] { head += [matrix.columns.0, matrix.columns.1, matrix.columns.2, matrix.columns.3] }
        head.append(SIMD4(frame.cameraPosition, frame.time))
        let lights = frame.lights.prefix(Shaders.maximumLights)
        head.append(SIMD4(Float(bitPattern: UInt32(lights.count)), Float(bitPattern: needsLayer ? 0 : 1), Float(bitPattern: UInt32(clamping: frame.viewport.x)), Float(bitPattern: UInt32(clamping: frame.viewport.y))))
        for light in lights { head += [SIMD4(light.direction, Float(light.shadow ?? -1)), SIMD4(light.color, 0)] }
        // The block is bound whole, so it is sent whole.
        let end = 18 + Shaders.maximumLights * 2
        head += [SIMD4<Float>](repeating: SIMD4(), count: end + RealityFrame.maximumShadows * 5 - head.count)
        let whole = (half: Float(RealityFrame.shadowTexels) / 2, cover: Float(RealityFrame.shadowCover) / 2), quarter = Float(RealityFrame.spotShadowTexels) / 2
        for (index, shadow) in frame.shadows.enumerated() {
            // Across the map in texels, and from 0 to 1 away from the light.
            let cover = shadow.isQuarter ? quarter : whole.cover, middle = shadow.isQuarter ? SIMD2(Float(shadow.corner.x), Float(shadow.corner.y)) + quarter : SIMD2(repeating: whole.half)
            let place = float4x4(SIMD4(cover, 0, 0, 0), SIMD4(0, cover, 0, 0), SIMD4(0, 0, 0.5, 0), SIMD4(middle.x, middle.y, 0.5, 1)) * shadow.projection
            (head[end + index * 4], head[end + index * 4 + 1], head[end + index * 4 + 2], head[end + index * 4 + 3]) = place.columns
            head[end + RealityFrame.maximumShadows * 4 + index] = SIMD4(shadow.isQuarter ? 0 : shadow.offset, shadow.isQuarter ? shadow.offset : 0, Float(shadow.layer), shadow.isQuarter ? Float((shadow.corner.x + shadow.corner.y * 2) / RealityFrame.spotShadowTexels) : -1)
        }
        glBindBuffer(gl(GL_UNIFORM_BUFFER), frameBuffer?.name ?? 0)
        head.withUnsafeBytes { glBufferData(gl(GL_UNIFORM_BUFFER), GLsizeiptr($0.count), $0.baseAddress, gl(GL_STREAM_DRAW)) }
        glBindBufferBase(gl(GL_UNIFORM_BUFFER), Shaders.frameBinding, frameBuffer?.name ?? 0)

        if frame.hasLocalLights { sendLocalLights(of: frame) }

        let alignment = abilities.uniformAlignment
        let stride = (DrawBlock.size + alignment - 1) / alignment * alignment
        // A block a run: first those of what is drawn, then of the casters
        // whose own shaders shape them, in order.
        let shaped = frame.shadows.flatMap { shadow in shadow.batches.filter { shadow.casters[$0.lowerBound].surface != nil }.map { shadow.casters[$0] } }
        let size = stride * (frame.batches.count + shaped.count)
        if drawBytes.count < size { drawBytes = [UInt8](repeating: 0, count: size) }
        guard size > 0 else { return stride }
        sendPlaces(of: frame)
        drawBytes.withUnsafeMutableBytes { bytes in
            func write(_ placement: RealityFrame.Placement, _ surface: SurfaceDescription, part: Float = 1, at index: Int) {
                guard let block = bytes.baseAddress?.advanced(by: index * stride).assumingMemoryBound(to: SIMD4<Float>.self) else { return }
                (block[0], block[1], block[2], block[3]) = placement.world.columns
                block[4] = SIMD4(placement.normal.columns.0, 0)
                block[5] = SIMD4(placement.normal.columns.1, 0)
                block[6] = SIMD4(placement.normal.columns.2, 0)
                // A plain one's shader leaves the blending to this.
                let fades = surface.isPlain && surface.isBlended
                block[7] = SIMD4(surface.baseColor * (fades ? surface.opacity : 1), surface.roughness)
                block[8] = SIMD4(surface.emissive * (fades ? surface.opacity : 1), surface.metallic)
                block[9] = SIMD4(surface.specular, surface.isPlain && !surface.isBlended ? (needsLayer ? 0 : 1) : surface.opacity * (surface.isPlain ? part : 1), surface.opacityThreshold ?? 0, surface.emissiveIntensity)
                block[10] = surface.custom
            }
            for (index, batch) in frame.batches.enumerated() {
                let draw = frame.draws[batch.lowerBound]
                write(batch.count > 1 ? .origin : frame.placements[draw.placement], draw.surface, part: draw.fade < 0 ? 1 : frame.fades[draw.fade].opacity, at: index)
            }
            for (index, batch) in shaped.enumerated() {
                guard let caster = batch.first, let surface = caster.surface else { continue }
                write(batch.count > 1 ? .origin : frame.placements[caster.placement], surface, at: frame.batches.count + index)
            }
            glBindBuffer(gl(GL_UNIFORM_BUFFER), drawBuffer?.name ?? 0)
            glBufferData(gl(GL_UNIFORM_BUFFER), GLsizeiptr(size), bytes.baseAddress, gl(GL_STREAM_DRAW))
        }
        return stride
    }

    /// The blocks are bound whole, and so sent whole.
    private func sendLocalLights(of frame: RealityFrame) {
        var values: [SIMD4<Float>] = []
        values.reserveCapacity(Shaders.localValues)
        for light in frame.localLights {
            values.append(SIMD4(light.place, 1 / (light.radius * light.radius)))
            values.append(SIMD4(light.color, -light.exponent / 2))
            values.append(SIMD4(light.direction, 0))
            values.append(SIMD4(light.outer, 1 / (light.inner - light.outer), Float(light.shadow ?? -1), 0))
        }
        values += [SIMD4<Float>](repeating: SIMD4(), count: Shaders.localValues - values.count)
        values.append(SIMD4(frame.tile > 0 ? 1 / Float(frame.tile) : 0, Float(frame.tilesAcross), 0, 0))
        let runs = frame.tiles + [UInt32](repeating: 0, count: RealityFrame.maximumTiles - frame.tiles.count)
        let nearby = runs.withUnsafeBytes { Array($0) } + frame.nearby + [UInt8](repeating: 0, count: RealityFrame.maximumNearby - frame.nearby.count)
        let local = localBuffer ?? GLObject(.buffer), near = nearbyBuffer ?? GLObject(.buffer)
        (localBuffer, nearbyBuffer) = (local, near)
        func send(_ bytes: UnsafeRawBufferPointer, to buffer: GLObject, _ binding: UInt32) {
            glBindBuffer(gl(GL_UNIFORM_BUFFER), buffer.name)
            glBufferData(gl(GL_UNIFORM_BUFFER), GLsizeiptr(bytes.count), bytes.baseAddress, gl(GL_STREAM_DRAW))
            glBindBufferBase(gl(GL_UNIFORM_BUFFER), binding, buffer.name)
        }
        values.withUnsafeBytes { send($0, to: local, Shaders.localBinding) }
        nearby.withUnsafeBytes { send($0, to: near, Shaders.nearbyBinding) }
    }

    private func sendPlaces(of frame: RealityFrame) {
        let worlds = frame.batches.flatMap { $0.count > 1 ? frame.draws[$0].map { frame.world($0.placement, pose: $0.pose) } : [] }
        guard !worlds.isEmpty else { return }
        glBindBuffer(gl(GL_ARRAY_BUFFER), placeBuffer?.name ?? 0)
        worlds.withUnsafeBytes { glBufferData(gl(GL_ARRAY_BUFFER), GLsizeiptr($0.count), $0.baseAddress, gl(GL_STREAM_DRAW)) }
    }

    /// Puts a drawn layer into the output, over the background or what is
    /// there.
    private func composite(_ layer: GLTexture, over background: SIMD4<Float>?, isToneMapped: Bool, into output: GLTexture, at view: (x: Int, y: Int, width: Int, height: Int), height: Int) throws {
        glBindFramebuffer(gl(GL_FRAMEBUFFER), coverFramebuffer?.name ?? 0)
        glFramebufferTexture2D(gl(GL_FRAMEBUFFER), gl(GL_COLOR_ATTACHMENT0), gl(GL_TEXTURE_2D), output.object.name, 0)
        let isWhole = view.x == 0 && view.y == 0 && view.width == output.width && view.height == output.height
        if isWhole, background != nil {
            // Nothing there is kept, so a tiled GPU needn't read it back. Told
            // so by glInvalidateFramebuffer, ANGLE's Metal then throws away what
            // is drawn here too.
            glClear(GLbitfield(GL_COLOR_BUFFER_BIT))
        }
        if !isWhole { clear(output, around: view, alpha: isToneMapped ? 0 : 1) }
        glViewport(GLint(view.x), GLint(view.y), GLsizei(view.width), GLsizei(view.height))
        glDisable(gl(GL_DEPTH_TEST))
        glDisable(gl(GL_CULL_FACE))
        if background == nil {
            glEnable(gl(GL_BLEND))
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

    /// What is outside a part viewport isn't kept, as on Apple, where its alpha
    /// too hangs on tone mapping.
    private func clear(_ output: GLTexture, around view: (x: Int, y: Int, width: Int, height: Int), alpha: Float) {
        let right = view.x + view.width, bottom = view.y + view.height
        glEnable(gl(GL_SCISSOR_TEST))
        glClearColor(0, 0, 0, alpha)
        for (x, y, width, height) in [
            (0, 0, output.width, view.y), (0, bottom, output.width, output.height - bottom),
            (0, view.y, view.x, view.height), (right, view.y, output.width - right, view.height),
        ] where width > 0 && height > 0 {
            glScissor(GLint(x), GLint(y), GLsizei(width), GLsizei(height))
            glClear(GLbitfield(GL_COLOR_BUFFER_BIT))
        }
        glDisable(gl(GL_SCISSOR_TEST))
    }

    /// Stretches what a texture holds over the whole of the viewport of
    /// whatever is bound, encoded for a screen (`Shaders.present`) or as the
    /// game would have it, with its first row at the top.
    func present(_ texture: RuntimeTexture, through effect: RealityPostEffect? = nil) throws {
        prepare()
        guard let picture = texture.backing as? GLTexture, !picture.object.isLost else { return }
        let program = try programs.program(effect.map { .post($0.function) } ?? .present)
        glDisable(gl(GL_BLEND))
        glUseProgram(program.object.name)
        if let effect, case let place = program.place(of: "u_values"), place >= 0 {
            let values = (0..<RealityPostEffect.valueCount).map { effect.values.indices.contains($0) ? effect.values[$0] : SIMD4() }
            values.withUnsafeBytes { glUniform4fv(place, GLsizei(values.count), $0.bindMemory(to: Float.self).baseAddress) }
        }
        bind(picture.object, to: Shaders.layerUnit)
        glBindVertexArray(emptyArray?.name ?? 0)
        glDrawArrays(gl(GL_TRIANGLES), 0, 3)
        bind(nil, to: Shaders.layerUnit)
        glActiveTexture(gl(GL_TEXTURE0))
        glBindVertexArray(0)
        glUseProgram(0)
    }

    // MARK: What it keeps

    /// How many frames a target that nothing draws into any more is kept.
    private static let keptFrames = 8

    /// The most indices a pass draws with its samples resolved in tile memory.
    /// A phone's GPU that has no room left for a pass's triangles draws what
    /// it has and goes on, and there, as the extension allows, from the
    /// resolved picture: edges drawn so far then show what was behind them,
    /// whatever comes there later. A Mali-G72 does so somewhere between 3.2
    /// and 3.5 million indices. Renderbuffers keep their samples, for 5 ms a frame
    /// on it at 1600 × 720.
    private static let mostIndicesInTiles = 1_500_000

    /// Sizes change while a window does, and each target is large.
    private func dropUnused() {
        if targets.count > 1 { targets = targets.filter { $0.value.lastUsed + Self.keptFrames > frames } }
        if layers.count > 1 { layers = layers.filter { $0.value.lastUsed + Self.keptFrames > frames } }
    }

    private func target(_ shape: GLTarget.Shape) -> GLTarget {
        if let target = targets[shape], !target.isLost {
            target.lastUsed = frames
            return target
        }
        let target = GLTarget(shape)
        target.lastUsed = frames
        targets[shape] = target
        return target
    }

    private func layer(_ shape: GLTarget.Shape) -> GLTexture {
        if let layer = layers[shape], !layer.object.isLost {
            layer.lastUsed = frames
            return layer
        }
        let layer = GLTexture(width: shape.width, height: shape.height, format: shape.pixels)
        layer.lastUsed = frames
        layers[shape] = layer
        return layer
    }

    private func prepare() {
        guard context != GLObject.context else { return }
        // Another renderer may be what heard that the last one was lost.
        forget()
        context = GLObject.context
        abilities = GLAbilities.current()
        frameBuffer = GLObject(.buffer)
        drawBuffer = GLObject(.buffer)
        (localBuffer, nearbyBuffer) = (nil, nil)
        placeBuffer = GLObject(.buffer)
        emptyArray = GLObject(.vertexArray)
        coverFramebuffer = GLObject(.framebuffer)
        var shining: [Float] = []
        for (i, value) in LightTables.bounced.enumerated() { shining += [value, LightTables.reflected[i / LightTables.cosines]] }
        shine = .table(shining, width: LightTables.cosines, height: LightTables.roughnesses, channels: 2)
        tone = .table(LightTables.tone + LightTables.untone, width: LightTables.tone.count, height: 2, channels: 1)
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
        guard mine.format == .encodedBytes else { return bytes.map { Float($0) / 255 } }
        return bytes.enumerated().map { index, byte in
            let value = Float(byte) / 255
            guard index % 4 != 3 else { return value }
            return value <= 0.04045 ? value / 12.92 : Float(pow((Double(value) + 0.055) / 1.055, 2.4))
        }
    }
}
#endif
