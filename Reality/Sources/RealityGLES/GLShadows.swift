#if SPRITEKIT_SHIM
import CRealityGL
import RealityKitShim
import SpriteKitShim

/// The lights' shadow maps, a layer or a quarter of one each: how far from the
/// light the first thing in its way is.
final class GLShadows {
    private let maps: GLDepthLayers
    /// Maps of what stands still alone, once there is enough of it to be
    /// worth one: each frame then draws the rest over a copy.
    private var stillMaps: GLDepthLayers?
    private var drawn = [Drawn?](repeating: nil, count: RealityFrame.maximumShadows)
    /// Where the alike ones stand.
    private let places = GLObject(.buffer)
    /// Whether the map being drawn has all its casters.
    private var hasAll = true
    /// The frame it was last used in.
    var lastUsed = 0

    var layers: Int { maps.layers.count }
    var isLost: Bool { maps.texture.isLost }
    /// Whether any of what stands still is in a map of its own.
    var keepsSome: Bool { stillMaps != nil }

    /// What a layer holds, to leave it be while nothing in it moves.
    fileprivate struct Drawn {
        struct Caster: Equatable {
            var world: float4x4
            var mesh: ObjectIdentifier
            var version: UInt64
            var offset: Int
            var count: Int
            var topology: MTLPrimitiveType
            var pose: UInt64
            var instances: ObjectIdentifier?
            var instanceCount: Int
            var culling: SurfaceDescription.Culling
            var surface: SurfaceDescription?
            var texels: [Texels]
        }

        /// What a texture held.
        struct Texels: Equatable {
            var storage: ObjectIdentifier
            var version: UInt64
        }

        var projection: float4x4
        var area: Area
        var casters: [Caster]
        /// For how many of the maps drawn each has been as it is.
        var ages: [Int]
        /// Which are in the map of what stands still. Empty without one.
        var isKept: [Bool] = []
        /// Held, so that nothing else takes their identities.
        var held: [AnyObject]
    }

    /// Where a map is.
    struct Area: Equatable {
        var layer: Int
        var x: Int
        var y: Int
        var size: Int

        init(_ shadow: RealityFrame.Shadow) { (layer, x, y, size) = (shadow.layer, shadow.corner.x, shadow.corner.y, shadow.isQuarter ? RealityFrame.spotShadowTexels : RealityFrame.shadowTexels) }
    }

    init(layers: Int) throws { maps = try GLDepthLayers(count: layers) }

    /// Draws the maps that changed. Depth testing and writing are on, with
    /// nearer or as near passing.
    /// `prepare` readies one its own shaders shape, of which `block` is the uniforms, and
    /// `joining` is `GLMesh.bindOutline`'s. Without its program one is left out,
    /// and the map drawn again next time.
    func draw(_ frame: RealityFrame, with program: @escaping (GLPrograms.Kind, _ isAlone: Bool) throws -> GLProgram?, joining: inout GLMesh.Joining, _ prepare: @escaping (_ program: GLProgram, _ surface: SurfaceDescription, _ block: Int) -> Void) throws {
        // A map no one reads needn't keep its meshes.
        for index in frame.shadows.count..<drawn.count { drawn[index] = nil }
        // One that couldn't be drawn may have been over where others are.
        var isDone = false
        defer { if !isDone { drawn = drawn.map { _ in nil } } }
        var block = frame.batches.count
        for (index, shadow) in frame.shadows.enumerated() {
            let first = block
            block += shadow.batches.count { shadow.casters[$0.lowerBound].surface != nil }
            let casters = shadow.casters.map { caster in
                Drawn.Caster(
                    world: frame.placements[caster.placement].world, mesh: ObjectIdentifier(caster.mesh),
                    version: caster.mesh.version &+ (caster.instances?.bytes.version ?? 0),
                    offset: caster.part.indexOffset, count: caster.part.indexCount, topology: caster.part.topology, pose: caster.poseVersion,
                    instances: caster.instances.map(ObjectIdentifier.init), instanceCount: caster.instances?.drawnCount ?? 1, culling: caster.culling,
                    surface: caster.surface, texels: caster.surface?.textures?.texels.map { .init(storage: ObjectIdentifier($0.storage), version: $0.version) } ?? []
                )
            }
            // The game's own shaders may move it, or its holes, with the time.
            let shifts = shadow.casters.map { $0.surface?.readsTime ?? false }, area = Area(shadow), last = drawn[index].flatMap { $0.area == area ? $0 : nil }
            if let last, last.projection == shadow.projection, last.casters == casters, !shifts.contains(true) { continue }
            drawn[index] = nil
            var now = Drawn(
                projection: shadow.projection, area: area, casters: casters, ages: [Int](repeating: 0, count: casters.count),
                held: shadow.casters.map(\.mesh) + shadow.casters.compactMap(\.instances) + shadow.casters.flatMap { $0.surface?.textures?.texels.map(\.storage) ?? [] }
            )
            if let last, last.projection == shadow.projection { now.follow(last, shifts: shifts) }
            hasAll = true
            let pass = Pass(shadow: shadow, frame: frame, program: program, prepare: prepare, first: first)
            if now.keepsMore() {
                now.isKept = now.ages.map { $0 >= Drawn.settled }
                let still = if let stillMaps, !stillMaps.texture.isLost { stillMaps } else { try GLDepthLayers(count: layers) }
                stillMaps = still
                try draw(pass, now.isKept, into: still.layers[area.layer], &joining)
            }
            if now.isKept.isEmpty {
                try draw(pass, nil, into: maps.layers[area.layer], &joining)
            } else if let stillMaps {
                stillMaps.copy(area, to: maps)
                try draw(pass, now.isKept.map { !$0 }, into: maps.layers[area.layer], isOver: true, &joining)
            }
            if hasAll { drawn[index] = now }
        }
        if !drawn.contains(where: { !($0?.isKept.isEmpty ?? true) }) { stillMaps = nil }
        isDone = true
    }

    private struct Pass {
        var shadow: RealityFrame.Shadow
        var frame: RealityFrame
        var program: (GLPrograms.Kind, _ isAlone: Bool) throws -> GLProgram?
        var prepare: (GLProgram, SurfaceDescription, Int) -> Void
        /// Where the uniforms of those their own shaders shape begin.
        var first: Int
    }

    /// Draws all the casters or the `chosen`, over what the layer holds with
    /// `isOver`.
    private func draw(_ pass: Pass, _ chosen: [Bool]?, into layer: GLObject, isOver: Bool = false, _ joining: inout GLMesh.Joining) throws {
        let shadow = pass.shadow, frame = pass.frame, area = Area(shadow), texels = area.size, cover = shadow.isQuarter ? texels : RealityFrame.shadowCover
        glBindFramebuffer(gl(GL_FRAMEBUFFER), layer.name)
        glViewport(GLint(area.x), GLint(area.y), GLsizei(texels), GLsizei(texels))
        glEnable(gl(GL_SCISSOR_TEST))
        defer { glDisable(gl(GL_SCISSOR_TEST)) }
        glScissor(GLint(area.x), GLint(area.y), GLsizei(texels), GLsizei(texels))
        if !isOver { glClear(GLbitfield(GL_DEPTH_BUFFER_BIT)) }
        if !shadow.isQuarter {
            // The rim, which begins and ends in the middle of a texel, stays
            // empty. Of the texels on its line the left and the top ones are
            // drawn.
            let rim = (texels - cover) / 2
            glScissor(GLint(rim), GLint(rim + 1), GLsizei(cover), GLsizei(cover))
        }
        let scale = Float(cover) / Float(texels), projection = float4x4(diagonal: SIMD4(scale, scale, 1, 1)) * shadow.projection
        /// What a shader is told, which knows nothing of the map's rim.
        let sight = RealityGLRenderer.reversed * shadow.projection * shadow.view.inverse
        let batches = shadow.batches.map { batch in batch.filter { chosen?[$0] ?? true } }
        var current: GLProgram?, block = pass.first
        var mesh: LowLevelMesh?, bound: GLMesh?, wasInstanced = false, hadOutline = false, culling: SurfaceDescription.Culling?, placement = -1
        // One of a run keeps to the run's way, which its uniforms are for.
        let worlds = zip(shadow.batches, batches).flatMap { all, some in all.count > 1 ? some.map { frame.world(shadow.casters[$0].placement, pose: shadow.casters[$0].pose) } : [] }
        if !worlds.isEmpty {
            glBindBuffer(gl(GL_ARRAY_BUFFER), places.name)
            worlds.withUnsafeBytes { glBufferData(gl(GL_ARRAY_BUFFER), GLsizeiptr($0.count), $0.baseAddress, gl(GL_STREAM_DRAW)) }
        }
        var next = 0
        for (batch, some) in zip(shadow.batches, batches) {
            let caster = shadow.casters[batch.lowerBound], isInstanced = caster.instances != nil || batch.count > 1, isWhole = caster.surface == nil, way = caster.mesh.way(isInstanced: isInstanced, pose: caster.pose, caster.lacks)
            defer { if !isWhole { block += 1 } }
            guard !some.isEmpty else { continue }
            guard let wanted = try pass.program(caster.surface.map { .surface(SurfaceLook(caster: $0, way)) } ?? .shadow(way.placesOnly), caster.instances == nil) else {
                hasAll = false
                if caster.instances == nil, batch.count > 1 { next += some.count }
                continue
            }
            if wanted !== current {
                current = wanted
                placement = -1
                glUseProgram(wanted.object.name)
                if !isWhole { wanted.look(from: shadow.view, sight) }
            }
            if let surface = caster.surface {
                pass.prepare(wanted, surface, block)
                if surface.modifier != nil { wanted.count(caster.counts, areCopies: caster.instances != nil) }
            }
            // Joints need all of a vertex.
            let hasOutline = isWhole && way.joints == 0
            if caster.mesh !== mesh || isInstanced != wasInstanced || hasOutline != hadOutline {
                mesh = caster.mesh
                wasInstanced = isInstanced
                hadOutline = hasOutline
                bound = hasOutline ? GLMesh.bindOutline(of: caster.mesh, isInstanced: isInstanced, &joining) : GLMesh.bind(caster.mesh, isInstanced: isInstanced)
            }
            if caster.culling != culling {
                culling = caster.culling
                caster.culling.set()
            }
            if way.joints > 0 { wanted.pose(batch.count > 1 ? -1 : caster.pose) }
            if batch.count > 1 {
                placement = -1
                var matrix = projection
                withUnsafeBytes(of: &matrix) { glUniformMatrix4fv(wanted.place(of: "u_place"), 1, 0, $0.bindMemory(to: GLfloat.self).baseAddress) }
            } else if caster.placement != placement {
                placement = caster.placement
                var matrix = projection * frame.placements[placement].world
                withUnsafeBytes(of: &matrix) { glUniformMatrix4fv(wanted.place(of: "u_place"), 1, 0, $0.bindMemory(to: GLfloat.self).baseAddress) }
            }
            var instances: GLInstances?
            if let data = caster.instances {
                instances = GLInstances(data)
            } else if batch.count > 1 {
                instances = GLInstances(buffer: places, offset: next * MemoryLayout<float4x4>.stride, count: some.count)
                next += some.count
            }
            caster.part.draw(of: caster.mesh, bound, instances)
        }
    }

    func bind() {
        glActiveTexture(gl(GL_TEXTURE0 + Shaders.shadowUnit))
        glBindTexture(gl(GL_TEXTURE_2D_ARRAY), maps.texture.name)
        glBindSampler(GLuint(Shaders.shadowUnit), 0)
    }
}

extension GLShadows.Drawn {
    /// How many maps a caster is drawn into as it is before it is taken for
    /// one that stands still.
    static let settled = 4

    private func indices(where isCounted: (Int) -> Bool) -> Int {
        casters.indices.reduce(0) { isCounted($1) ? $0 + casters[$1].count * casters[$1].instanceCount : $0 }
    }

    /// Where each run of casters of one part of one mesh is: they are sorted
    /// so, and a character may be of another mesh in every frame.
    private var runs: [Run: Range<Int>] {
        var runs: [Run: Range<Int>] = [:], start = 0
        for index in casters.indices.dropFirst() where Run(casters[index]) != Run(casters[start]) {
            runs[Run(casters[start])] = start..<index
            start = index
        }
        if !casters.isEmpty { runs[Run(casters[start])] = start..<casters.count }
        return runs
    }

    private struct Run: Hashable {
        var mesh: ObjectIdentifier
        var offset: Int
        var culling: SurfaceDescription.Culling
        var isShaped: Bool

        init(_ caster: Caster) { (mesh, offset, culling, isShaped) = (caster.mesh, caster.offset, caster.culling, caster.surface != nil) }
    }

    /// Takes over from the last map how long each has stood still, and what
    /// is kept if all of that is still there. A run is gone through in order
    /// and few places are looked at for each: one not found counts as new.
    mutating func follow(_ last: Self, shifts: [Bool]) {
        let lastRuns = last.runs
        var matches = [Int](repeating: -1, count: casters.count), found = 0
        for (run, range) in runs {
            guard let lastRange = lastRuns[run] else { continue }
            var old = lastRange.lowerBound
            for index in range where old < lastRange.upperBound {
                if let match = (old..<min(old + 8, lastRange.upperBound)).first(where: { last.casters[$0] == casters[index] }) {
                    matches[index] = match
                    old = match + 1
                    found += 1
                } else if range.count == lastRange.count {
                    // It moved, most likely, and the next is the next.
                    old += 1
                }
            }
        }
        guard found > 0 else { return }
        var kept = 0
        for (index, match) in matches.enumerated() where match >= 0 && !shifts[index] {
            ages[index] = last.ages[match] + 1
            if !last.isKept.isEmpty, last.isKept[match] { kept += 1 }
        }
        guard !last.isKept.isEmpty, kept == last.isKept.count(where: { $0 }) else { return }
        isKept = matches.map { $0 >= 0 && last.isKept[$0] }
    }

    /// Whether what stands still is worth drawing into a map of its own, or
    /// into one again. With a copy for each map, a phone gains nothing by
    /// 100,000 triangles kept, and a millisecond by 400,000.
    func keepsMore() -> Bool {
        let settled = indices { ages[$0] >= Self.settled && (isKept.isEmpty || !isKept[$0]) }
        return settled >= 600_000 && settled * 8 >= indices { _ in true }
    }
}

/// Depth textures of a shadow map's size, one behind another, each to be drawn
/// into.
@MainActor private final class GLDepthLayers {
    let texture = GLObject(.texture)
    let layers: [GLObject]

    init(count: Int) throws {
        layers = (0..<count).map { _ in GLObject(.framebuffer) }
        let target = gl(GL_TEXTURE_2D_ARRAY)
        glActiveTexture(gl(GL_TEXTURE0 + Shaders.shadowUnit))
        glBindTexture(target, texture.name)
        glTexStorage3D(target, 1, gl(GL_DEPTH_COMPONENT24), GLsizei(RealityFrame.shadowTexels), GLsizei(RealityFrame.shadowTexels), GLsizei(count))
        for (name, value) in [
            (GL_TEXTURE_MIN_FILTER, GL_LINEAR), (GL_TEXTURE_MAG_FILTER, GL_LINEAR), (GL_TEXTURE_WRAP_S, GL_CLAMP_TO_EDGE), (GL_TEXTURE_WRAP_T, GL_CLAMP_TO_EDGE),
            (GL_TEXTURE_COMPARE_MODE, GL_COMPARE_REF_TO_TEXTURE), (GL_TEXTURE_COMPARE_FUNC, GL_LEQUAL),
        ] { glTexParameteri(target, gl(name), value) }
        for (index, layer) in layers.enumerated() {
            glBindFramebuffer(gl(GL_FRAMEBUFFER), layer.name)
            glFramebufferTextureLayer(gl(GL_FRAMEBUFFER), gl(GL_DEPTH_ATTACHMENT), texture.name, 0, GLint(index))
            // It has no colour.
            var none = gl(GL_NONE)
            glDrawBuffers(1, &none)
            glReadBuffer(none)
            let status = glCheckFramebufferStatus(gl(GL_FRAMEBUFFER))
            guard status == gl(GL_FRAMEBUFFER_COMPLETE) else { throw RealityGLError("a shadow map isn't complete: 0x\(String(status, radix: 16))") }
        }
    }

    func copy(_ area: GLShadows.Area, to other: GLDepthLayers) {
        let (x, y, right, top) = (GLint(area.x), GLint(area.y), GLint(area.x + area.size), GLint(area.y + area.size))
        glBindFramebuffer(gl(GL_READ_FRAMEBUFFER), layers[area.layer].name)
        glBindFramebuffer(gl(GL_DRAW_FRAMEBUFFER), other.layers[area.layer].name)
        glBlitFramebuffer(x, y, right, top, x, y, right, top, GLbitfield(GL_DEPTH_BUFFER_BIT), gl(GL_NEAREST))
    }
}

extension SurfaceDescription.Culling {
    /// Leaves out those sides of what is drawn next.
    func set() {
        switch self {
        case .none: glDisable(gl(GL_CULL_FACE))
        case .front, .back:
            glEnable(gl(GL_CULL_FACE))
            glCullFace(gl(self == .front ? GL_FRONT : GL_BACK))
        }
    }
}

extension LowLevelMesh.Part {
    /// Draws it, its mesh being bound: once, or at each of the places.
    func draw(of mesh: LowLevelMesh, _ bound: GLMesh?, _ instances: GLInstances?) {
        let type = gl(mesh.descriptor.indexType == .uint16 ? GL_UNSIGNED_SHORT : GL_UNSIGNED_INT), from = UnsafeRawPointer(bitPattern: indexOffset)
        if let instances {
            bound?.setInstances(instances)
            glDrawElementsInstanced(gl(topology.gl), GLsizei(indexCount), type, from, GLsizei(instances.count))
        } else {
            glDrawElements(gl(topology.gl), GLsizei(indexCount), type, from)
        }
    }
}
#endif
