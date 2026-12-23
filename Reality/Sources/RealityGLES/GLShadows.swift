#if SPRITEKIT_SHIM
import CRealityGL
import RealityKitShim
import SpriteKitShim

/// The lights' shadow maps, a layer each: how far from the light the first
/// thing in its way is.
final class GLShadows {
    private let maps = GLObject(.texture)
    private let layers: [GLObject]
    private var drawn: [Drawn?]
    /// Where the alike ones stand.
    private let places = GLObject(.buffer)
    /// The frame it was last used in.
    var lastUsed = 0

    var count: Int { layers.count }
    var isLost: Bool { maps.isLost }

    /// What a layer holds, to leave it be while nothing in it moves.
    private struct Drawn {
        struct Caster: Equatable {
            var world: float4x4
            var mesh: ObjectIdentifier
            var version: UInt64
            var offset: Int
            var count: Int
            var topology: MTLPrimitiveType
            var instances: ObjectIdentifier?
            var instanceCount: Int
            var culling: SurfaceDescription.Culling
            var holes: SurfaceDescription?
            var texels: [Texels]
        }

        /// What a texture held.
        struct Texels: Equatable {
            var storage: ObjectIdentifier
            var version: UInt64
        }

        var projection: float4x4
        var casters: [Caster]
        /// Held, so that nothing else takes their identities.
        var held: [AnyObject]
    }

    init(count: Int) throws {
        layers = (0..<count).map { _ in GLObject(.framebuffer) }
        drawn = [Drawn?](repeating: nil, count: count)
        let target = gl(GL_TEXTURE_2D_ARRAY)
        glActiveTexture(gl(GL_TEXTURE0 + Shaders.shadowUnit))
        glBindTexture(target, maps.name)
        glTexStorage3D(target, 1, gl(GL_DEPTH_COMPONENT24), GLsizei(RealityFrame.shadowTexels), GLsizei(RealityFrame.shadowTexels), GLsizei(count))
        for (name, value) in [
            (GL_TEXTURE_MIN_FILTER, GL_LINEAR), (GL_TEXTURE_MAG_FILTER, GL_LINEAR), (GL_TEXTURE_WRAP_S, GL_CLAMP_TO_EDGE), (GL_TEXTURE_WRAP_T, GL_CLAMP_TO_EDGE),
            (GL_TEXTURE_COMPARE_MODE, GL_COMPARE_REF_TO_TEXTURE), (GL_TEXTURE_COMPARE_FUNC, GL_LEQUAL),
        ] { glTexParameteri(target, gl(name), value) }
        for (index, layer) in layers.enumerated() {
            glBindFramebuffer(gl(GL_FRAMEBUFFER), layer.name)
            glFramebufferTextureLayer(gl(GL_FRAMEBUFFER), gl(GL_DEPTH_ATTACHMENT), maps.name, 0, GLint(index))
            // It has no colour.
            var none = gl(GL_NONE)
            glDrawBuffers(1, &none)
            glReadBuffer(none)
            let status = glCheckFramebufferStatus(gl(GL_FRAMEBUFFER))
            guard status == gl(GL_FRAMEBUFFER_COMPLETE) else { throw RealityGLError("a shadow map isn't complete: 0x\(String(status, radix: 16))") }
        }
    }

    /// Draws the maps that changed. Depth testing and writing are on, with
    /// nearer or as near passing.
    /// `prepare` readies one with holes, of which `block` is the uniforms.
    func draw(_ frame: RealityFrame, with program: (GLPrograms.Kind) throws -> GLProgram, _ prepare: (_ program: GLProgram, _ surface: SurfaceDescription, _ block: Int) -> Void) throws {
        // A map no one reads needn't keep its meshes.
        for index in frame.shadows.count..<max(count, frame.shadows.count) { drawn[index] = nil }
        var block = frame.batches.count
        for (index, shadow) in frame.shadows.enumerated() {
            let first = block
            block += shadow.batches.count { shadow.casters[$0.lowerBound].holes != nil }
            let casters = shadow.casters.map { caster in
                Drawn.Caster(
                    world: frame.placements[caster.placement].world, mesh: ObjectIdentifier(caster.mesh),
                    version: caster.mesh.vertexBuffers.reduce(caster.mesh.indices.version) { $0 &+ $1.version } &+ (caster.instances?.bytes.version ?? 0),
                    offset: caster.part.indexOffset, count: caster.part.indexCount, topology: caster.part.topology,
                    instances: caster.instances.map(ObjectIdentifier.init), instanceCount: caster.instances?.drawnCount ?? 1, culling: caster.culling,
                    holes: caster.holes, texels: caster.holes?.textures?.texels.map { .init(storage: ObjectIdentifier($0.storage), version: $0.version) } ?? []
                )
            }
            // The game's own shader may move its holes with the time or the eye.
            let isStill = !shadow.casters.contains { $0.holes?.function?.readsMoment ?? false }
            if isStill, let drawn = drawn[index], drawn.projection == shadow.projection, drawn.casters == casters { continue }
            drawn[index] = nil
            try draw(shadow, in: frame, into: layers[index], with: program, from: first, prepare)
            drawn[index] = Drawn(
                projection: shadow.projection, casters: casters,
                held: shadow.casters.map(\.mesh) + shadow.casters.compactMap(\.instances) + shadow.casters.flatMap { $0.holes?.textures?.texels.map(\.storage) ?? [] }
            )
        }
    }

    private func draw(_ shadow: RealityFrame.Shadow, in frame: RealityFrame, into layer: GLObject, with program: (GLPrograms.Kind) throws -> GLProgram, from first: Int, _ prepare: (GLProgram, SurfaceDescription, Int) -> Void) throws {
        let texels = RealityFrame.shadowTexels, cover = RealityFrame.shadowCover
        glBindFramebuffer(gl(GL_FRAMEBUFFER), layer.name)
        glClear(GLbitfield(GL_DEPTH_BUFFER_BIT))
        glViewport(0, 0, GLsizei(texels), GLsizei(texels))
        // The rim, which begins and ends in the middle of a texel, stays empty.
        // Of the texels on its line the left and the top ones are drawn.
        let rim = (texels - cover) / 2
        glEnable(gl(GL_SCISSOR_TEST))
        glScissor(GLint(rim), GLint(rim + 1), GLsizei(cover), GLsizei(cover))
        defer { glDisable(gl(GL_SCISSOR_TEST)) }
        let scale = Float(cover) / Float(texels), projection = float4x4(diagonal: SIMD4(scale, scale, 1, 1)) * shadow.projection
        var current: GLProgram?, block = first
        var mesh: LowLevelMesh?, wasInstanced = false, culling: SurfaceDescription.Culling?, placement = -1
        let worlds = shadow.batches.flatMap { $0.count > 1 ? shadow.casters[$0].map { frame.placements[$0.placement].world } : [] }
        if !worlds.isEmpty {
            glBindBuffer(gl(GL_ARRAY_BUFFER), places.name)
            worlds.withUnsafeBytes { glBufferData(gl(GL_ARRAY_BUFFER), GLsizeiptr($0.count), $0.baseAddress, gl(GL_STREAM_DRAW)) }
        }
        var next = 0
        for batch in shadow.batches {
            let caster = shadow.casters[batch.lowerBound], isInstanced = caster.instances != nil || batch.count > 1
            let wanted = try program(caster.holes.map { .surface(SurfaceLook(caster: $0, isInstanced: isInstanced)) } ?? .shadow(isInstanced: isInstanced))
            if wanted !== current {
                current = wanted
                placement = -1
                glUseProgram(wanted.object.name)
            }
            if let surface = caster.holes {
                prepare(wanted, surface, block)
                block += 1
            }
            if caster.mesh !== mesh || isInstanced != wasInstanced {
                mesh = caster.mesh
                wasInstanced = isInstanced
                GLMesh.bind(caster.mesh, isInstanced: isInstanced)
            }
            if caster.culling != culling {
                culling = caster.culling
                caster.culling.set()
            }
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
                instances = GLInstances(buffer: places, offset: next * MemoryLayout<float4x4>.stride, count: batch.count)
                next += batch.count
            }
            caster.part.draw(of: caster.mesh, instances)
        }
    }

    func bind() {
        glActiveTexture(gl(GL_TEXTURE0 + Shaders.shadowUnit))
        glBindTexture(gl(GL_TEXTURE_2D_ARRAY), maps.name)
        glBindSampler(GLuint(Shaders.shadowUnit), 0)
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
    func draw(of mesh: LowLevelMesh, _ instances: GLInstances?) {
        let type = gl(mesh.descriptor.indexType == .uint16 ? GL_UNSIGNED_SHORT : GL_UNSIGNED_INT), from = UnsafeRawPointer(bitPattern: indexOffset)
        if let instances {
            GLMesh.setInstances(instances, of: mesh)
            glDrawElementsInstanced(gl(topology.gl), GLsizei(indexCount), type, from, GLsizei(instances.count))
        } else {
            glDrawElements(gl(topology.gl), GLsizei(indexCount), type, from)
        }
    }
}
#endif
