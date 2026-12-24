#if SPRITEKIT_SHIM
import SpriteKitShim

/// Names for what a mesh can hold, and the types of each.
public enum MeshBuffers {
    public struct Identifier: Hashable, CustomStringConvertible, Sendable {
        public let name: String
        public var description: String { name }

        public static let positions = Identifier(name: "vertexPosition")
        public static let normals = Identifier(name: "vertexNormal")
        public static let tangents = Identifier(name: "vertexTangent")
        public static let bitangents = Identifier(name: "vertexBitangent")
        public static let textureCoordinates = Identifier(name: "vertexUV")
        public static let triangleIndices = Identifier(name: "indexTriangles")
        public static let jointInfluences = Identifier(name: "skinnedAnimationJointInfluences")
    }

    public typealias Positions = MeshBuffer<SIMD3<Float>>
    public typealias Normals = MeshBuffer<SIMD3<Float>>
    public typealias Tangents = MeshBuffer<SIMD3<Float>>
    public typealias TextureCoordinates = MeshBuffer<SIMD2<Float>>
    public typealias TriangleIndices = MeshBuffer<UInt32>
    public typealias JointInfluences = MeshBuffer<MeshJointInfluence>
}

/// One value a vertex.
public struct MeshBuffer<Element>: Sequence {
    public let elements: [Element]
    public var count: Int { elements.count }

    public func makeIterator() -> IndexingIterator<[Element]> { elements.makeIterator() }
}

// Only for the types a mesh takes, as Apple's.
extension MeshBuffer where Element == SIMD3<Float> {
    public init(_ array: [Element]) { elements = array }
    public init<S>(_ sequence: S) where S: Sequence, S.Element == SIMD3<Float> { elements = Array(sequence) }
}

extension MeshBuffer where Element == SIMD2<Float> {
    public init(_ array: [Element]) { elements = array }
    public init<S>(_ sequence: S) where S: Sequence, S.Element == SIMD2<Float> { elements = Array(sequence) }
}

extension MeshBuffer where Element == UInt32 {
    public init(_ array: [Element]) { elements = array }
    public init<S>(_ sequence: S) where S: Sequence, S.Element == UInt32 { elements = Array(sequence) }
}

extension MeshBuffer where Element == MeshJointInfluence {
    public init(_ array: [Element]) { elements = array }
    public init<S>(_ sequence: S) where S: Sequence, S.Element == MeshJointInfluence { elements = Array(sequence) }
}

/// A mesh as plain arrays, for `MeshResource.generate(from:)`.
public struct MeshDescriptor {
    public enum Materials {
        case allFaces(UInt32)
        case perFace([UInt32])
    }

    public enum Primitives {
        case triangles([UInt32])
        case trianglesAndQuads(triangles: [UInt32], quads: [UInt32])
    }

    public var name: String
    public var materials = Materials.allFaces(0)
    public var primitives: Primitives?
    public var positions = MeshBuffers.Positions([])
    /// Left nil, they're worked out from the faces.
    public var normals: MeshBuffers.Normals?
    /// Left nil, both are worked out from the texture coordinates, if there
    /// are any.
    public var tangents: MeshBuffers.Tangents?
    public var bitangents: MeshBuffers.Tangents?
    public var textureCoordinates: MeshBuffers.TextureCoordinates?

    public init(name: String = "") { self.name = name }
}
#endif
