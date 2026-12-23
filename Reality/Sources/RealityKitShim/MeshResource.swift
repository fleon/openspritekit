#if SPRITEKIT_SHIM
import SpriteKitShim

/// A mesh the game shares between entities.
@preconcurrency @MainActor public class MeshResource: Resource {
    /// Every mesh is one of these underneath, so the renderer has one kind.
    let storage: LowLevelMesh
    private let isLowLevel: Bool

    public init(from mesh: LowLevelMesh) throws {
        storage = mesh
        isLowLevel = true
    }

    /// The mesh it was made from. Nil if it was made from anything else.
    public var lowLevelMesh: LowLevelMesh? { isLowLevel ? storage : nil }

    public var bounds: BoundingBox { storage.parts.reduce(into: .empty) { $0.formUnion($1.bounds) } }

    /// One more than the highest material its parts name.
    public var expectedMaterialCount: Int { (storage.parts.map(\.materialIndex).max() ?? -1) + 1 }

    public static func generate(from descriptors: [MeshDescriptor]) throws -> MeshResource {
        try MeshResource(descriptors.flatMap { try MeshData.parts(of: $0) })
    }

    public static func generateBox(size: Float, cornerRadius: Float = 0) -> MeshResource {
        generateBox(size: SIMD3(repeating: size), cornerRadius: cornerRadius)
    }

    public static func generateBox(size: SIMD3<Float>, cornerRadius: Float = 0) -> MeshResource {
        generateBox(width: size.x, height: size.y, depth: size.z, cornerRadius: cornerRadius)
    }

    /// `splitFaces` gives each face a material of its own: front, top, back,
    /// bottom, right, left.
    public static func generateBox(width: Float, height: Float, depth: Float, cornerRadius: Float = 0, splitFaces: Bool = false) -> MeshResource {
        generated(MeshData.box(SIMD3(width, height, depth), cornerRadius: cornerRadius, splitFaces: splitFaces))
    }

    /// Upright, facing +z.
    public static func generatePlane(width: Float, height: Float, cornerRadius: Float = 0) -> MeshResource {
        generated([.plane(x: SIMD3(1, 0, 0), y: SIMD3(0, 1, 0), size: SIMD2(width, height), cornerRadius: cornerRadius)])
    }

    /// Lying down, facing +y.
    public static func generatePlane(width: Float, depth: Float, cornerRadius: Float = 0) -> MeshResource {
        generated([.plane(x: SIMD3(1, 0, 0), y: SIMD3(0, 0, -1), size: SIMD2(width, depth), cornerRadius: cornerRadius)])
    }

    public static func generateSphere(radius: Float) -> MeshResource { generated([.sphere(radius: radius)]) }
    public static func generateCone(height: Float, radius: Float) -> MeshResource { generated([.cone(height: height, radius: radius)]) }
    public static func generateCylinder(height: Float, radius: Float) -> MeshResource { generated([.cylinder(height: height, radius: radius)]) }

    private static func generated(_ parts: [MeshData]) -> MeshResource {
        do {
            return try MeshResource(parts)
        } catch {
            preconditionFailure("a generated mesh is always one that can be made: \(error)")
        }
    }

    /// Lays the parts out in two buffers: the positions by themselves, which
    /// is all that a shadow map or a tiled GPU's first pass reads, and the
    /// rest.
    init(_ parts: [MeshData]) throws {
        let hasTangents = parts.contains { !$0.tangents.isEmpty || !$0.bitangents.isEmpty }
        let hasCoordinates = parts.contains { !$0.coordinates.isEmpty }
        var attributes = [
            LowLevelMesh.Attribute(semantic: .position, format: .float3, layoutIndex: 0, offset: 0),
            LowLevelMesh.Attribute(semantic: .normal, format: .float3, layoutIndex: 1, offset: 0),
        ]
        var stride = 12
        if hasTangents {
            attributes.append(.init(semantic: .tangent, format: .float3, layoutIndex: 1, offset: stride))
            attributes.append(.init(semantic: .bitangent, format: .float3, layoutIndex: 1, offset: stride + 12))
            stride += 24
        }
        if hasCoordinates {
            attributes.append(.init(semantic: .uv0, format: .float2, layoutIndex: 1, offset: stride))
            stride += 8
        }
        let vertexCount = parts.reduce(0) { $0 + $1.positions.count }
        // The last short index restarts a strip in WebGL 2, always.
        let indexType: MTLIndexType = vertexCount < 1 << 16 ? .uint16 : .uint32
        storage = try LowLevelMesh(descriptor: .init(
            vertexCapacity: vertexCount,
            vertexAttributes: attributes,
            vertexLayouts: [.init(bufferIndex: 0, bufferStride: 12), .init(bufferIndex: 1, bufferStride: stride)],
            indexCapacity: max(1, parts.reduce(0) { $0 + $1.indices.count }),
            indexType: indexType
        ))
        isLowLevel = false
        func put(_ v: SIMD3<Float>, _ bytes: UnsafeMutableRawBufferPointer, _ offset: Int) {
            bytes.storeBytes(of: v.x, toByteOffset: offset, as: Float.self)
            bytes.storeBytes(of: v.y, toByteOffset: offset + 4, as: Float.self)
            bytes.storeBytes(of: v.z, toByteOffset: offset + 8, as: Float.self)
        }
        storage.withUnsafeMutableBytes(bufferIndex: 0) { bytes in
            var offset = 0
            for part in parts {
                for position in part.positions { put(position, bytes, offset); offset += 12 }
            }
        }
        storage.withUnsafeMutableBytes(bufferIndex: 1) { bytes in
            var offset = 0
            for part in parts {
                for i in part.positions.indices {
                    put(part.normals[i], bytes, offset)
                    if hasTangents, !part.tangents.isEmpty || !part.bitangents.isEmpty {
                        // One given without the other makes it.
                        let normal = part.normals[i]
                        put(part.tangents.isEmpty ? cross(part.bitangents[i], normal) : part.tangents[i], bytes, offset + 12)
                        put(part.bitangents.isEmpty ? cross(normal, part.tangents[i]) : part.bitangents[i], bytes, offset + 24)
                    }
                    if hasCoordinates, !part.coordinates.isEmpty {
                        bytes.storeBytes(of: part.coordinates[i].x, toByteOffset: offset + stride - 8, as: Float.self)
                        bytes.storeBytes(of: part.coordinates[i].y, toByteOffset: offset + stride - 4, as: Float.self)
                    }
                    offset += stride
                }
            }
        }
        let indexSize = storage.descriptor.indexSize
        storage.withUnsafeMutableIndices { bytes in
            var written = 0, first: UInt32 = 0
            for part in parts {
                for index in part.indices {
                    if indexType == .uint16 {
                        bytes.storeBytes(of: UInt16(index + first), toByteOffset: written * 2, as: UInt16.self)
                    } else {
                        bytes.storeBytes(of: index + first, toByteOffset: written * 4, as: UInt32.self)
                    }
                    written += 1
                }
                first += UInt32(part.positions.count)
            }
        }
        var start = 0
        for part in parts {
            storage.parts.append(.init(indexOffset: start * indexSize, indexCount: part.indices.count, materialIndex: part.material, bounds: part.bounds))
            start += part.indices.count
        }
    }
}
#endif
