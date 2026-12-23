@testable import RealityKitShim
import Testing

/// The shapes and `generate(from:)`, vertex for vertex against Apple's.
struct GeneratedMeshTests {
    private static func meshes() throws -> [String: [MeshData]] {
        var fan = MeshDescriptor(name: "fan")
        fan.positions = MeshBuffers.Positions([SIMD3(0, 0, 0), SIMD3(1, 0, 0), SIMD3(1, 1, 0.2), SIMD3(0, 1, 0), SIMD3(-1, 0.5, 0.5), SIMD3(0, 2, 1)])
        fan.textureCoordinates = MeshBuffers.TextureCoordinates([SIMD2(0, 0), SIMD2(1, 0), SIMD2(1, 1), SIMD2(0, 1), SIMD2(-1, 0.5), SIMD2(0.2, 2)])
        fan.primitives = .trianglesAndQuads(triangles: [0, 3, 4, 3, 5, 4], quads: [0, 1, 2, 3])
        var split = fan
        split.materials = .perFace([1, 0, 1])
        var flat = fan
        flat.textureCoordinates = nil
        var lined = flat
        lined.tangents = MeshBuffers.Tangents((0..<6).map { SIMD3<Float>(1, Float($0) * 0.1, 0.2) })
        var crossed = flat
        crossed.bitangents = MeshBuffers.Tangents((0..<6).map { SIMD3<Float>(Float($0) * 0.1, 1, 0.2) })
        var both = fan
        both.tangents = lined.tangents
        let size = SIMD3<Float>(1, 2, 3), x = SIMD3<Float>(1, 0, 0), up = SIMD3<Float>(0, 1, 0), back = SIMD3<Float>(0, 0, -1)
        return [
            "box": MeshData.box(size, cornerRadius: 0, splitFaces: false), "box split": MeshData.box(size, cornerRadius: 0, splitFaces: true),
            "box rounded": MeshData.box(size, cornerRadius: 0.1, splitFaces: false), "box too round": MeshData.box(size, cornerRadius: 5, splitFaces: false),
            "plane upright": [.plane(x: x, y: up, size: SIMD2(2, 3), cornerRadius: 0)], "plane lying": [.plane(x: x, y: back, size: SIMD2(2, 3), cornerRadius: 0)],
            "plane rounded": [.plane(x: x, y: up, size: SIMD2(2, 3), cornerRadius: 0.4)], "plane lying rounded": [.plane(x: x, y: back, size: SIMD2(2, 3), cornerRadius: 0.4)],
            "sphere": [.sphere(radius: 0.5)], "cone": [.cone(height: 1, radius: 0.5)], "cylinder": [.cylinder(height: 1, radius: 0.5)],
            "fan": try MeshData.parts(of: fan), "fan split": try MeshData.parts(of: split), "fan with no coordinates": try MeshData.parts(of: flat),
            "fan with tangents": try MeshData.parts(of: lined), "fan with bitangents": try MeshData.parts(of: crossed), "fan with tangents and coordinates": try MeshData.parts(of: both),
        ]
    }

    @Test func oneOfThePairIsEnough() throws {
        var triangle = MeshDescriptor()
        triangle.positions = MeshBuffers.Positions([SIMD3(0, 0, 0), SIMD3(1, 0, 0), SIMD3(0, 1, 0)])
        triangle.primitives = .triangles([0, 1, 2])
        triangle.tangents = MeshBuffers.Tangents([SIMD3<Float>](repeating: SIMD3(1, 0, 0), count: 3))
        let mesh = try MeshResource.generate(from: [triangle]).storage
        mesh.withUnsafeBytes(bufferIndex: 1) { bytes in
            // After the normal and the tangent.
            #expect((0..<3).map { bytes.load(fromByteOffset: 24 + $0 * 4, as: Float.self) } == [0, 1, 0])
        }
    }

    @Test func matchApple() throws {
        let apple = try AppleNumbers.load("meshes.json", as: [String: [[String: [Float]]]].self)
        let port = try Self.meshes()
        #expect(apple.keys.sorted() == port.keys.sorted())
        for (name, parts) in apple {
            let mine = port[name] ?? []
            #expect(parts.count == mine.count, "\(name)")
            for (index, (part, my)) in zip(parts, mine).enumerated() {
                let step = my.positions.count <= 200 ? 1 : 97, indexStep = my.indices.count <= 1200 ? 1 : 101
                func some(_ values: [SIMD3<Float>]) -> [Float] { stride(from: 0, to: values.count, by: step).flatMap { [values[$0].x, values[$0].y, values[$0].z] } }
                let numbers: [String: [Float]] = [
                    "count": [Float(my.positions.count), Float(my.indices.count), Float(my.material)],
                    "positions": some(my.positions), "normals": some(my.normals), "tangents": some(my.tangents), "bitangents": some(my.bitangents),
                    "coordinates": stride(from: 0, to: my.coordinates.count, by: step).flatMap { [my.coordinates[$0].x, my.coordinates[$0].y] },
                    "indices": stride(from: 0, to: my.indices.count, by: indexStep).map { Float(my.indices[$0]) },
                ]
                for (what, values) in part {
                    let difference = AppleNumbers.difference(values, numbers[what] ?? [])
                    #expect(difference < 1e-4, "\(name), part \(index), \(what): off by \(difference)")
                }
            }
        }
    }
}
