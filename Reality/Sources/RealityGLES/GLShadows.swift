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
            var culling: SurfaceDescription.Culling
        }

        var projection: float4x4
        var casters: [Caster]
        /// Held, so that no other mesh takes its identity.
        var meshes: [LowLevelMesh]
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
    func draw(_ frame: RealityFrame, with program: () throws -> GLProgram) throws {
        // A map no one reads needn't keep its meshes.
        for index in frame.shadows.count..<max(count, frame.shadows.count) { drawn[index] = nil }
        for (index, shadow) in frame.shadows.enumerated() {
            let casters = shadow.casters.map { caster in
                Drawn.Caster(
                    world: frame.placements[caster.placement].world, mesh: ObjectIdentifier(caster.mesh),
                    version: caster.mesh.vertexBuffers.reduce(caster.mesh.indices.version) { $0 &+ $1.version },
                    offset: caster.part.indexOffset, count: caster.part.indexCount, topology: caster.part.topology, culling: caster.culling
                )
            }
            if let drawn = drawn[index], drawn.projection == shadow.projection, drawn.casters == casters { continue }
            drawn[index] = nil
            try draw(shadow, in: frame, into: layers[index], with: program())
            drawn[index] = Drawn(projection: shadow.projection, casters: casters, meshes: shadow.casters.map(\.mesh))
        }
    }

    private func draw(_ shadow: RealityFrame.Shadow, in frame: RealityFrame, into layer: GLObject, with program: GLProgram) throws {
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
        glUseProgram(program.object.name)
        let place = program.place(of: "u_place")
        var mesh: LowLevelMesh?, culling: SurfaceDescription.Culling?, placement = -1
        for caster in shadow.casters {
            if caster.mesh !== mesh {
                mesh = caster.mesh
                GLMesh.bind(caster.mesh)
            }
            if caster.culling != culling {
                culling = caster.culling
                caster.culling.set()
            }
            if caster.placement != placement {
                placement = caster.placement
                var matrix = projection * frame.placements[placement].world
                withUnsafeBytes(of: &matrix) { glUniformMatrix4fv(place, 1, 0, $0.bindMemory(to: GLfloat.self).baseAddress) }
            }
            caster.part.draw(of: caster.mesh)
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
    /// Draws it, its mesh being bound.
    func draw(of mesh: LowLevelMesh) {
        glDrawElements(
            gl(topology.gl), GLsizei(indexCount), gl(mesh.descriptor.indexType == .uint16 ? GL_UNSIGNED_SHORT : GL_UNSIGNED_INT),
            UnsafeRawPointer(bitPattern: indexOffset)
        )
    }
}
#endif
