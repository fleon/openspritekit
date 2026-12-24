#if SPRITEKIT_SHIM
import CRealityGL
import RealityKitShim
import SpriteKitShim

/// A mesh as a pass that only looks for depth needs it: where its triangles are and nothing else.
/// A place that several vertices share, for their normals' or colours' sake,
/// is there once, so a GPU works it out once, from 12 bytes. The indices stay
/// in their order, and the mesh's parts with them.
final class GLOutline {
    private let positions = GLObject(.buffer), indices = GLObject(.buffer)
    private var once: GLMesh?
    private var many: GLMesh?

    var isLost: Bool { positions.isLost }

    init(_ joined: JoinedPlaces) {
        // No vertex array is to take the indices for its own.
        glBindVertexArray(0)
        glBindBuffer(gl(GL_ARRAY_BUFFER), positions.name)
        joined.places.withUnsafeBytes { glBufferData(gl(GL_ARRAY_BUFFER), GLsizeiptr($0.count), $0.baseAddress, gl(GL_STATIC_DRAW)) }
        glBindBuffer(gl(GL_ELEMENT_ARRAY_BUFFER), indices.name)
        joined.indices.withUnsafeBytes { glBufferData(gl(GL_ELEMENT_ARRAY_BUFFER), GLsizeiptr($0.count), $0.baseAddress, gl(GL_STATIC_DRAW)) }
        glBindBuffer(gl(GL_ELEMENT_ARRAY_BUFFER), 0)
    }

    func bind(isInstanced: Bool) -> GLMesh {
        if let mine = isInstanced ? many : once {
            mine.bind()
            return mine
        }
        let mine = GLMesh()
        if isInstanced { many = mine } else { once = mine }
        mine.bind()
        glBindBuffer(gl(GL_ARRAY_BUFFER), positions.name)
        glEnableVertexAttribArray(Shaders.Location.position.rawValue)
        glVertexAttribPointer(Shaders.Location.position.rawValue, 3, gl(GL_FLOAT), 0, 12, nil)
        glBindBuffer(gl(GL_ELEMENT_ARRAY_BUFFER), indices.name)
        return mine
    }
}

/// A mesh's places, each once, worked out some indices at a time: a large one
/// takes a phone longer than a frame has.
@MainActor struct JoinedPlaces {
    /// Three numbers each, in the order they are first drawn.
    private(set) var places: [UInt32] = []
    /// The index buffer's bytes, with them for vertices.
    private(set) var indices: [UInt8] = []

    // Not the mesh, which holds this.
    private let vertices: MeshBytes, first: Int, stride: Int
    private let from: MeshBytes, count: Int, isShort: Bool
    private var renamed: [UInt32]
    /// Which place is where, by its numbers' hash: open addressing, at most
    /// half full.
    private var table: [UInt32]
    private var used = 0, done = 0
    private static let none = UInt32.max

    /// Nil if the mesh can't be read.
    init?(_ mesh: LowLevelMesh) {
        let descriptor = mesh.descriptor
        guard let position = descriptor.vertexAttributes.first(where: { $0.semantic == .position }), position.format == .float3 else { return nil }
        let layout = descriptor.vertexLayouts[position.layoutIndex], corners = descriptor.vertexCapacity
        vertices = mesh.vertexBuffers[layout.bufferIndex]
        first = layout.bufferOffset + position.offset
        stride = layout.bufferStride
        (from, self.count, isShort) = (mesh.indices, descriptor.indexCapacity, descriptor.indexType == .uint16)
        guard corners > 0, stride > 0, first + (corners - 1) * stride + 12 <= vertices.bytes.count else { return nil }
        renamed = [UInt32](repeating: Self.none, count: corners)
        var size = 16
        while size < corners * 2 { size *= 2 }
        table = [UInt32](repeating: Self.none, count: size)
        indices.reserveCapacity(from.count)
    }

    enum Progress { case unfinished, finished, useless }

    /// Goes through as many more indices as `budget` has. It is of no use if
    /// an index is past the vertices, or the mesh is as good as it is.
    mutating func go(on budget: inout Int) -> Progress {
        let end = min(count, done + max(0, budget))
        budget -= end - done
        guard isShort ? rename(to: end, UInt16.self) : rename(to: end, UInt32.self) else { return .useless }
        done = end
        guard done == count else { return .unfinished }
        // Positions by themselves already, with little to join.
        return stride <= 16 && places.count / 3 * 10 > used * 9 ? .useless : .finished
    }

    private mutating func rename<Index: FixedWidthInteger>(to end: Int, _: Index.Type) -> Bool {
        guard end > done else { return true }
        let from = from.bytes.bindMemory(to: Index.self)
        var bytes = [Index]()
        bytes.reserveCapacity(end - done)
        for i in done..<end {
            let vertex = Int(truncatingIfNeeded: from[i])
            guard vertex >= 0, vertex < renamed.count else { return false }
            bytes.append(Index(truncatingIfNeeded: name(vertex)))
        }
        bytes.withUnsafeBytes { indices.append(contentsOf: $0) }
        return true
    }

    private mutating func name(_ vertex: Int) -> UInt32 {
        if renamed[vertex] != Self.none { return renamed[vertex] }
        used += 1
        let bytes = vertices.bytes, at = first + vertex * stride
        let x = bytes.loadUnaligned(fromByteOffset: at, as: UInt32.self), y = bytes.loadUnaligned(fromByteOffset: at + 4, as: UInt32.self), z = bytes.loadUnaligned(fromByteOffset: at + 8, as: UInt32.self)
        var hash = x &* 0x9E37_79B1 ^ y &* 0x85EB_CA77 ^ z &* 0xC2B2_AE3D
        hash ^= hash >> 15
        // An Int has 32 bits on the web.
        var slot = Int(truncatingIfNeeded: hash) & (table.count - 1)
        while table[slot] != Self.none {
            let held = Int(table[slot]) * 3
            if places[held] == x, places[held + 1] == y, places[held + 2] == z { break }
            slot = (slot + 1) & (table.count - 1)
        }
        if table[slot] == Self.none {
            table[slot] = UInt32(places.count / 3)
            places.append(x)
            places.append(y)
            places.append(z)
        }
        renamed[vertex] = table[slot]
        return table[slot]
    }
}
#endif
