import Foundation
import RealityKit

/// Apple's generated meshes, part by part: every vertex of a small one and
/// some of a large one's, for `GeneratedMeshTests`.
@MainActor func generatedMeshes() throws -> [String: [[String: [Float]]]] {
    var fan = MeshDescriptor(name: "fan")
    fan.positions = MeshBuffers.Positions([V3(0, 0, 0), V3(1, 0, 0), V3(1, 1, 0.2), V3(0, 1, 0), V3(-1, 0.5, 0.5), V3(0, 2, 1)])
    fan.textureCoordinates = MeshBuffers.TextureCoordinates([SIMD2(0, 0), SIMD2(1, 0), SIMD2(1, 1), SIMD2(0, 1), SIMD2(-1, 0.5), SIMD2(0.2, 2)])
    fan.primitives = .trianglesAndQuads(triangles: [0, 3, 4, 3, 5, 4], quads: [0, 1, 2, 3])
    var split = fan
    split.materials = .perFace([1, 0, 1])
    var flat = fan
    flat.textureCoordinates = nil
    var lined = flat
    lined.tangents = MeshBuffers.Tangents((0..<6).map { V3(1, Float($0) * 0.1, 0.2) })
    var crossed = flat
    crossed.bitangents = MeshBuffers.Tangents((0..<6).map { V3(Float($0) * 0.1, 1, 0.2) })
    var both = fan
    both.tangents = lined.tangents
    let meshes: [(String, MeshResource)] = [
        ("box", .generateBox(width: 1, height: 2, depth: 3)),
        ("box split", .generateBox(width: 1, height: 2, depth: 3, splitFaces: true)),
        ("box rounded", .generateBox(width: 1, height: 2, depth: 3, cornerRadius: 0.1)),
        ("box too round", .generateBox(width: 1, height: 2, depth: 3, cornerRadius: 5)),
        ("plane upright", .generatePlane(width: 2, height: 3)),
        ("plane lying", .generatePlane(width: 2, depth: 3)),
        ("plane rounded", .generatePlane(width: 2, height: 3, cornerRadius: 0.4)),
        ("plane lying rounded", .generatePlane(width: 2, depth: 3, cornerRadius: 0.4)),
        ("sphere", .generateSphere(radius: 0.5)),
        ("cone", .generateCone(height: 1, radius: 0.5)),
        ("cylinder", .generateCylinder(height: 1, radius: 0.5)),
        ("fan", try .generate(from: [fan])), ("fan split", try .generate(from: [split])), ("fan with no coordinates", try .generate(from: [flat])),
        ("fan with tangents", try .generate(from: [lined])), ("fan with bitangents", try .generate(from: [crossed])), ("fan with tangents and coordinates", try .generate(from: [both])),
    ]
    var results: [String: [[String: [Float]]]] = [:]
    for (name, mesh) in meshes {
        results[name] = mesh.contents.models.flatMap { model in
            model.parts.map { part in
                let count = part.positions.count, indices = part.triangleIndices.map { Array($0) } ?? []
                // Every so many: a prime, so that they fall all over a grid.
                let step = count <= 200 ? 1 : 97, indexStep = indices.count <= 1200 ? 1 : 101
                func some(_ buffer: MeshBuffers.Tangents?) -> [Float] { buffer.map { Array($0) }.map { all in stride(from: 0, to: all.count, by: step).flatMap { [all[$0].x, all[$0].y, all[$0].z] } } ?? [] }
                let coordinates = part.textureCoordinates.map { Array($0) } ?? []
                return [
                    "count": [Float(count), Float(indices.count), Float(part.materialIndex)],
                    "positions": some(part.positions), "normals": some(part.normals), "tangents": some(part.tangents), "bitangents": some(part.bitangents),
                    "coordinates": stride(from: 0, to: coordinates.count, by: step).flatMap { [coordinates[$0].x, coordinates[$0].y] },
                    "indices": stride(from: 0, to: indices.count, by: indexStep).map { Float(indices[$0]) },
                ]
            }
        }
    }
    return results
}
