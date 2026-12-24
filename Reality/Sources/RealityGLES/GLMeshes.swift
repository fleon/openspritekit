#if SPRITEKIT_SHIM
import CRealityGL
import RealityKitShim
import SpriteKitShim

/// A run of a mesh's bytes on the GPU, sent again when they change.
final class GLBytes {
    let object = GLObject(.buffer)
    private var version: UInt64 = 0
    private var sent = 0

    /// Binds it, with the bytes as they now are, or the first so many.
    @discardableResult static func bind(_ bytes: MeshBytes, to target: GLenum, first: Int? = nil) -> GLObject {
        let held = bytes.backing as? GLBytes
        let mine = held.flatMap { $0.object.isLost ? nil : $0 } ?? GLBytes()
        bytes.backing = mine
        glBindBuffer(target, mine.object.name)
        let count = first ?? bytes.count
        guard mine.version != bytes.version || mine.sent < count else { return mine.object }
        glBufferData(target, GLsizeiptr(count), bytes.bytes.baseAddress, gl(mine.version == 0 ? GL_STATIC_DRAW : GL_DYNAMIC_DRAW))
        mine.version = bytes.version
        mine.sent = count
        return mine.object
    }

    static func isCurrent(_ bytes: MeshBytes) -> Bool {
        guard let mine = bytes.backing as? GLBytes else { return false }
        return !mine.object.isLost && mine.version == bytes.version
    }
}

/// Where a run of copies stands: a matrix each, from a place in a buffer on.
struct GLInstances {
    var buffer: GLObject
    var offset = 0
    var count: Int
}

extension GLInstances {
    /// The game's own, as they now are.
    @MainActor init(_ data: LowLevelInstanceData) {
        self.init(buffer: GLBytes.bind(data.bytes, to: gl(GL_ARRAY_BUFFER), first: data.drawnCount * MemoryLayout<float4x4>.stride), count: data.drawnCount)
    }
}

/// A mesh's vertex arrays: its buffers, and how each value is read from them.
/// One is for drawing it once and one, made when first wanted, for many at
/// once.
final class GLMesh {
    private let array = GLObject(.vertexArray)
    /// What the copies are read from now.
    private var instances: GLInstances?

    private final class Pair {
        var once: GLMesh?
        var many: GLMesh?
        /// For passes that only look for depth, once it has been in a few as
        /// it is.
        var outline: GLOutline?
        /// What is worked out of it so far.
        var joined: JoinedPlaces?
        var version: UInt64 = 0
        /// In how many frames, and which was the last.
        var drawnAsIs = 0
        var lastFrame = 0
        /// Longer each time it changed after all.
        var patience = 8
        var hasOutline = true
    }

    private static func pair(of mesh: LowLevelMesh) -> Pair {
        if let pair = mesh.backing as? Pair { return pair }
        let pair = Pair()
        mesh.backing = pair
        return pair
    }

    func bind() { glBindVertexArray(array.name) }

    /// What making outlines may still take of a frame.
    struct Joining {
        var frame: Int
        /// How many more indices are gone through, some 2 to 4 ms of them on a
        /// phone. A mesh with more takes several frames.
        var indices = 40_000
    }

    /// Binds what a pass that only looks for depth needs of the mesh. One that
    /// keeps being drawn in them as it is has its outline made.
    static func bindOutline(of mesh: LowLevelMesh, isInstanced: Bool, _ joining: inout Joining) -> GLMesh {
        let pair = pair(of: mesh), version = mesh.version
        if pair.version != version || pair.outline?.isLost ?? false {
            if pair.version != version, pair.outline != nil || pair.joined != nil || !pair.hasOutline, pair.patience < 1 << 16 { pair.patience *= 2 }
            pair.version = version
            pair.outline = nil
            pair.joined = nil
            pair.drawnAsIs = 0
            pair.hasOutline = true
        }
        if pair.outline == nil, pair.hasOutline {
            if pair.lastFrame != joining.frame { pair.drawnAsIs += 1 }
            pair.lastFrame = joining.frame
            if pair.drawnAsIs > pair.patience, joining.indices > 0 {
                pair.joined = pair.joined ?? JoinedPlaces(mesh)
                switch pair.joined?.go(on: &joining.indices) ?? .useless {
                case .unfinished: break
                case .finished: pair.outline = pair.joined.map(GLOutline.init)
                case .useless: pair.hasOutline = false
                }
                if pair.outline != nil || !pair.hasOutline { pair.joined = nil }
            }
        }
        return pair.outline?.bind(isInstanced: isInstanced) ?? bind(mesh, isInstanced: isInstanced)
    }

    /// Binds the mesh, ready to draw.
    @discardableResult static func bind(_ mesh: LowLevelMesh, isInstanced: Bool) -> GLMesh {
        let pair = pair(of: mesh)
        if let mine = isInstanced ? pair.many : pair.once, !mine.array.isLost {
            glBindVertexArray(mine.array.name)
            // The array's own index buffer is bound with it, the others not.
            for bytes in mesh.vertexBuffers where !GLBytes.isCurrent(bytes) { GLBytes.bind(bytes, to: gl(GL_ARRAY_BUFFER)) }
            if !GLBytes.isCurrent(mesh.indices) { GLBytes.bind(mesh.indices, to: gl(GL_ELEMENT_ARRAY_BUFFER)) }
            return mine
        }
        let mine = GLMesh()
        if isInstanced { pair.many = mine } else { pair.once = mine }
        glBindVertexArray(mine.array.name)
        let attributes = mesh.descriptor.vertexAttributes
        for attribute in attributes {
            guard let location = attribute.semantic.location else { continue }
            mine.read(attribute, of: mesh, at: location)
        }
        mine.hang(mesh)
        // A mesh without these has its positions read for them, as on Apple.
        if let position = attributes.first(where: { $0.semantic == .position }) {
            for semantic in [LowLevelMesh.VertexSemantic.normal, .bitangent, .tangent, .uv0, .uv1] where !attributes.contains(where: { $0.semantic == semantic }) {
                if let location = semantic.location { mine.read(position, of: mesh, at: location) }
            }
        }
        GLBytes.bind(mesh.indices, to: gl(GL_ELEMENT_ARRAY_BUFFER))
        return mine
    }

    /// Reads the copies' places from there on, itself being bound for them.
    func setInstances(_ instances: GLInstances) {
        if let held = self.instances, held.buffer === instances.buffer, held.offset == instances.offset { return }
        glBindBuffer(gl(GL_ARRAY_BUFFER), instances.buffer.name)
        for column in 0..<4 {
            let location = Shaders.Location.instance.rawValue + GLuint(column)
            if self.instances == nil {
                glEnableVertexAttribArray(location)
                glVertexAttribDivisor(location, 1)
            }
            // Of the columns' fourth numbers only the first two say anything:
            // where a copy's joints begin, and which lights reach it
            // (`RealityFrame.world`).
            glVertexAttribPointer(location, column < 2 ? 4 : 3, gl(GL_FLOAT), 0, 64, UnsafeRawPointer(bitPattern: instances.offset + column * 16))
        }
        self.instances = instances
    }

    /// Has its vertices' joints and weights read, if they have any.
    private func hang(_ mesh: LowLevelMesh) {
        guard let skin = mesh.skin, let vertices = skin.vertices else { return }
        GLBytes.bind(vertices, to: gl(GL_ARRAY_BUFFER))
        for group in 0..<skin.perVertex / 4 {
            let joints = Shaders.Location.joints.rawValue + GLuint(group * 2)
            glEnableVertexAttribArray(joints)
            glVertexAttribPointer(joints, 4, gl(skin.hasShortJoints ? GL_UNSIGNED_SHORT : GL_UNSIGNED_BYTE), 0, GLsizei(skin.stride), UnsafeRawPointer(bitPattern: group * (skin.hasShortJoints ? 8 : 4)))
            glEnableVertexAttribArray(joints + 1)
            glVertexAttribPointer(
                joints + 1, 4, gl(skin.hasFloatWeights ? GL_FLOAT : GL_UNSIGNED_SHORT), GLboolean(skin.hasFloatWeights ? 0 : 1),
                GLsizei(skin.stride), UnsafeRawPointer(bitPattern: skin.weightsOffset + group * (skin.hasFloatWeights ? 16 : 8))
            )
        }
    }

    private func read(_ attribute: LowLevelMesh.Attribute, of mesh: LowLevelMesh, at location: GLuint) {
        guard let format = attribute.format.gl else { return }
        let layout = mesh.descriptor.vertexLayouts[attribute.layoutIndex]
        GLBytes.bind(mesh.vertexBuffers[layout.bufferIndex], to: gl(GL_ARRAY_BUFFER))
        glEnableVertexAttribArray(location)
        glVertexAttribPointer(
            location, format.size, gl(format.type), GLboolean(format.isNormalized ? 1 : 0),
            GLsizei(layout.bufferStride), UnsafeRawPointer(bitPattern: layout.bufferOffset + attribute.offset)
        )
    }
}

extension LowLevelMesh {
    /// Another once any of its bytes change.
    var version: UInt64 { vertexBuffers.reduce(indices.version) { $0 &+ $1.version } }
}

extension LowLevelMesh.VertexSemantic {
    /// Where a shader reads it. Nil for what none does. The game's own don't
    /// read a mesh's tangents, on Apple either, but plain materials do.
    var location: GLuint? {
        let location: Shaders.Location? = switch self {
        case .position: .position
        case .normal: .normal
        case .bitangent: .bitangent
        case .tangent: .tangent
        case .color: .color
        case .uv0: .uv0
        case .uv1: .uv1
        case .uv2: .uv2
        case .uv3, .uv4, .uv5, .uv6, .uv7, .unspecified: nil
        }
        return location?.rawValue
    }
}

extension MTLVertexFormat {
    /// How GL reads it. A shader's values are all floats, so whole numbers
    /// arrive as floats of the same size, as they do on Apple.
    var gl: (size: GLint, type: Int32, isNormalized: Bool)? {
        switch self {
        case .invalid: nil
        case .uchar2: (2, GL_UNSIGNED_BYTE, false)
        case .uchar3: (3, GL_UNSIGNED_BYTE, false)
        case .uchar4: (4, GL_UNSIGNED_BYTE, false)
        case .char2: (2, GL_BYTE, false)
        case .char3: (3, GL_BYTE, false)
        case .char4: (4, GL_BYTE, false)
        case .uchar2Normalized: (2, GL_UNSIGNED_BYTE, true)
        case .uchar3Normalized: (3, GL_UNSIGNED_BYTE, true)
        case .uchar4Normalized: (4, GL_UNSIGNED_BYTE, true)
        case .char2Normalized: (2, GL_BYTE, true)
        case .char3Normalized: (3, GL_BYTE, true)
        case .char4Normalized: (4, GL_BYTE, true)
        case .ushort2: (2, GL_UNSIGNED_SHORT, false)
        case .ushort3: (3, GL_UNSIGNED_SHORT, false)
        case .ushort4: (4, GL_UNSIGNED_SHORT, false)
        case .short2: (2, GL_SHORT, false)
        case .short3: (3, GL_SHORT, false)
        case .short4: (4, GL_SHORT, false)
        case .ushort2Normalized: (2, GL_UNSIGNED_SHORT, true)
        case .ushort3Normalized: (3, GL_UNSIGNED_SHORT, true)
        case .ushort4Normalized: (4, GL_UNSIGNED_SHORT, true)
        case .short2Normalized: (2, GL_SHORT, true)
        case .short3Normalized: (3, GL_SHORT, true)
        case .short4Normalized: (4, GL_SHORT, true)
        case .half2: (2, GL_HALF_FLOAT, false)
        case .half3: (3, GL_HALF_FLOAT, false)
        case .half4: (4, GL_HALF_FLOAT, false)
        case .float: (1, GL_FLOAT, false)
        case .float2: (2, GL_FLOAT, false)
        case .float3: (3, GL_FLOAT, false)
        case .float4: (4, GL_FLOAT, false)
        case .int: (1, GL_INT, false)
        case .int2: (2, GL_INT, false)
        case .int3: (3, GL_INT, false)
        case .int4: (4, GL_INT, false)
        case .uint: (1, GL_UNSIGNED_INT, false)
        case .uint2: (2, GL_UNSIGNED_INT, false)
        case .uint3: (3, GL_UNSIGNED_INT, false)
        case .uint4: (4, GL_UNSIGNED_INT, false)
        case .int1010102Normalized: (4, GL_INT_2_10_10_10_REV, true)
        case .uint1010102Normalized: (4, GL_UNSIGNED_INT_2_10_10_10_REV, true)
        }
    }
}

extension MTLPrimitiveType {
    var gl: Int32 {
        switch self {
        case .point: GL_POINTS
        case .line: GL_LINES
        case .lineStrip: GL_LINE_STRIP
        case .triangle: GL_TRIANGLES
        case .triangleStrip: GL_TRIANGLE_STRIP
        }
    }
}
#endif
