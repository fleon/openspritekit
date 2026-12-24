#if SPRITEKIT_SHIM
import SpriteKitShim

/// One part of a mesh as arrays, before it is laid out for the GPU: what a
/// `MeshDescriptor` becomes and what the generators below write.
struct MeshData {
    var positions: [SIMD3<Float>] = []
    var normals: [SIMD3<Float>] = []
    /// Empty if the mesh has none.
    var tangents: [SIMD3<Float>] = []
    var bitangents: [SIMD3<Float>] = []
    var coordinates: [SIMD2<Float>] = []
    var indices: [UInt32] = []
    var material = 0
    /// What moves its vertices, if joints do, and whose those are.
    var influences: VertexInfluences?
    var skeleton = 0

    init() {}

    var lacks: LackingValues {
        var lacks: LackingValues = []
        if normals.isEmpty { lacks.insert(.normals) }
        if tangents.isEmpty, bitangents.isEmpty { lacks.insert(.frame) }
        if coordinates.isEmpty { lacks.insert(.coordinates) }
        return lacks
    }

    var bounds: BoundingBox { positions.reduce(into: .empty) { $0.formUnion($1) } }

    mutating func add(_ position: SIMD3<Float>, normal: SIMD3<Float>, tangent: SIMD3<Float>, bitangent: SIMD3<Float>, _ uv: SIMD2<Float>) {
        positions.append(position)
        normals.append(normal)
        tangents.append(tangent)
        bitangents.append(bitangent)
        coordinates.append(uv)
    }

    /// Two triangles over four corners, `a` to `b` to `c` to `d` round the
    /// edge.
    mutating func quad(_ a: Int, _ b: Int, _ c: Int, _ d: Int) {
        indices += [a, b, c, a, c, d].map(UInt32.init)
    }

    mutating func triangle(_ a: Int, _ b: Int, _ c: Int) {
        indices += [a, b, c].map(UInt32.init)
    }

    mutating func append(_ other: MeshData) {
        let first = UInt32(positions.count)
        positions += other.positions
        normals += other.normals
        tangents += other.tangents
        bitangents += other.bitangents
        coordinates += other.coordinates
        indices += other.indices.map { $0 + first }
    }

    // MARK: From a descriptor

    /// A descriptor's parts: one, or one for each material it names.
    static func parts(of descriptor: MeshDescriptor) throws -> [MeshData] {
        let count = descriptor.positions.count
        var indices: [UInt32]
        /// The face each triangle came from, for materials a face.
        var faces: [Int]
        switch descriptor.primitives {
        case nil:
            throw LowLevelMeshError("the mesh descriptor \(descriptor.name) has no primitives")
        case let .triangles(triangles)?:
            indices = triangles
            faces = Array(0..<triangles.count / 3)
        case let .trianglesAndQuads(triangles, quads)?:
            indices = triangles
            faces = Array(0..<triangles.count / 3)
            for quad in 0..<quads.count / 4 {
                let q = quads[(quad * 4)..<(quad * 4 + 4)].map { $0 }
                indices += [q[0], q[1], q[2], q[0], q[2], q[3]]
                faces += [triangles.count / 3 + quad, triangles.count / 3 + quad]
            }
        }
        indices.removeLast(indices.count % 3)
        guard indices.allSatisfy({ $0 < count }) else { throw LowLevelMeshError("the mesh descriptor \(descriptor.name) has an index past its \(count) positions") }
        func checked<T>(_ buffer: MeshBuffer<T>?, _ what: String) throws -> [T] {
            guard let buffer else { return [] }
            guard buffer.count == count else { throw LowLevelMeshError("the mesh descriptor \(descriptor.name) has \(buffer.count) \(what) for \(count) positions") }
            return buffer.elements
        }
        var whole = MeshData()
        whole.positions = descriptor.positions.elements
        whole.normals = try checked(descriptor.normals, "normals")
        whole.tangents = try checked(descriptor.tangents, "tangents")
        whole.bitangents = try checked(descriptor.bitangents, "bitangents")
        whole.coordinates = try checked(descriptor.textureCoordinates, "texture coordinates")
        whole.indices = indices
        switch descriptor.materials {
        case let .allFaces(material):
            whole.material = Int(material)
            whole.fillIn(faces: faces)
            return [whole]
        case let .perFace(materials):
            guard let last = faces.last, materials.count > last else { throw LowLevelMeshError("the mesh descriptor \(descriptor.name) has \(materials.count) materials for its faces") }
            // In the order the faces first name them. Each part has its own
            // vertices, so generated normals crease where the material
            // changes.
            var order: [UInt32] = []
            for face in faces where !order.contains(materials[face]) { order.append(materials[face]) }
            return order.map { material in
                let kept = faces.indices.filter { materials[faces[$0]] == material }
                var part = whole.keeping(triangles: kept)
                part.material = Int(material)
                part.fillIn(faces: kept.map { faces[$0] })
                return part
            }
        }
    }

    /// Some of the triangles, with only the vertices they use.
    private func keeping(triangles: [Int]) -> MeshData {
        var part = MeshData()
        var moved = [UInt32?](repeating: nil, count: positions.count)
        // In the order the triangles first use them.
        for old in triangles.flatMap({ [indices[$0 * 3], indices[$0 * 3 + 1], indices[$0 * 3 + 2]] }) where moved[Int(old)] == nil {
            moved[Int(old)] = UInt32(part.positions.count)
            part.positions.append(positions[Int(old)])
            if !normals.isEmpty { part.normals.append(normals[Int(old)]) }
            if !tangents.isEmpty { part.tangents.append(tangents[Int(old)]) }
            if !bitangents.isEmpty { part.bitangents.append(bitangents[Int(old)]) }
            if !coordinates.isEmpty { part.coordinates.append(coordinates[Int(old)]) }
        }
        part.indices = triangles.flatMap { [indices[$0 * 3], indices[$0 * 3 + 1], indices[$0 * 3 + 2]] }.compactMap { moved[Int($0)] }
        return part
    }

    /// Works out the normals and tangents a mesh came without, as Apple's
    /// does: each face counts by its area, a quad as a whole for its four
    /// corners, and a tangent and bitangent are each squared up against the
    /// normal, not against each other. Given one of the two, it makes neither.
    /// `faces` says which each triangle is
    /// of, in order.
    private mutating func fillIn(faces: [Int]) {
        let needsTangents = !coordinates.isEmpty && tangents.isEmpty && bitangents.isEmpty
        guard normals.isEmpty || needsTangents else { return }
        let none = [SIMD3<Float>](repeating: SIMD3(), count: positions.count)
        var facing = none, along = none, across = none
        var next = 0
        while next < faces.count {
            let start = next
            while next < faces.count, faces[next] == faces[start] { next += 1 }
            var face = SIMD3<Float>(), du = SIMD3<Float>(), dv = SIMD3<Float>()
            var corners: [Int] = [], areas: Float = 0
            for triangle in start..<next {
                let (a, b, c) = (Int(indices[triangle * 3]), Int(indices[triangle * 3 + 1]), Int(indices[triangle * 3 + 2]))
                for corner in [a, b, c] where !corners.contains(corner) { corners.append(corner) }
                let e1 = positions[b] - positions[a], e2 = positions[c] - positions[a]
                let normal = cross(e1, e2)
                face += normal
                areas += length(normal)
                guard needsTangents else { continue }
                let d1 = coordinates[b] - coordinates[a], d2 = coordinates[c] - coordinates[a]
                let area = d1.x * d2.y - d1.y * d2.x
                guard area != 0 else { continue }
                du += (e1 * d2.y - e2 * d1.y) * (length(normal) / area)
                dv += (e2 * d1.x - e1 * d2.x) * (length(normal) / area)
            }
            // A bent quad counts by the area it faces.
            let share = areas > 0 ? length(face) / areas : 0
            for corner in corners {
                facing[corner] += face
                along[corner] += du * share
                across[corner] += dv * share
            }
        }
        if normals.isEmpty { normals = facing.map { direction($0) ?? SIMD3(0, 0, 1) } }
        guard needsTangents else { return }
        func squaredUp(_ sums: [SIMD3<Float>], _ fallback: SIMD3<Float>) -> [SIMD3<Float>] {
            zip(sums, normals).map { sum, normal in
                let n = direction(normal) ?? SIMD3(0, 0, 1)
                return direction(sum - n * dot(sum, n)) ?? fallback
            }
        }
        tangents = squaredUp(along, SIMD3(1, 0, 0))
        bitangents = squaredUp(across, SIMD3(0, 1, 0))
    }
}
#endif
