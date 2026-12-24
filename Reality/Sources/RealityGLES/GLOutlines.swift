#if SPRITEKIT_SHIM
import CRealityGL
import RealityKitShim
import SpriteKitShim

/// A mesh as a shadow map needs it: where its triangles are and nothing else.
/// A place that several vertices share, for their normals' or colours' sake,
/// is there once, so a GPU works it out once, from 12 bytes. The indices stay
/// in their order, and the mesh's parts with them.
final class GLOutline {
    let version: UInt64
    private let positions = GLObject(.buffer), indices = GLObject(.buffer)
    private var once: GLMesh?
    private var many: GLMesh?

    var isLost: Bool { positions.isLost }

    /// Nil if the mesh is as good, or can't be read.
    init?(_ mesh: LowLevelMesh, version: UInt64) {
        guard let (places, joined) = Self.join(mesh) else { return nil }
        self.version = version
        // No vertex array is to take the indices for its own.
        glBindVertexArray(0)
        glBindBuffer(gl(GL_ARRAY_BUFFER), positions.name)
        places.withUnsafeBytes { glBufferData(gl(GL_ARRAY_BUFFER), GLsizeiptr($0.count), $0.baseAddress, gl(GL_STATIC_DRAW)) }
        glBindBuffer(gl(GL_ELEMENT_ARRAY_BUFFER), indices.name)
        joined.withUnsafeBytes { glBufferData(gl(GL_ELEMENT_ARRAY_BUFFER), GLsizeiptr($0.count), $0.baseAddress, gl(GL_STATIC_DRAW)) }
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

    /// Each place once, three numbers each and in the order they are first
    /// drawn, and the index buffer's bytes with them.
    static func join(_ mesh: LowLevelMesh) -> (places: [UInt32], indices: [UInt8])? {
        let descriptor = mesh.descriptor
        guard let position = descriptor.vertexAttributes.first(where: { $0.semantic == .position }), position.format == .float3 else { return nil }
        let layout = descriptor.vertexLayouts[position.layoutIndex], bytes = mesh.vertexBuffers[layout.bufferIndex].bytes
        let first = layout.bufferOffset + position.offset, stride = layout.bufferStride, count = descriptor.vertexCapacity
        guard count > 0, stride > 0, first + (count - 1) * stride + 12 <= bytes.count else { return nil }

        var places: [UInt32] = [], used = 0
        let none = UInt32.max
        var renamed = [UInt32](repeating: none, count: count)
        // Open addressing, at most half full.
        var size = 16
        while size < count * 2 { size *= 2 }
        var table = [UInt32](repeating: none, count: size)
        func name(_ vertex: Int) -> UInt32 {
            if renamed[vertex] != none { return renamed[vertex] }
            used += 1
            let at = first + vertex * stride
            let x = bytes.loadUnaligned(fromByteOffset: at, as: UInt32.self), y = bytes.loadUnaligned(fromByteOffset: at + 4, as: UInt32.self), z = bytes.loadUnaligned(fromByteOffset: at + 8, as: UInt32.self)
            var hash = x &* 0x9E37_79B1 ^ y &* 0x85EB_CA77 ^ z &* 0xC2B2_AE3D
            hash ^= hash >> 15
            var slot = Int(hash) & (size - 1)
            while table[slot] != none {
                let held = Int(table[slot]) * 3
                if places[held] == x, places[held + 1] == y, places[held + 2] == z { break }
                slot = (slot + 1) & (size - 1)
            }
            if table[slot] == none {
                table[slot] = UInt32(places.count / 3)
                places.append(x)
                places.append(y)
                places.append(z)
            }
            renamed[vertex] = table[slot]
            return table[slot]
        }
        func rename<Index: FixedWidthInteger>(_: Index.Type) -> [UInt8]? {
            let from = mesh.indices.bytes.bindMemory(to: Index.self)
            var isWhole = true
            let bytes = [UInt8](unsafeUninitializedCapacity: descriptor.indexCapacity * MemoryLayout<Index>.size) { buffer, filled in
                buffer.withMemoryRebound(to: Index.self) { to in
                    for i in 0..<descriptor.indexCapacity {
                        let vertex = Int(truncatingIfNeeded: from[i])
                        guard vertex >= 0, vertex < count else {
                            isWhole = false
                            return
                        }
                        to[i] = Index(truncatingIfNeeded: name(vertex))
                    }
                }
                filled = isWhole ? buffer.count : 0
            }
            return isWhole ? bytes : nil
        }
        guard let indices = descriptor.indexType == .uint16 ? rename(UInt16.self) : rename(UInt32.self) else { return nil }
        // Positions by themselves already, with little to join.
        if stride <= 16, places.count / 3 * 10 > used * 9 { return nil }
        return (places, indices)
    }
}
#endif
