#if SPRITEKIT_SHIM
import SpriteKitShim

/// How much one of a skeleton's joints moves a vertex.
public struct MeshJointInfluence {
    public var jointIndex: Int
    public var weight: Float

    public init() { self.init(jointIndex: 0, weight: 0) }

    public init(jointIndex: Int, weight: Float) {
        self.jointIndex = jointIndex
        self.weight = weight
    }
}

/// A name for a buffer that also says what is in it.
public protocol MeshBufferSemantic: Identifiable {
    associatedtype Element
    var id: MeshBuffers.Identifier { get }
}

extension MeshBuffers {
    public struct Semantic<Element>: MeshBufferSemantic {
        public let id: Identifier
    }

    public static let positions = Semantic<SIMD3<Float>>(id: .positions)
    public static let normals = Semantic<SIMD3<Float>>(id: .normals)
    public static let tangents = Semantic<SIMD3<Float>>(id: .tangents)
    public static let bitangents = Semantic<SIMD3<Float>>(id: .bitangents)
    public static let textureCoordinates = Semantic<SIMD2<Float>>(id: .textureCoordinates)
    public static let triangleIndices = Semantic<UInt32>(id: .triangleIndices)
    public static let jointInfluences = Semantic<MeshJointInfluence>(id: .jointInfluences)

    /// One the port keeps and draws nothing with.
    public static func custom<Value>(_ name: String, type: Value.Type) -> Semantic<Value> { Semantic(id: Identifier(name: "\"\(name)\"")) }
}

/// Things in order, each found by its name. Of two by one name the last is
/// kept, in the first's place.
public struct MeshCollection<Element: Identifiable>: Collection, ExpressibleByArrayLiteral where Element.ID == String {
    private var elements: [Element] = []

    public init() {}
    public init(_ elements: [Element]) { for element in elements { update(element) } }
    public init(arrayLiteral: Element...) { self.init(arrayLiteral) }

    public var startIndex: Int { 0 }
    public var endIndex: Int { elements.count }
    public func index(after i: Int) -> Int { i + 1 }
    public subscript(position: Int) -> Element { elements[position] }
    public subscript(id: String) -> Element? { elements.first { $0.id == id } }

    /// Only if its name isn't taken.
    @discardableResult public mutating func insert(_ element: Element) -> Bool {
        guard self[element.id] == nil else { return false }
        elements.append(element)
        return true
    }

    /// In place of the one by its name, or as a new one. It answers the one
    /// given, as Apple's does.
    @discardableResult public mutating func update(_ element: Element) -> Element? {
        if let index = elements.firstIndex(where: { $0.id == element.id }) { elements[index] = element } else { elements.append(element) }
        return element
    }

    @discardableResult public mutating func remove(id: String) -> Element? {
        elements.firstIndex { $0.id == id }.map { elements.remove(at: $0) }
    }

    public mutating func removeAll() { elements.removeAll() }
}

public typealias MeshModelCollection = MeshCollection<MeshResource.Model>
public typealias MeshPartCollection = MeshCollection<MeshResource.Part>
public typealias MeshInstanceCollection = MeshCollection<MeshResource.Instance>
public typealias MeshSkeletonCollection = MeshCollection<MeshResource.Skeleton>

extension MeshResource {
    /// A run of triangles with one material, and the values of its vertices.
    public struct Part: Identifiable {
        public var id: String
        public var materialIndex: Int
        /// Left nil, each three vertices are a triangle.
        public var triangleIndices: MeshBuffers.TriangleIndices?
        /// Which of the contents' skeletons moves it.
        public var skeletonID: String?
        public var jointInfluences: JointInfluences?
        private var buffers: [MeshBuffers.Identifier: Any] = [:]

        public init(id: String, materialIndex: Int) {
            self.id = id
            self.materialIndex = materialIndex
        }

        /// Nothing is worked out for what isn't set, as it is for a
        /// `MeshDescriptor`: a shader reads the positions in its place.
        public subscript<S: MeshBufferSemantic>(semantic: S) -> MeshBuffer<S.Element>? {
            get { semantic.id == .triangleIndices ? triangleIndices as? MeshBuffer<S.Element> : buffers[semantic.id] as? MeshBuffer<S.Element> }
            set {
                if semantic.id == .triangleIndices { triangleIndices = newValue as? MeshBuffers.TriangleIndices } else { buffers[semantic.id] = newValue }
            }
        }

        public var positions: MeshBuffers.Positions {
            get { self[MeshBuffers.positions] ?? .init([]) }
            set { self[MeshBuffers.positions] = newValue }
        }
        public var normals: MeshBuffers.Normals? {
            get { self[MeshBuffers.normals] }
            set { self[MeshBuffers.normals] = newValue }
        }
        public var tangents: MeshBuffers.Tangents? {
            get { self[MeshBuffers.tangents] }
            set { self[MeshBuffers.tangents] = newValue }
        }
        public var bitangents: MeshBuffers.Tangents? {
            get { self[MeshBuffers.bitangents] }
            set { self[MeshBuffers.bitangents] = newValue }
        }
        public var textureCoordinates: MeshBuffers.TextureCoordinates? {
            get { self[MeshBuffers.textureCoordinates] }
            set { self[MeshBuffers.textureCoordinates] = newValue }
        }
    }

    /// The parts of a thing, which instances put in the mesh.
    public struct Model: Identifiable {
        public var id: String
        public var parts: MeshPartCollection

        public init(id: String, parts: [Part]) {
            self.id = id
            self.parts = MeshPartCollection(parts)
        }

        /// The first descriptor's parts. Apple's leaves the others out.
        @MainActor public init(id: String, descriptors: [MeshDescriptor]) throws {
            guard let first = descriptors.first else { throw LowLevelMeshError("the mesh model \(id) has no descriptors") }
            guard first.positions.count > 0 else { throw LowLevelMeshError("the mesh descriptor \(first.name) has no positions") }
            let parts = try MeshData.parts(of: first)
            self.init(id: id, parts: zip(MeshResource.partNames(of: first, count: parts.count), parts).map { Part(id: $0, $1) })
        }
    }

    /// Where one of the models stands.
    public struct Instance: Identifiable {
        public var id: String
        public var model: String
        public var transform: float4x4

        public init(id: String, model: String, at transform: float4x4? = nil) {
            self.id = id
            self.model = model
            self.transform = transform ?? .identity
        }
    }

    /// Bones for parts to hang on, each parent before its children.
    public struct Skeleton: Identifiable {
        public struct Joint: Equatable {
            public var name: String
            public var parentIndex: Int?
            /// From the mesh as it was made to the joint.
            public var inverseBindPoseMatrix: float4x4
            /// From the joint to its parent, while nothing poses it.
            public var restPoseTransform: Transform

            public init(name: String, parentIndex: Int?, inverseBindPoseMatrix: float4x4, restPoseTransform: Transform) {
                self.name = name
                self.parentIndex = parentIndex
                self.inverseBindPoseMatrix = inverseBindPoseMatrix
                self.restPoseTransform = restPoseTransform
            }
        }

        public var id: String
        public var joints: [Joint]

        public init(id: String, joints: [Joint]) {
            self.id = id
            self.joints = joints
        }

        /// Nil if there aren't as many of each as there are names, or a child
        /// comes before its parent. Without rest poses, each is its inverse
        /// bind matrix undone. A parent below 0 is none.
        public init?(id: String, jointNames: [String], inverseBindPoseMatrices: [float4x4], restPoseTransforms: [Transform]? = nil, parentIndices: [Int?]? = nil) {
            let count = jointNames.count
            guard inverseBindPoseMatrices.count == count, restPoseTransforms.map({ $0.count == count }) ?? true, parentIndices.map({ $0.count == count }) ?? true else { return nil }
            self.init(id: id, joints: jointNames.indices.map { index in
                let bind = inverseBindPoseMatrices[index]
                return Joint(name: jointNames[index], parentIndex: parentIndices?[index].flatMap { $0 < 0 ? nil : $0 }, inverseBindPoseMatrix: bind, restPoseTransform: restPoseTransforms?[index] ?? Transform(matrix: bind.inverse))
            })
            guard isInOrder else { return nil }
        }

        /// Apple's leaves a skeleton out that has no joints, two by one name,
        /// or a child before its parent.
        var isUsable: Bool { !joints.isEmpty && isInOrder && Set(joints.map(\.name)).count == joints.count }

        private var isInOrder: Bool { joints.enumerated().allSatisfy { index, joint in joint.parentIndex.map { (0..<index).contains($0) } ?? true } }
    }

    public struct JointInfluences {
        /// Those of the first vertex, then the next one's.
        public let influences: MeshBuffers.JointInfluences
        let perVertex: Int

        public init(influences: MeshBuffers.JointInfluences, influencesPerVertex: Int) {
            self.influences = influences
            perVertex = influencesPerVertex
        }
    }

    /// All a mesh is made of.
    public struct Contents {
        public var models = MeshModelCollection()
        /// Left empty, each model is there once.
        public var instances = MeshInstanceCollection()
        public var skeletons = MeshSkeletonCollection()

        public init() {}
    }

    public static func generate(from content: Contents) throws -> MeshResource { try MeshResource(content) }

    public nonisolated convenience init(from content: Contents) async throws { try await self.init(content) }
}

extension MeshResource.Part {
    init(id: String, _ data: MeshData) {
        self.init(id: id, materialIndex: data.material)
        positions = .init(data.positions)
        if !data.normals.isEmpty { normals = .init(data.normals) }
        if !data.tangents.isEmpty { tangents = .init(data.tangents) }
        if !data.bitangents.isEmpty { bitangents = .init(data.bitangents) }
        if !data.coordinates.isEmpty { textureCoordinates = .init(data.coordinates) }
        triangleIndices = .init(data.indices)
    }
}

extension MeshData {
    /// A part's values. Nil for one that shows nothing.
    @MainActor init?(_ part: MeshResource.Part, _ skeletons: [MeshResource.Skeleton]) throws {
        let count = part.positions.count
        guard count > 0 else { return nil }
        func checked<T>(_ buffer: MeshBuffer<T>?, _ what: String) throws -> [T]? {
            guard let buffer else { return nil }
            guard buffer.count == count else { throw LowLevelMeshError("the mesh part \(part.id) has \(buffer.count) \(what) for \(count) positions") }
            return buffer.elements
        }
        positions = part.positions.elements
        normals = try checked(part.normals, "normals") ?? []
        coordinates = try checked(part.textureCoordinates, "texture coordinates") ?? []
        bitangents = try checked(part.bitangents, "bitangents") ?? []
        // Alone they come to nothing, on Apple too.
        if let along = try checked(part.tangents, "tangents"), !bitangents.isEmpty { tangents = along }
        indices = part.triangleIndices?.elements ?? (0..<UInt32(count)).map { $0 }
        indices.removeLast(indices.count % 3)
        guard indices.allSatisfy({ $0 < count }) else { throw LowLevelMeshError("the mesh part \(part.id) has an index past its \(count) positions") }
        material = part.materialIndex
        guard let given = part.jointInfluences, let skeleton = skeletons.firstIndex(where: { $0.id == part.skeletonID }) else { return }
        guard given.perVertex > 0, given.influences.count >= count * given.perVertex else {
            throw LowLevelMeshError("the mesh part \(part.id) has \(given.influences.count) joint influences, \(given.perVertex) a vertex, for \(count) positions")
        }
        influences = VertexInfluences(given, count: count, joints: skeletons[skeleton].joints.count, positions: positions)
        self.skeleton = skeleton
    }
}

extension MeshResource {
    convenience init(_ content: Contents) throws {
        let skeletons = content.skeletons.filter(\.isUsable)
        var instances = content.instances.filter { content.models[$0.model] != nil }
        if instances.isEmpty { instances = content.models.map { Instance(id: "\($0.id)_instance", model: $0.id) } }
        var data: [MeshData] = [], models: [Named] = [], details: [LowLevelMesh.Detail] = [], first = 0, placed = 0
        for model in content.models {
            var parts = try model.parts.compactMap { part in try MeshData(part, skeletons).map { (id: part.id, data: $0) } }
            // Apple's poses no part of a model unless all of them have joints.
            if parts.contains(where: { $0.data.influences == nil }) { for index in parts.indices { parts[index].data.influences = nil } }
            models.append(Named(id: model.id, parts: parts.map(\.id)))
            for (number, instance) in instances.filter({ $0.model == model.id }).enumerated() {
                defer { placed += 1 }
                let place = instance.transform == .identity ? nil : instance.transform
                for (index, part) in parts.enumerated() {
                    details.append(.init(
                        data: data.count + index, index: first + index, local: index, isRepeat: number > 0, instance: placed, place: place,
                        skin: part.data.influences.map { .init(skeleton: part.data.skeleton, boxes: $0.boxes, sums: $0.sums, lacks: part.data.lacks) }
                    ))
                }
            }
            if instances.contains(where: { $0.model == model.id }) { data += parts.map(\.data) }
            first += parts.count
        }
        try self.init(data, details: details, skeletons: skeletons)
        made = models
    }
}
#endif
