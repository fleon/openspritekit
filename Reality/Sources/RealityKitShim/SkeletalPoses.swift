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
public struct SkeletalPoseSet: Collection {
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

    public func index(after i: Int) -> Int { i + 1 }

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

/// How an entity's mesh is posed: joint by joint in the skeletons' order,
/// whatever the names say. An entity gets one, at rest, with a mesh that has
/// skeletons, and has none without.
public struct SkeletalPosesComponent: Component {
    public var poses: SkeletalPoseSet

    public init(poses: [SkeletalPose]) { self.poses = SkeletalPoseSet(poses) }
}

/// Where an entity's joints are, from one frame to the next and one mesh to
/// the next.
@MainActor struct EntityPose {
    /// Of each skeleton, every joint's.
    var transforms: [[Transform]]
    /// Nil while its mesh has no skeletons.
    var skin: PosedSkin?
    /// Whether `skin` is still to be worked out.
    var isStale = true
    /// The transforms the last frame had of it.
    var drawn: [[Transform]]?
    /// Whether the component was taken away. What was drawn of it stays, and
    /// the next one begins at rest.
    var isLeft = false
    /// Whether it takes no poses until it is drawn.
    var isHeld = false
    /// Whether a clip has moved it since its component was last made.
    var isUnread = false

    /// Whether these are as many joints, in each skeleton that both have.
    static func fits(_ transforms: [[Transform]], _ rest: [[Transform]]) -> Bool { zip(transforms, rest).allSatisfy { $0.count == $1.count } }
}

extension Entity {
    /// What Apple's calls each pose an entity holds.
    private static let poseID = "/noSkeleton"

    /// Its model was set. The joints stay where they are if the new mesh has
    /// as many, and otherwise go to rest. As on Apple, one that was drawn with
    /// others then takes no pose before it is drawn again.
    func fitPose() {
        guard let skin = modelComponent?.mesh.storage.skin else {
            guard pose != nil else { return }
            pose?.skin = nil
            heldPoses = nil
            return
        }
        if pose?.skin?.skin === skin, pose?.isUnread == true || heldPoses != nil { return }
        var new = pose ?? EntityPose(transforms: skin.rest)
        if new.isLeft {
            (new.transforms, new.drawn, new.isLeft) = (skin.rest, nil, false)
        } else if EntityPose.fits(new.transforms, skin.rest) {
            // One skeleton more is at rest, and one fewer is gone.
            new.transforms = Array(new.transforms.prefix(skin.rest.count)) + skin.rest.dropFirst(new.transforms.count)
        } else {
            new.transforms = skin.rest
        }
        new.isHeld = new.drawn.map { !EntityPose.fits($0, skin.rest) } ?? false
        if new.skin?.skin !== skin { new.skin = PosedSkin(skin) }
        new.isStale = true
        pose = new
        heldPoses = Self.poses(skin.names, new.transforms)
    }

    private static func poses(_ names: [[String]], _ transforms: [[Transform]]) -> SkeletalPosesComponent {
        SkeletalPosesComponent(poses: zip(names, transforms).map { SkeletalPose(id: poseID, names: $0, transforms: $1) })
    }

    /// Poses the joints: the first pose the first skeleton's. Those given no
    /// transform stay, a skeleton given no pose goes to rest, and no poses at
    /// all change nothing.
    func take(_ component: SkeletalPosesComponent) {
        fetchPoses()
        guard var new = pose, let skin = new.skin?.skin else { return }
        // The arrays in it are then its own to change.
        pose = nil
        defer { pose = new }
        if new.isLeft { (new.transforms, new.isLeft, new.isStale) = (skin.rest, false, true) }
        if heldPoses == nil { heldPoses = Self.poses(skin.names, new.transforms) }
        guard !new.isHeld, !component.poses.isEmpty else { return }
        var poses = component.poses.all
        for (index, rest) in skin.rest.enumerated() {
            let old = new.transforms[index]
            var taken = rest
            if index < poses.count {
                poses[index].id = Self.poseID
                let given = poses[index].jointTransforms.all
                taken = given.count == rest.count ? given : given.count > rest.count ? Array(given.prefix(rest.count)) : given + old.dropFirst(given.count)
            } else {
                poses.append(SkeletalPose(id: Self.poseID, names: skin.names[index], transforms: rest))
            }
            // Told by where they are in memory: holding on to them has any
            // change made elsewhere.
            guard !isSameArray(taken, old) else { continue }
            new.transforms[index] = taken
            new.isStale = true
        }
        poses.removeLast(poses.count - skin.rest.count)
        heldPoses = SkeletalPosesComponent(poses: poses)
    }

    /// The first skeleton's joints, moved by a clip. The component that says
    /// so is made when someone asks (`fetchPoses`): most never do.
    func animate(_ joints: [Transform]) {
        // One that is held still is worked out once.
        guard pose?.transforms[0] != joints else { return }
        pose?.transforms[0] = joints
        pose?.isStale = true
        pose?.isUnread = true
    }

    func fetchPoses() {
        guard let pose, pose.isUnread, let skin = pose.skin?.skin else { return }
        heldPoses = Self.poses(skin.names, pose.transforms)
    }

    /// Its component goes, or would if its model hadn't.
    func leavePose() {
        guard var new = pose, !new.isLeft else { return }
        heldPoses = nil
        if let skin = new.skin?.skin {
            new.transforms = new.drawn.flatMap { EntityPose.fits($0, skin.rest) && $0.count == skin.rest.count ? $0 : nil } ?? skin.rest
            new.isStale = true
        }
        (new.isLeft, new.isHeld, new.isUnread) = (true, false, false)
        pose = new
    }

    /// Where the source's joints are, for a copy that has its components.
    func copyPose(of source: Entity) {
        guard let other = source.pose else { return }
        var new = pose ?? EntityPose(transforms: [])
        (new.transforms, new.isLeft, new.isStale) = (other.transforms, other.isLeft, true)
        pose = new
    }

    /// Its joints as they are posed now, for a frame.
    func posed() -> PosedSkin? {
        guard let now = pose, let skin = now.skin else { return nil }
        guard now.isStale || now.isHeld || now.drawn == nil else { return skin }
        if now.isStale { skin.work(out: now.transforms) }
        pose?.isStale = false
        pose?.isHeld = false
        pose?.drawn = now.transforms
        return skin
    }
}

extension HasModel {
    /// The first skeleton's pose. To ask for one that was taken away brings it
    /// back, at rest.
    private var firstPose: SkeletalPose? {
        if heldPoses == nil { take(SkeletalPosesComponent(poses: [])) }
        return heldPoses?.poses.default
    }

    /// The first skeleton's joints.
    public var jointNames: [String] { firstPose?.jointNames ?? [] }

    /// Where the first skeleton's joints are, each from its parent on. Given
    /// too few, the others stay as they were, and those too many are ignored.
    public var jointTransforms: [Transform] {
        get { firstPose?.jointTransforms.all ?? [] }
        set {
            guard var component = heldPoses, let pose, let skin = pose.skin?.skin, let count = skin.rest.first?.count else { return }
            let all = newValue.count == count ? newValue : Array(newValue.prefix(count)) + pose.transforms[0].dropFirst(newValue.count)
            if component.poses[0].jointTransforms.count == count {
                component.poses[0].jointTransforms = JointTransforms(all)
            } else {
                component.poses[0] = SkeletalPose(id: component.poses[0].id, names: skin.names[0], transforms: all)
            }
            take(component)
        }
    }
}
#endif
