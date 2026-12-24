#if SPRITEKIT_SHIM
import Foundation
import PlatformServices
import SpriteKitShim

/// A thing in the scene: a place, what it carries (`components`) and what
/// moves with it (`children`).
@preconcurrency @MainActor open class Entity: HasHierarchy, HasTransform, Sendable {
    public var name = ""

    /// Whether it and all under it are drawn, whatever its parents say.
    public var isEnabled = true

    public var isEnabledInHierarchy: Bool {
        var entity: Entity? = self
        while let each = entity {
            guard each.isEnabled else { return false }
            entity = each.parentEntity
        }
        return true
    }

    /// Whether a renderer holds it, and nothing above it is disabled.
    public var isActive: Bool {
        guard isEnabledInHierarchy else { return false }
        return root.renderer != nil
    }

    public nonisolated let id: UInt64 = Entity.nextID()

    // Storage for the protocols below. The transform and the model, which
    // every frame reads, are kept out of the dictionary.
    nonisolated(unsafe) unowned(unsafe) fileprivate(set) var parentEntity: Entity?
    // Read by `deinit`, which may run on any thread.
    nonisolated(unsafe) fileprivate(set) var childEntities: [Entity] = []
    var localTransform: Transform? = Transform()
    var modelComponent: ModelComponent? { didSet { fitPose() } }
    var opacityComponent: OpacityComponent?
    /// Only for one that has, or had, a mesh with skeletons.
    var pose: EntityPose?
    /// Only for one that is, or was, animated.
    var player: AnimationPlayer?
    fileprivate var otherComponents: [ObjectIdentifier: any Component] = [:]
    /// The poses as they were given (`take`).
    var heldPoses: SkeletalPosesComponent? {
        get {
            fetchPoses()
            return otherComponents[ObjectIdentifier(SkeletalPosesComponent.self)] as? SkeletalPosesComponent
        }
        set {
            pose?.isUnread = false
            otherComponents[ObjectIdentifier(SkeletalPosesComponent.self)] = newValue
        }
    }
    var hasOtherComponents: Bool { !otherComponents.isEmpty }
    /// The one that has it as a root: an entity is a root or a child, once.
    weak var renderer: RealityRenderer?

    public required init() {}

    public convenience init<each T>(components: repeat each T) where repeat each T: Component {
        self.init()
        repeat self.components.set(each components)
    }

    public convenience init(components: [any Component]) {
        self.init()
        self.components.set(components)
    }

    deinit {
        // A child outlives its parent when something else holds it.
        for child in childEntities { child.parentEntity = nil }
    }

    public var components: ComponentSet {
        get { ComponentSet(entity: self) }
        set {
            guard newValue.entity !== self else { return }
            components.removeAll()
            components.set(Array(newValue))
        }
    }

    public func findEntity(named name: String) -> Entity? {
        if self.name == name { return self }
        for child in childEntities {
            if let found = child.findEntity(named: name) { return found }
        }
        return nil
    }

    /// A copy with the same components, outside any hierarchy.
    public func clone(recursive: Bool) -> Self {
        let copy = Self()
        // What its `init` added comes with the children, or not at all.
        copy.children.removeAll()
        copy.name = name
        copy.isEnabled = isEnabled
        copy.localTransform = localTransform
        copy.modelComponent = modelComponent
        copy.opacityComponent = opacityComponent
        fetchPoses()
        copy.otherComponents = otherComponents
        copy.copyPose(of: self)
        if recursive {
            for child in childEntities { copy.addChild(child.clone(recursive: true)) }
        }
        copy.didClone(from: self)
        return copy
    }

    /// Called on a new copy, for a subclass to copy its own properties.
    open func didClone(from source: Entity) {}

    public enum ForwardDirection: Hashable {
        case negativeZ
        case positiveZ
    }

    private nonisolated static let ids = Locked<UInt64>(0)

    private nonisolated static func nextID() -> UInt64 {
        ids.withLock { $0 += 1; return $0 }
    }
}

extension Entity: Hashable, Identifiable {
    public nonisolated func hash(into hasher: inout Hasher) { hasher.combine(ObjectIdentifier(self)) }
    public nonisolated static func == (lhs: Entity, rhs: Entity) -> Bool { lhs === rhs }
}

extension Entity: @MainActor CustomDebugStringConvertible {
    public var debugDescription: String {
        "▿ '\(name)' : \(type(of: self)), children: \(childEntities.count)"
    }
}

// MARK: - Components

extension Entity {
    @preconcurrency @MainActor public struct ComponentSet {
        public let entity: Entity

        public subscript<T: Component>(componentType: T.Type) -> T? {
            get {
                if T.self == Transform.self { return entity.localTransform as! T? }
                if T.self == ModelComponent.self { return entity.modelComponent as! T? }
                if T.self == OpacityComponent.self { return entity.opacityComponent as! T? }
                if T.self == SkeletalPosesComponent.self { return entity.heldPoses as! T? }
                return entity.otherComponents[ObjectIdentifier(T.self)] as! T?
            }
            nonmutating set {
                if let newValue { set(newValue) } else { remove(T.self) }
            }
        }

        @_disfavoredOverload public subscript(componentType: any Component.Type) -> (any Component)? {
            get {
                if componentType == Transform.self { return entity.localTransform }
                if componentType == ModelComponent.self { return entity.modelComponent }
                if componentType == OpacityComponent.self { return entity.opacityComponent }
                if componentType == SkeletalPosesComponent.self { return entity.heldPoses }
                return entity.otherComponents[ObjectIdentifier(componentType)]
            }
            nonmutating set {
                if let newValue { set(newValue) } else { remove(componentType) }
            }
        }

        public func set<T: Component>(_ component: T) {
            if let transform = component as? Transform {
                entity.transform = transform
            } else if let model = component as? ModelComponent {
                entity.modelComponent = model
            } else if let opacity = component as? OpacityComponent {
                entity.opacityComponent = OpacityComponent(opacity: Swift.min(Swift.max(opacity.opacity, 0), 1))
            } else if let poses = component as? SkeletalPosesComponent {
                entity.take(poses)
            } else {
                // Its own type, not `T`, which is `any Component` for one out
                // of an array.
                entity.otherComponents[ObjectIdentifier(type(of: component as any Component))] = component
            }
        }

        public func set(_ components: [any Component]) {
            for component in components { set(component) }
        }

        public func has(_ componentType: any Component.Type) -> Bool { self[componentType] != nil }

        public func remove(_ componentType: any Component.Type) {
            if componentType == Transform.self {
                entity.localTransform = nil
            } else if componentType == ModelComponent.self {
                entity.modelComponent = nil
            } else if componentType == OpacityComponent.self {
                entity.opacityComponent = nil
            } else if componentType == SkeletalPosesComponent.self {
                entity.leavePose()
            } else {
                entity.otherComponents[ObjectIdentifier(componentType)] = nil
            }
        }

        public func removeAll() {
            entity.leavePose()
            entity.localTransform = nil
            entity.modelComponent = nil
            entity.opacityComponent = nil
            entity.otherComponents = [:]
        }

        public var count: Int { all.count }
        public var isEmpty: Bool { all.isEmpty }

        fileprivate var all: [any Component] {
            entity.fetchPoses()
            var all: [any Component] = []
            if let transform = entity.localTransform { all.append(transform) }
            if let model = entity.modelComponent { all.append(model) }
            if let opacity = entity.opacityComponent { all.append(opacity) }
            all.append(contentsOf: entity.otherComponents.values)
            return all
        }
    }
}

extension Entity.ComponentSet: @MainActor Sequence {
    public func makeIterator() -> IndexingIterator<[any Component]> { all.makeIterator() }
}

// MARK: - Hierarchy

@preconcurrency @MainActor public protocol HasHierarchy: Entity {}

extension HasHierarchy {
    public var parent: Entity? { parentEntity }

    public var children: Entity.ChildCollection {
        get { Entity.ChildCollection(entity: self) }
        set {
            guard newValue.entity !== self else { return }
            Entity.ChildCollection(entity: self).replaceAll(Array(newValue))
        }
    }

    public func setParent(_ parent: Entity?, preservingWorldTransform: Bool = false) {
        if let parent {
            parent.addChild(self, preservingWorldTransform: preservingWorldTransform)
        } else {
            removeFromParent(preservingWorldTransform: preservingWorldTransform)
        }
    }

    public func addChild(_ entity: Entity, preservingWorldTransform: Bool = false) {
        insertChild(entity, at: childEntities.count, preservingWorldTransform: preservingWorldTransform)
    }

    public func removeChild(_ entity: Entity, preservingWorldTransform: Bool = false) {
        guard entity.parentEntity === self else { return }
        entity.removeFromParent(preservingWorldTransform: preservingWorldTransform)
    }

    public func removeFromParent(preservingWorldTransform: Bool = false) {
        // A renderer's root comes out of the renderer, as on Apple.
        guard parentEntity != nil || renderer != nil else { return }
        let world = preservingWorldTransform ? transformMatrix(relativeTo: nil) : nil
        let (parent, holder) = (parentEntity, renderer)
        var hasLeft = false
        betweenScenes(to: nil) {
            // Who heard of its clips may have put it somewhere else.
            guard parentEntity === parent, renderer === holder else { return }
            leaveHierarchy()
            hasLeft = true
        }
        if hasLeft, let world { transform = Transform(matrix: world) }
    }

    /// Runs what takes it, and all under it, to a place in this renderer, or
    /// in none. As on Apple, whoever listens hears of its clips' end while it
    /// is where it was.
    func betweenScenes(to next: RealityRenderer?, _ change: () -> Void) {
        guard AnimationPlayer.isAnyPlaying else { return change() }
        let before = root.renderer
        guard next !== before else { return change() }
        let gone = before.map { AnimationPlayer.leave([self], $0) } ?? []
        change()
        AnimationPlayer.settle(self, gone, from: before)
    }

    /// Out of the parent or the renderer that has it, on its way to another.
    func leaveHierarchy() {
        if let parent = parentEntity {
            // Cleared first: the array may hold the last reference to it.
            parentEntity = nil
            parent.childEntities.removeAll { $0 === self }
        }
        renderer?.take(self)
    }

    private func isUnder(_ entity: Entity) -> Bool {
        var above: Entity? = self
        while let each = above {
            if each === entity { return true }
            above = each.parentEntity
        }
        return false
    }

    fileprivate func insertChild(_ entity: Entity, at index: Int, preservingWorldTransform: Bool) {
        precondition(!isUnder(entity), "an entity can't be its own descendant")
        // One that is here already keeps its place.
        guard entity.parentEntity !== self else { return }
        // Set first, as on Apple: who hears of its clips finds it so.
        if preservingWorldTransform { entity.transform = Transform(matrix: transformMatrix(relativeTo: nil).inverse * entity.transformMatrix(relativeTo: nil)) }
        entity.betweenScenes(to: root.renderer) {
            // Who heard of its clips may have put this under it.
            guard !isUnder(entity) else { return }
            entity.leaveHierarchy()
            childEntities.insert(entity, at: min(index, childEntities.count))
            entity.parentEntity = self
        }
    }
}

/// An ordered set of entities.
public protocol EntityCollection: Collection where Element == Entity, Index == Int {
    mutating func append(_ entity: Entity)
    mutating func append<S>(contentsOf sequence: S) where S: Sequence, S.Element: Entity
    mutating func insert(_ entity: Entity, beforeIndex index: Int)
    mutating func insert<S>(contentsOf sequence: S, beforeIndex index: Int) where S: Sequence, S.Element: Entity
    mutating func remove(_ entity: Entity)
    mutating func remove(at index: Int)
    mutating func removeAll()
    mutating func removeAll(where shouldBeRemoved: (Entity) throws -> Bool) rethrows
    mutating func replaceAll<S>(_ entities: S) where S: Sequence, S.Element: Entity
}

extension EntityCollection {
    public mutating func append(_ entity: Entity) { append(contentsOf: CollectionOfOne(entity)) }
    public mutating func append<S>(contentsOf sequence: S) where S: Sequence, S.Element: Entity { insert(contentsOf: sequence, beforeIndex: endIndex) }
    public mutating func insert(_ entity: Entity, beforeIndex index: Int) { insert(contentsOf: CollectionOfOne(entity), beforeIndex: index) }

    public mutating func remove(_ entity: Entity) {
        if let index = firstIndex(where: { $0 === entity }) { remove(at: index) }
    }

    public mutating func removeAll() {
        for index in indices.reversed() { remove(at: index) }
    }

    public mutating func removeAll(where shouldBeRemoved: (Entity) throws -> Bool) rethrows {
        // Those who hear that its clips have ended may remove others.
        for entity in try filter(shouldBeRemoved).reversed() { remove(entity) }
    }

    public mutating func replaceAll<S>(_ entities: S) where S: Sequence, S.Element: Entity {
        let entities = Array(entities)
        removeAll()
        append(contentsOf: entities)
    }
}

extension Entity {
    /// An entity's children. A view of the entity: changing it changes the
    /// entity.
    @preconcurrency @MainActor public struct ChildCollection: @MainActor EntityCollection {
        let entity: Entity

        public var startIndex: Int { 0 }
        public var endIndex: Int { entity.childEntities.count }
        public func index(after i: Int) -> Int { i + 1 }

        public subscript(index: Int) -> Entity {
            get { entity.childEntities[index] }
            nonmutating set {
                remove(at: index)
                entity.insertChild(newValue, at: index, preservingWorldTransform: false)
            }
        }

        public func append(_ child: Entity, preservingWorldTransform: Bool = false) {
            entity.addChild(child, preservingWorldTransform: preservingWorldTransform)
        }

        public func append<S>(contentsOf sequence: S, preservingWorldTransforms: Bool = false) where S: Sequence, S.Element: Entity {
            for child in Array(sequence) { append(child, preservingWorldTransform: preservingWorldTransforms) }
        }

        public func insert<S>(contentsOf sequence: S, beforeIndex index: Int) where S: Sequence, S.Element: Entity {
            for (offset, child) in Array(sequence).enumerated() { entity.insertChild(child, at: index + offset, preservingWorldTransform: false) }
        }

        public func remove(_ child: Entity, preservingWorldTransform: Bool = false) {
            entity.removeChild(child, preservingWorldTransform: preservingWorldTransform)
        }

        public func remove(at index: Int, preservingWorldTransform: Bool = false) {
            entity.childEntities[index].removeFromParent(preservingWorldTransform: preservingWorldTransform)
        }

        public func removeAll(keepCapacity: Bool = false, preservingWorldTransforms: Bool = false) {
            // Twice, as who hears of one's clips may put another back.
            for _ in 0..<2 where !entity.childEntities.isEmpty {
                for child in entity.childEntities { entity.removeChild(child, preservingWorldTransform: preservingWorldTransforms) }
            }
        }

        public func replaceAll<S>(_ children: S, preservingWorldTransforms: Bool = false) where S: Sequence, S.Element: Entity {
            let children = Array(children)
            removeAll(preservingWorldTransforms: preservingWorldTransforms)
            append(contentsOf: children, preservingWorldTransforms: preservingWorldTransforms)
        }

        // `EntityCollection`'s spellings, without the flags.
        public func append(_ entity: Entity) { append(entity, preservingWorldTransform: false) }
        public func append<S>(contentsOf sequence: S) where S: Sequence, S.Element: Entity { append(contentsOf: sequence, preservingWorldTransforms: false) }
        public func insert(_ entity: Entity, beforeIndex index: Int) { insert(contentsOf: CollectionOfOne(entity), beforeIndex: index) }
        public func remove(_ entity: Entity) { remove(entity, preservingWorldTransform: false) }
        public func remove(at index: Int) { remove(at: index, preservingWorldTransform: false) }
        public func removeAll() { removeAll(preservingWorldTransforms: false) }
        public func replaceAll<S>(_ entities: S) where S: Sequence, S.Element: Entity { replaceAll(entities, preservingWorldTransforms: false) }
    }
}
#endif
