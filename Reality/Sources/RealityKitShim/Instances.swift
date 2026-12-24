#if SPRITEKIT_SHIM
import SpriteKitShim

/// Where the copies of a mesh stand: a transform each, in its entity's space.
public final class LowLevelInstanceData {
    public let instanceCapacity: Int
    /// How many of them are drawn. One past what there is room for is
    /// ignored, and with none the first is still drawn, as on Apple.
    public var instanceCount: Int {
        didSet {
            if !(0...instanceCapacity).contains(instanceCount) { instanceCount = oldValue }
            if instanceCount != oldValue { boxes = [:] }
        }
    }

    /// The transforms, as they lie in memory.
    package let bytes: MeshBytes
    package var drawnCount: Int { min(max(instanceCount, 1), instanceCapacity) }
    private static let stride = MemoryLayout<float4x4>.stride

    public convenience init(instanceCount: Int) throws { try self.init(instanceCount: instanceCount, instanceCapacity: instanceCount) }

    /// The transforms are all zeros, which show nothing, until they are set.
    public init(instanceCount: Int, instanceCapacity: Int) throws {
        guard instanceCount >= 0, instanceCapacity >= 0 else { throw LowLevelInstanceDataError("there can't be \(instanceCount) of \(instanceCapacity) instances") }
        self.instanceCapacity = instanceCapacity
        self.instanceCount = min(instanceCount, instanceCapacity)
        bytes = MeshBytes(count: instanceCapacity * Self.stride)
    }

    public func read(using commandBuffer: any MTLCommandBuffer) -> any MTLBuffer { bytes }

    /// What `commandBuffer` copies into the result shows once it is
    /// committed.
    public func replace(using commandBuffer: any MTLCommandBuffer) -> any MTLBuffer {
        (commandBuffer as? RuntimeCommandBuffer)?.record { [bytes] in bytes.modify { _ in } }
        return bytes
    }

    /// All there is room for, drawn or not.
    public func withTransforms(_ body: (UnsafeBufferPointer<float4x4>) -> Void) { body(bytes.bytes.bindMemory(to: float4x4.self)) }
    public func withMutableTransforms(_ body: (UnsafeMutableBufferPointer<float4x4>) -> Void) { bytes.modify { body($0.bindMemory(to: float4x4.self)) } }
    /// For writing all of them: what they were isn't promised.
    public func replaceMutableTransforms(_ body: (UnsafeMutableBufferPointer<float4x4>) -> Void) { withMutableTransforms(body) }

    // MARK: Bounds

    private var boxes: [BoundingBox: BoundingBox] = [:]
    private var boxesVersion: UInt64 = 0

    /// The box round `box` at every place there is one. Worked out again only
    /// when they change.
    func bounds(of box: BoundingBox) -> BoundingBox {
        // A posed mesh has another box in every frame.
        if boxesVersion != bytes.version || boxes.count > 16 { (boxes, boxesVersion) = ([:], bytes.version) }
        if let bounds = boxes[box] { return bounds }
        var bounds = BoundingBox.empty
        withTransforms { for transform in $0.prefix(drawnCount) { bounds.formUnion(box.transformed(by: transform)) } }
        boxes[box] = bounds
        return bounds
    }
}

struct LowLevelInstanceDataError: Error, CustomStringConvertible {
    let description: String
    init(_ description: String) { self.description = description }
}

/// Draws an entity's mesh many times over, at a cost near that of drawing it
/// once. As on Apple, a part with nothing set isn't drawn if a later one has
/// something, or ever had; the parts after the last such are drawn once, where
/// the entity is.
public struct MeshInstancesComponent: Component {
    public struct Part {
        public var data: LowLevelInstanceData
        /// Round all the copies, in the entity's space, to tell whether they
        /// are in view. Left nil, it is worked out from the transforms each
        /// time they change.
        public var bounds: BoundingBox?

        public init(data: LowLevelInstanceData, bounds: BoundingBox? = nil) {
            self.data = data
            self.bounds = bounds
        }

        func bounds(of part: BoundingBox) -> BoundingBox { bounds ?? data.bounds(of: part) }
    }

    private var parts: [Part?] = []

    /// Whose copies a part of a mesh has, past all of which there are none. A
    /// later model's part that is past them has those of the first model's in
    /// its place, as on Apple.
    func number(of index: Int, _ detail: LowLevelMesh.Detail?) -> Int? {
        let index = detail?.index ?? index
        return index < parts.count ? index : detail.flatMap { $0.local < parts.count ? $0.local : nil }
    }

    public init() {}

    /// Gives every part of one of the mesh's models the same instances. A mesh
    /// with more than one has to be told which.
    public init(mesh: MeshResource, modelID: String? = nil, instances: LowLevelInstanceData, bounds: BoundingBox? = nil) throws {
        let models = mesh.models
        guard modelID != nil || models.count == 1 else { throw MeshInstancesComponentError.undefinedModel }
        var first = 0
        for model in models {
            if modelID == nil || model.id == modelID {
                for index in model.parts.indices { self[partIndex: first + index] = Part(data: instances, bounds: bounds) }
                return
            }
            first += model.parts.count
        }
        throw MeshInstancesComponentError.modelNameNotFound
    }

    /// For the mesh's part at that index, counted through all its models
    /// (`MeshResource.meshPartIndex(modelID:partID:)`).
    public subscript(partIndex partIndex: Int) -> Part? {
        get { parts.indices.contains(partIndex) ? parts[partIndex] : nil }
        set {
            guard partIndex >= 0 else { return }
            if partIndex >= parts.count {
                guard newValue != nil else { return }
                parts += [Part?](repeating: nil, count: partIndex + 1 - parts.count)
            }
            parts[partIndex] = newValue
        }
    }
}

/// Apple's names, which are its own.
enum MeshInstancesComponentError: Error {
    case modelNameNotFound
    case undefinedModel
}
#endif
