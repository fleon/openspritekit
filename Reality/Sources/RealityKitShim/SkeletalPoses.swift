#if SPRITEKIT_SHIM
import SpriteKitShim

/// Where each joint of a pose is, from its parent on.
public struct JointTransforms: BidirectionalCollection, MutableCollection, ExpressibleByArrayLiteral, Equatable, Codable, Sendable {
    var all: [Transform]

    public init() { all = [] }
    public init(arrayLiteral elements: Transform...) { all = elements }
    public init<S: Sequence>(_ transforms: S) where S.Element == Transform { all = Array(transforms) }

    public subscript(index: Int) -> Transform {
        get { all[index] }
        set { all[index] = newValue }
    }

    public var startIndex: Int { 0 }
    public var endIndex: Int { all.count }
    public func index(after i: Int) -> Int { i + 1 }
    public func index(before i: Int) -> Int { i - 1 }
}

/// How one skeleton is posed.
public struct SkeletalPose: Identifiable {
    public var id: String
    /// Setting them picks the joints by name, in the new order. One it hadn't
    /// has no size until it is set.
    public var jointNames: [String] {
        get { names }
        set {
            jointTransforms = JointTransforms(newValue.map { self[$0] ?? Transform(scale: SIMD3(), rotation: simd_quatf(vector: SIMD4())) })
            names = newValue
        }
    }
    private(set) var names: [String]
    public var jointTransforms: JointTransforms

    /// As the skeleton rests.
    public init(id: String, from skeleton: MeshResource.Skeleton) {
        self.id = id
        names = skeleton.joints.map(\.name)
        jointTransforms = JointTransforms(skeleton.joints.map(\.restPoseTransform))
    }

    public init(id: String, joints: [(String, Transform)]) {
        self.id = id
        names = joints.map(\.0)
        jointTransforms = JointTransforms(joints.map(\.1))
    }

    init(id: String, names: [String], transforms: [Transform]) {
        self.id = id
        self.names = names
        jointTransforms = JointTransforms(transforms)
    }

    /// Setting one it hasn't, or nil, changes nothing.
    public subscript(joint: String) -> Transform? {
        get { index(of: joint).map { jointTransforms[$0] } }
        set { if let newValue, let index = index(of: joint) { jointTransforms[index] = newValue } }
    }

    private func index(of joint: String) -> Int? { names.firstIndex(of: joint).flatMap { $0 < jointTransforms.count ? $0 : nil } }
}

/// A pose for each of a mesh's skeletons, in their order.
public struct SkeletalPoseSet: RandomAccessCollection, MutableCollection {
    var all: [SkeletalPose]

    public init() { all = [] }
    init(_ poses: [SkeletalPose]) { all = poses }

    /// The first. Setting it changes nothing where there is none.
    public var `default`: SkeletalPose? {
        get { all.first }
        set { if let newValue, !all.isEmpty { all[0] = newValue } }
    }

    public var startIndex: Int { 0 }
    public var endIndex: Int { all.count }

    public subscript(index: Int) -> SkeletalPose {
        get { all[index] }
        set { all[index] = newValue }
    }

    /// Setting one it hasn't, or nil, changes nothing.
    public subscript(poseID: SkeletalPose.ID) -> SkeletalPose? {
        get { index(of: poseID).map { all[$0] } }
        set { if let newValue, let index = index(of: poseID) { all[index] = newValue } }
    }

    public func contains(_ poseID: SkeletalPose.ID) -> Bool { index(of: poseID) != nil }
    public func index(of poseID: SkeletalPose.ID) -> Int? { all.firstIndex { $0.id == poseID } }

    /// In place of the one by its name, which it answers. Without one it
    /// changes nothing.
    @discardableResult public mutating func set(_ newValue: SkeletalPose) -> SkeletalPose? {
        guard let index = index(of: newValue.id) else { return nil }
        let old = all[index]
        all[index] = newValue
        return old
    }
}

/// How an entity's mesh is posed. An entity gets one, at rest, with a mesh
/// that has skeletons, and keeps it when its mesh changes.
public struct SkeletalPosesComponent: Component {
    public var poses: SkeletalPoseSet

    public init(poses: [SkeletalPose]) { self.poses = SkeletalPoseSet(poses) }
}

extension HasModel {
    /// The first skeleton's joints.
    public var jointNames: [String] { components[SkeletalPosesComponent.self]?.poses.default?.jointNames ?? [] }

    /// Where the first skeleton's joints are, each from its parent on. Given
    /// too few, the others stay as they were, and those too many are ignored.
    public var jointTransforms: [Transform] {
        get { components[SkeletalPosesComponent.self]?.poses.default?.jointTransforms.all ?? [] }
        set {
            guard var component = components[SkeletalPosesComponent.self], let pose = component.poses.first else { return }
            let old = pose.jointTransforms
            component.poses[0].jointTransforms = newValue.count == old.count ? JointTransforms(newValue) : JointTransforms(newValue.prefix(old.count) + old.dropFirst(newValue.count))
            components.set(component)
        }
    }
}
#endif
