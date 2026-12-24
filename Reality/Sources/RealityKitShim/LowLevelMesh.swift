#if SPRITEKIT_SHIM
import SpriteKitShim

/// Bytes a mesh or its instances are made of, which the renderer copies to the
/// GPU when `version` has moved on from the one it holds.
package final class MeshBytes: MTLBuffer, @unchecked Sendable {
    package let count: Int
    package var label: String?
    package private(set) var version: UInt64 = 1
    /// The renderer's own copy, let go with it.
    package var backing: AnyObject?
    private let base: UnsafeMutableRawPointer

    init(count: Int) {
        self.count = count
        base = .allocate(byteCount: max(count, 16), alignment: 16)
        base.initializeMemory(as: UInt8.self, repeating: 0, count: max(count, 16))
    }

    deinit { base.deallocate() }

    package var bytes: UnsafeRawBufferPointer { UnsafeRawBufferPointer(start: base, count: count) }

    package var length: Int { count }
    /// For a copy into it, which has to be followed by a `modify`.
    package func contents() -> UnsafeMutableRawPointer { base }

    func modify(_ body: (UnsafeMutableRawBufferPointer) -> Void) {
        body(UnsafeMutableRawBufferPointer(start: base, count: count))
        version &+= 1
    }
}

/// A mesh whose memory the game lays out and fills itself.
@MainActor public class LowLevelMesh {
    public enum VertexSemantic: Hashable, Sendable {
        case position, color, normal, tangent, bitangent
        case uv0, uv1, uv2, uv3, uv4, uv5, uv6, uv7
        case unspecified
    }

    public struct Attribute: Sendable {
        public var semantic: VertexSemantic
        public var format: MTLVertexFormat
        /// Which of the descriptor's layouts it is read by.
        public var layoutIndex: Int
        public var offset: Int

        public init(semantic: VertexSemantic, format: MTLVertexFormat, layoutIndex: Int = 0, offset: Int) {
            self.semantic = semantic
            self.format = format
            self.layoutIndex = layoutIndex
            self.offset = offset
        }
    }

    public struct Layout: Sendable {
        public var bufferIndex: Int
        public var bufferOffset: Int
        public var bufferStride: Int

        public init(bufferIndex: Int, bufferOffset: Int = 0, bufferStride: Int) {
            self.bufferIndex = bufferIndex
            self.bufferOffset = bufferOffset
            self.bufferStride = bufferStride
        }
    }

    public struct Descriptor: Sendable {
        public var vertexCapacity: Int
        public var vertexAttributes: [Attribute]
        public var vertexLayouts: [Layout]
        public var indexCapacity: Int
        public var indexType: MTLIndexType

        public init(vertexCapacity: Int = 0, vertexAttributes: [Attribute] = [Attribute](), vertexLayouts: [Layout] = [Layout](), indexCapacity: Int = 0, indexType: MTLIndexType = .uint32) {
            self.vertexCapacity = vertexCapacity
            self.vertexAttributes = vertexAttributes
            self.vertexLayouts = vertexLayouts
            self.indexCapacity = indexCapacity
            self.indexType = indexType
        }

        public var vertexBufferCount: Int { (vertexLayouts.map(\.bufferIndex).max() ?? -1) + 1 }

        var indexSize: Int { indexType == .uint16 ? 2 : 4 }
    }

    /// A run of indices drawn with one material.
    public struct Part: Sendable {
        /// Bytes into the index buffer.
        public var indexOffset: Int
        public var indexCount: Int
        public var topology: MTLPrimitiveType
        public var materialIndex: Int
        public var bounds: BoundingBox

        public init(indexOffset: Int = 0, indexCount: Int = 0, topology: MTLPrimitiveType = .triangle, materialIndex: Int = 0, bounds: BoundingBox) {
            self.indexOffset = indexOffset
            self.indexCount = indexCount
            self.topology = topology
            self.materialIndex = materialIndex
            self.bounds = bounds
        }
    }

    public struct PartsCollection {
        var parts: [Part] = []
    }

    public let descriptor: Descriptor
    public var parts = PartsCollection() { didSet { partCount = parts.parts.count } }
    /// For an instances component, which may be made off the main actor.
    nonisolated(unsafe) private(set) var partCount = 0

    public var vertexCapacity: Int { descriptor.vertexCapacity }
    public var indexCapacity: Int { descriptor.indexCapacity }

    /// What is known of the parts of a mesh made of several models or of
    /// contents. Empty for any other: the game may change a low-level one's.
    struct Detail {
        /// Which of the parts laid out it is.
        var data: Int
        /// Its place among all the models' parts, and among its own's.
        var index: Int
        var local: Int
        /// Whether it is a model's second instance, or a later one.
        var isRepeat = false
        /// Which of all the instances it is of.
        var instance = 0
        /// Where it stands in its entity. Nil for in its middle.
        var place: float4x4?
        var skin: Skin?

        struct Skin {
            var skeleton: Int
            /// As `VertexInfluences` has them.
            var boxes: [(joint: Int, box: BoundingBox)]
            var sums: ClosedRange<Float>?
            var lacks: LackingValues
        }
    }

    var details: [Detail] = []
    func detail(of part: Int) -> Detail? { details.isEmpty ? nil : details[part] }
    /// Of each part, where its vertices begin and which of the mesh's instances
    /// it is of: Apple counts a part's own vertices from 0. Empty for a
    /// low-level one, whose vertices are counted as they are.
    var counts: [SIMD2<Int32>] = []
    package var skin: MeshSkin?
    package let vertexBuffers: [MeshBytes]
    package let indices: MeshBytes
    /// What the renderer keeps for the whole mesh.
    package var backing: AnyObject?

    public init(descriptor: Descriptor) throws {
        guard descriptor.indexCapacity > 0 else { throw LowLevelMeshError("a mesh needs an index capacity") }
        guard descriptor.vertexCapacity >= 0 else { throw LowLevelMeshError("a mesh's vertex capacity is \(descriptor.vertexCapacity)") }
        for attribute in descriptor.vertexAttributes {
            guard descriptor.vertexLayouts.indices.contains(attribute.layoutIndex) else {
                throw LowLevelMeshError("attribute \(attribute.semantic) reads layout \(attribute.layoutIndex), of \(descriptor.vertexLayouts.count)")
            }
            guard attribute.format != .invalid else { throw LowLevelMeshError("attribute \(attribute.semantic) has no format") }
            guard attribute.offset >= 0 else { throw LowLevelMeshError("attribute \(attribute.semantic) is at \(attribute.offset)") }
        }
        for layout in descriptor.vertexLayouts where layout.bufferIndex < 0 || layout.bufferStride <= 0 || layout.bufferOffset < 0 {
            throw LowLevelMeshError("a layout's buffer index, stride or offset is out of range")
        }
        self.descriptor = descriptor
        vertexBuffers = (0..<descriptor.vertexBufferCount).map { index in
            let ends = descriptor.vertexLayouts.filter { $0.bufferIndex == index }.map { $0.bufferOffset + $0.bufferStride * descriptor.vertexCapacity }
            return MeshBytes(count: ends.max() ?? 0)
        }
        indices = MeshBytes(count: descriptor.indexCapacity * descriptor.indexSize)
    }

    public func withUnsafeBytes(bufferIndex: Int, _ callback: (UnsafeRawBufferPointer) -> Void) {
        callback(vertexBuffers[bufferIndex].bytes)
    }

    public func withUnsafeMutableBytes(bufferIndex: Int, _ callback: (UnsafeMutableRawBufferPointer) -> Void) {
        vertexBuffers[bufferIndex].modify(callback)
    }

    /// For writing the whole buffer: what it held isn't promised.
    public func replaceUnsafeMutableBytes(bufferIndex: Int, _ callback: (UnsafeMutableRawBufferPointer) -> Void) {
        vertexBuffers[bufferIndex].modify(callback)
    }

    public func withUnsafeIndices(_ callback: (UnsafeRawBufferPointer) -> Void) { callback(indices.bytes) }
    public func withUnsafeMutableIndices(_ callback: (UnsafeMutableRawBufferPointer) -> Void) { indices.modify(callback) }
    public func replaceUnsafeMutableIndices(_ callback: (UnsafeMutableRawBufferPointer) -> Void) { indices.modify(callback) }
}

/// What a mesh's vertices were made without: their positions are read for it,
/// as on Apple.
package struct LackingValues: OptionSet, Hashable, Sendable {
    package let rawValue: UInt8
    package init(rawValue: UInt8) { self.rawValue = rawValue }
    package static let normals = Self(rawValue: 1), frame = Self(rawValue: 2), coordinates = Self(rawValue: 4)
}

struct LowLevelMeshError: Error, CustomStringConvertible {
    let description: String
    init(_ description: String) { self.description = description }
}

extension LowLevelMesh.PartsCollection: MutableCollection, RandomAccessCollection {
    public var startIndex: Int { 0 }
    public var endIndex: Int { parts.count }
    public func index(after i: Int) -> Int { i + 1 }

    public subscript(position: Int) -> LowLevelMesh.Part {
        get { parts[position] }
        set { parts[position] = newValue }
    }

    public mutating func append(_ newElement: LowLevelMesh.Part) { parts.append(newElement) }
    public mutating func append<S>(contentsOf newElements: S) where S: Sequence, S.Element == LowLevelMesh.Part { parts.append(contentsOf: newElements) }
    public mutating func removeAll() { parts.removeAll() }
    public mutating func replaceAll<S>(_ newElements: S) where S: Sequence, S.Element == LowLevelMesh.Part { parts = Array(newElements) }
}
#endif
