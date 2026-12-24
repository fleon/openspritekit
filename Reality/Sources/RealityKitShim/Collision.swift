#if SPRITEKIT_SHIM
import Foundation
import SpriteKitShim

/// Which of up to 32 groups a thing is in.
public struct CollisionGroup: OptionSet, Hashable, Sendable {
    public let rawValue: UInt32
    public init(rawValue: UInt32) { self.rawValue = rawValue }

    public static let `default` = CollisionGroup(rawValue: 1)
    public static let sceneUnderstanding = CollisionGroup(rawValue: 1 << 31)
    public static let all = CollisionGroup(rawValue: .max)
}

/// The groups a thing is in, and those it meets.
public struct CollisionFilter: Equatable, Sendable {
    public var group: CollisionGroup
    public var mask: CollisionGroup

    public init(group: CollisionGroup, mask: CollisionGroup) {
        self.group = group
        self.mask = mask
    }

    public static let `default` = CollisionFilter(group: .default, mask: .all)
    public static let sensor = CollisionFilter(group: .all, mask: .all)
}

/// The shapes a ray finds an entity by. Nothing collides off Apple: the mode
/// and the options are only kept.
public struct CollisionComponent: Component, Equatable {
    public enum Mode: Hashable, Sendable {
        case `default`
        case trigger
        case colliding
    }

    public struct CollisionOptions: OptionSet, Sendable {
        public let rawValue: UInt
        public init(rawValue: UInt) { self.rawValue = rawValue }

        public static let none: CollisionOptions = []
        public static let `static` = CollisionOptions(rawValue: 1)
        public static let fullContactInformation = CollisionOptions(rawValue: 2)
    }

    public var shapes: [ShapeResource]
    public var mode: Mode
    public var filter: CollisionFilter
    public var collisionOptions: CollisionOptions

    public init(shapes: [ShapeResource], mode: Mode = .default, filter: CollisionFilter = .default) {
        self.init(shapes: shapes, mode: mode, collisionOptions: .none, filter: filter)
    }

    public init(shapes: [ShapeResource], isStatic: Bool, filter: CollisionFilter = .default) {
        self.init(shapes: shapes, collisionOptions: isStatic ? .static : .none, filter: filter)
    }

    public init(shapes: [ShapeResource], mode: Mode = .default, collisionOptions: CollisionOptions, filter: CollisionFilter = .default) {
        self.shapes = shapes
        self.mode = mode
        self.filter = filter
        self.collisionOptions = collisionOptions
    }

    public var isStatic: Bool {
        get { collisionOptions.contains(.static) }
        set { if newValue { collisionOptions.insert(.static) } else { collisionOptions.remove(.static) } }
    }
}

/// Marks what a player can touch. Off Apple nothing reads it but the game.
public struct InputTargetComponent: Component, Equatable {
    public struct InputType: OptionSet, Sendable {
        public let rawValue: UInt32
        public init(rawValue: UInt32) { self.rawValue = rawValue }

        public static let direct = InputType(rawValue: 1)
        public static let indirect = InputType(rawValue: 2)
        public static let all: InputType = [.direct, .indirect]
    }

    public var isEnabled: Bool
    public var allowedInputTypes: InputType

    public init(allowedInputTypes: InputType = .all) {
        isEnabled = true
        self.allowedInputTypes = allowedInputTypes
    }
}

@preconcurrency @MainActor public protocol HasCollision: HasTransform {}

extension HasCollision {
    public var collision: CollisionComponent? {
        get { components[CollisionComponent.self] }
        set { components[CollisionComponent.self] = newValue }
    }
}

extension Entity {
    /// Gives it, and all under it, the box round each one's own model. What
    /// has a collision component already keeps it, even one without shapes.
    public func generateCollisionShapes(recursive: Bool) { generateCollisionShapes(recursive: recursive, static: false) }

    public func generateCollisionShapes(recursive: Bool, static isStatic: Bool) {
        if modelComponent != nil, !components.has(CollisionComponent.self) {
            let bounds = visualBounds(recursive: false, relativeTo: self)
            if !bounds.isEmpty { components.set(CollisionComponent(shapes: [.generateBox(size: bounds.extents).offsetBy(translation: bounds.center)], isStatic: isStatic)) }
        }
        guard recursive else { return }
        for child in childEntities { child.generateCollisionShapes(recursive: true, static: isStatic) }
    }
}
#endif
