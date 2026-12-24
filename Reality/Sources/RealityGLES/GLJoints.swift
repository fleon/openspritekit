#if SPRITEKIT_SHIM
import CRealityGL
import RealityKitShim
import SpriteKitShim

/// What every joint of a frame does to its vertices, in a texture that vertex
/// shaders read: a uniform block has no room for a crowd. There are a few,
/// taken in turn, so that none is written while the GPU still reads it.
final class GLJoints {
    private var textures: [(object: GLObject, rows: Int)] = []
    private var turn = 0
    private static let count = 3

    /// Sends a frame's joints and leaves them bound to be read.
    func send(_ joints: [SIMD4<Float>]) {
        let across = Shaders.jointsAcross * 3, whole = joints.count / across, left = joints.count % across, rows = whole + (left > 0 ? 1 : 0)
        turn = (turn + 1) % Self.count
        if textures.count <= turn { textures.append((GLObject(.texture), 0)); turn = textures.count - 1 }
        glActiveTexture(gl(GL_TEXTURE0 + Shaders.jointUnit))
        glBindSampler(GLuint(Shaders.jointUnit), 0)
        if textures[turn].rows < rows {
            // Room for a few more characters than there are now.
            textures[turn] = (GLObject(.texture), rows + rows / 4 + 1)
            glBindTexture(gl(GL_TEXTURE_2D), textures[turn].object.name)
            glTexStorage2D(gl(GL_TEXTURE_2D), 1, gl(GL_RGBA32F), GLsizei(across), GLsizei(textures[turn].rows))
            for (name, value) in [(GL_TEXTURE_MIN_FILTER, GL_NEAREST), (GL_TEXTURE_MAG_FILTER, GL_NEAREST), (GL_TEXTURE_WRAP_S, GL_CLAMP_TO_EDGE), (GL_TEXTURE_WRAP_T, GL_CLAMP_TO_EDGE)] {
                glTexParameteri(gl(GL_TEXTURE_2D), gl(name), value)
            }
        } else {
            glBindTexture(gl(GL_TEXTURE_2D), textures[turn].object.name)
        }
        glPixelStorei(gl(GL_UNPACK_ALIGNMENT), 4)
        joints.withUnsafeBytes { bytes in
            func send(row: Int, across: Int, rows: Int) {
                guard across > 0, rows > 0 else { return }
                glTexSubImage2D(gl(GL_TEXTURE_2D), 0, 0, GLint(row), GLsizei(across), GLsizei(rows), gl(GL_RGBA), gl(GL_FLOAT), bytes.baseAddress?.advanced(by: row * Shaders.jointsAcross * 48))
            }
            send(row: 0, across: across, rows: whole)
            send(row: whole, across: left, rows: 1)
        }
    }

    func unbind() {
        glActiveTexture(gl(GL_TEXTURE0 + Shaders.jointUnit))
        glBindTexture(gl(GL_TEXTURE_2D), 0)
    }
}

extension GLProgram {
    /// Says where the joints of what is drawn next begin: its own, or -1 for a
    /// run in which each brings its own (`RealityFrame.world`).
    func pose(_ first: Int) { glUniform1i(place(of: "u_pose"), GLint(first)) }
}

extension RealityFrame {
    /// Where something of a run stands and, in numbers that say nothing else,
    /// where its joints begin and which lights reach it.
    func world(_ placement: Int, pose: Int, near: Int = 0) -> float4x4 {
        var world = placements[placement].world
        if pose >= 0 { world.columns.0.w = Float(pose) }
        world.columns.1.w = Float(near)
        return world
    }
}

extension LowLevelMesh {
    /// How something of it is to be drawn, as a pose has it or not.
    func way(isInstanced: Bool, pose: Int, _ lacks: LackingValues, readsNear: Bool = false) -> Shaders.Way { .init(isInstanced: isInstanced, joints: pose < 0 ? 0 : skin?.perVertex ?? 0, lacks: lacks, readsNear: readsNear) }
}
#endif
