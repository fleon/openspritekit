#if SPRITEKIT_SHIM
import SpriteKitShim

/// A mesh the game shares between entities.
@preconcurrency @MainActor public class MeshResource: Resource {
    /// Every mesh is one of these underneath, so the renderer has one kind.
    nonisolated(unsafe) let storage: LowLevelMesh
    private nonisolated let isLowLevel: Bool
    /// What it was made of, by name: a model for each descriptor. Set while it
    /// is made, and never after.
    nonisolated(unsafe) var made: [Named] = []

    struct Named {
        var id: String
        var parts: [String]
    }

    nonisolated var models: [Named] {
        isLowLevel ? [Named(id: "Model", parts: (0..<storage.partCount).map { "Part\($0)" })] : made
    }

    /// Which of all its parts that one is, for `MeshInstancesComponent`.
    public func meshPartIndex(modelID: String, partID: String) -> Int? {
        var first = 0
        for model in models {
            if model.id == modelID { return model.parts.firstIndex(of: partID).map { first + $0 } }
            first += model.parts.count
        }
        return nil
    }

    public init(from mesh: LowLevelMesh) throws {
        storage = mesh
        isLowLevel = true
    }

    /// The mesh it was made from. Nil if it was made from anything else.
    public var lowLevelMesh: LowLevelMesh? { isLowLevel ? storage : nil }

    /// As it was made, whatever its joints do.
    public var bounds: BoundingBox {
        storage.parts.indices.reduce(into: .empty) { bounds, index in
            let box = storage.parts[index].bounds
            bounds.formUnion(storage.detail(of: index)?.place.map(box.transformed) ?? box)
        }
    }

    /// One more than the highest material its parts name.
    public var expectedMaterialCount: Int { (storage.parts.map(\.materialIndex).max() ?? -1) + 1 }

    public static func generate(from descriptors: [MeshDescriptor]) throws -> MeshResource {
        let parts = try descriptors.map { try MeshData.parts(of: $0) }
        var details: [LowLevelMesh.Detail] = []
        if parts.count > 1 { for (number, model) in parts.enumerated() { for index in model.indices { details.append(.init(data: details.count, index: details.count, local: index, instance: number)) } } }
        let mesh = try MeshResource(parts.flatMap { $0 }, details: details)
        mesh.made = zip(descriptors, parts).reduce(into: []) { models, made in
            let (descriptor, parts) = made
            let name = descriptor.name.isEmpty ? "MeshModel" : descriptor.name
            models.append(Named(
                id: unique(name, among: models.map(\.id)),
                parts: partNames(of: descriptor, count: parts.count)
            ))
        }
        return mesh
    }

    static func partNames(of descriptor: MeshDescriptor, count: Int) -> [String] {
        if case .allFaces = descriptor.materials, !descriptor.name.isEmpty { return [descriptor.name] }
        return partNames(count)
    }

    private static func partNames(_ count: Int) -> [String] {
        (0..<count).reduce(into: []) { names, _ in names.append(unique("MeshPart", among: names)) }
    }

    /// The name, with a number if it is taken.
    private static func unique(_ name: String, among taken: [String]) -> String {
        guard taken.contains(name) else { return name }
        var number = 1
        while taken.contains("\(name)[\(number)]") { number += 1 }
        return "\(name)[\(number)]"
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
            let mesh = try MeshResource(parts)
            mesh.made = [Named(id: "MeshModel", parts: partNames(parts.count))]
            return mesh
        } catch {
            preconditionFailure("a generated mesh is always one that can be made: \(error)")
        }
    }

    /// Lays the parts out in two buffers: the positions by themselves, which
    /// is all that a shadow map or a tiled GPU's first pass reads, and the
    /// rest. With `details`, each says which of the parts to draw and where.
    init(_ parts: [MeshData], details: [LowLevelMesh.Detail] = [], skeletons: [MeshResource.Skeleton] = []) throws {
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
                    // What this one lacks reads as its position, as it does
                    // where no part has any.
                    let position = part.positions[i], normal = part.normals.isEmpty ? position : part.normals[i]
                    put(normal, bytes, offset)
                    if hasTangents {
                        // One given without the other makes it.
                        let isBare = part.tangents.isEmpty && part.bitangents.isEmpty
                        put(isBare ? position : part.tangents.isEmpty ? cross(part.bitangents[i], normal) : part.tangents[i], bytes, offset + 12)
                        put(isBare ? position : part.bitangents.isEmpty ? cross(normal, part.tangents[i]) : part.bitangents[i], bytes, offset + 24)
                    }
                    if hasCoordinates {
                        let uv = part.coordinates.isEmpty ? SIMD2(position.x, position.y) : part.coordinates[i]
                        bytes.storeBytes(of: uv.x, toByteOffset: offset + stride - 8, as: Float.self)
                        bytes.storeBytes(of: uv.y, toByteOffset: offset + stride - 4, as: Float.self)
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
        var start = 0, first = 0, laid: [LowLevelMesh.Part] = [], firsts: [Int] = []
        for part in parts {
            laid.append(.init(indexOffset: start * indexSize, indexCount: part.indices.count, materialIndex: part.material, bounds: part.bounds))
            firsts.append(first)
            start += part.indices.count
            first += part.positions.count
        }
        storage.counts = details.isEmpty ? firsts.map { SIMD2(Int32($0), 0) } : details.map { SIMD2(Int32(firsts[$0.data]), Int32($0.instance)) }
        storage.parts.append(contentsOf: details.isEmpty ? laid : details.map { laid[$0.data] })
        storage.details = details
        if !skeletons.isEmpty { storage.skin = MeshSkin(parts, skeletons: skeletons) }
    }
}
#endif
