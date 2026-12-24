#if SPRITEKIT_SHIM
import Foundation
import SpriteKitShim

/// What a clip can hold a value of at each of its frames.
public protocol AnimatableData {}

extension Transform: AnimatableData {}
extension JointTransforms: AnimatableData {}

/// What of an entity a clip moves.
public enum BindTarget: Equatable, Sendable {
    /// Nothing: what a clip has that was given no target. It plays, and moves
    /// nothing.
    case `internal`(InternalBindPath)
    case transform
    /// The first skeleton's joints.
    case jointTransforms

    static let nothing = BindTarget.internal(InternalBindPath())
}

public struct InternalBindPath: Equatable, Sendable {}

/// How to get from one frame to the next.
public enum TweenMode: Hashable, Sendable {
    case hold
    case linear
}

public enum AnimationRepeatMode: Hashable, Sendable {
    case none
    case `repeat`
    /// Drawn as `repeat` is, as Apple's is.
    case cumulative
    case autoReverse
}

public struct AnimationFillMode: OptionSet, Sendable {
    public let rawValue: Int8
    public init(rawValue: Int8) { self.rawValue = rawValue }

    public static let none = AnimationFillMode([])
    /// Its last value stays, and it goes on playing until something stops it.
    public static let forwards = AnimationFillMode(rawValue: 1)
    public static let backwards = AnimationFillMode(rawValue: 2)
    public static let both: AnimationFillMode = [.forwards, .backwards]
}

public protocol AnimationDefinition {
    var name: String { get set }
    var blendLayer: Int32 { get set }
    var fillMode: AnimationFillMode { get set }
    var bindTarget: BindTarget { get set }
    var trimStart: TimeInterval? { get set }
    var trimEnd: TimeInterval? { get set }
    var trimDuration: TimeInterval? { get set }
    var offset: TimeInterval { get set }
    var delay: TimeInterval { get set }
    var speed: Float { get set }
    var repeatMode: AnimationRepeatMode { get set }
    /// Once through, before it is trimmed, repeated, sped up or delayed.
    var duration: TimeInterval { get }
}

extension AnimationDefinition {
    public func trimmed(start: TimeInterval? = nil, end: TimeInterval? = nil, duration: TimeInterval? = nil) -> Self {
        var new = self
        (new.trimStart, new.trimEnd, new.trimDuration) = (start, end, duration)
        return new
    }

    public func repeated(count: TimeInterval) -> Self {
        var new = self
        new.repeatMode = .repeat
        new.trimDuration = duration * count
        return new
    }

    public func repeated(count: Int) -> Self { repeated(count: TimeInterval(count)) }
    public func repeatingForever() -> Self { repeated(count: TimeInterval.infinity) }

    var timing: ClipTiming {
        ClipTiming(trimStart: trimStart, trimEnd: trimEnd, trimDuration: trimDuration, offset: offset, delay: delay, speed: speed, repeatMode: repeatMode)
    }
}

/// A value for each frame, evenly spaced. It lasts a frame longer than the way
/// from the first to the last: the last is held for its own.
public struct SampledAnimation<Value: AnimatableData>: AnimationDefinition {
    public var name: String
    public var blendLayer: Int32
    public var bindTarget: BindTarget
    public var fillMode: AnimationFillMode
    /// Whether it is a change to what is beneath it, rather than instead.
    public var additive: Bool
    public var trimStart: TimeInterval?
    public var trimEnd: TimeInterval?
    public var trimDuration: TimeInterval?
    public var offset: TimeInterval
    public var delay: TimeInterval
    public var speed: Float
    public var repeatMode: AnimationRepeatMode
    public var tweenMode: TweenMode
    public var frameInterval: Float { didSet { fitEnd() } }
    /// Until then it holds its first frame.
    public var start: TimeInterval = 0
    /// From then on it has its last.
    public var end: TimeInterval = 0
    public var duration: TimeInterval {
        get { end }
        set { end = newValue }
    }

    public var frames: [Value] { didSet { fitEnd() } }
    /// Of joints only.
    var joints: [String] = []
    var parts = AnimatedParts.all

    public init(
        frames: [Value], name: String = "", tweenMode: TweenMode = .linear, frameInterval: Float = 1.0 / 30.0, isAdditive: Bool = false,
        bindTarget: BindTarget? = nil, blendLayer: Int32 = 0, repeatMode: AnimationRepeatMode = .none, fillMode: AnimationFillMode = [],
        trimStart: TimeInterval? = nil, trimEnd: TimeInterval? = nil, trimDuration: TimeInterval? = nil,
        offset: TimeInterval = 0, delay: TimeInterval = 0, speed: Float = 1
    ) {
        self.frames = frames
        self.name = name
        self.tweenMode = tweenMode
        self.frameInterval = frameInterval
        additive = isAdditive
        self.bindTarget = bindTarget ?? .nothing
        self.blendLayer = blendLayer
        self.repeatMode = repeatMode
        self.fillMode = fillMode
        self.trimStart = trimStart
        self.trimEnd = trimEnd
        self.trimDuration = trimDuration
        self.offset = offset
        self.delay = delay
        self.speed = speed
        fitEnd()
    }

    private mutating func fitEnd() { end = TimeInterval(Float(frames.count) * frameInterval) }
}

/// What of each joint a clip moves.
struct AnimatedParts: OptionSet {
    let rawValue: UInt8
    static let scale = AnimatedParts(rawValue: 1)
    static let rotation = AnimatedParts(rawValue: 2)
    static let translation = AnimatedParts(rawValue: 4)
    static let all: AnimatedParts = [.scale, .rotation, .translation]
}

extension SampledAnimation where Value == JointTransforms {
    /// Each frame has a transform for each of `jointNames`, in their order. A
    /// skeleton's joints that aren't named stay as they are, and names it
    /// hasn't are ignored.
    public init(
        jointNames: [String], frames: [Value], name: String = "", tweenMode: TweenMode = .linear, frameInterval: Float = 1.0 / 30.0, isAdditive: Bool = false,
        isScaleAnimated: Bool = true, isRotationAnimated: Bool = true, isTranslationAnimated: Bool = true,
        bindTarget: BindTarget? = nil, blendLayer: Int32 = 0, repeatMode: AnimationRepeatMode = .none, fillMode: AnimationFillMode = [],
        trimStart: TimeInterval? = nil, trimEnd: TimeInterval? = nil, trimDuration: TimeInterval? = nil,
        offset: TimeInterval = 0, delay: TimeInterval = 0, speed: Float = 1
    ) {
        self.init(
            frames: frames, name: name, tweenMode: tweenMode, frameInterval: frameInterval, isAdditive: isAdditive,
            bindTarget: bindTarget, blendLayer: blendLayer, repeatMode: repeatMode, fillMode: fillMode,
            trimStart: trimStart, trimEnd: trimEnd, trimDuration: trimDuration, offset: offset, delay: delay, speed: speed
        )
        joints = jointNames
        (self.isScaleAnimated, self.isRotationAnimated, self.isTranslationAnimated) = (isScaleAnimated, isRotationAnimated, isTranslationAnimated)
    }

    public var jointNames: [String] {
        get { joints }
        set { joints = newValue }
    }

    public var isScaleAnimated: Bool {
        get { parts.contains(.scale) }
        set { parts.set(.scale, newValue) }
    }

    public var isRotationAnimated: Bool {
        get { parts.contains(.rotation) }
        set { parts.set(.rotation, newValue) }
    }

    public var isTranslationAnimated: Bool {
        get { parts.contains(.translation) }
        set { parts.set(.translation, newValue) }
    }
}

extension AnimatedParts {
    fileprivate mutating func set(_ part: AnimatedParts, _ isOn: Bool) {
        if isOn { insert(part) } else { remove(part) }
    }
}

/// Another clip, timed its own way.
public struct AnimationView: AnimationDefinition {
    public var source: (any AnimationDefinition)?
    public var name: String
    public var blendLayer: Int32
    /// Kept, and changes nothing: what moves is up to the source.
    public var bindTarget: BindTarget
    public var fillMode: AnimationFillMode
    public var trimStart: TimeInterval?
    public var trimEnd: TimeInterval?
    public var trimDuration: TimeInterval?
    public var offset: TimeInterval
    public var delay: TimeInterval
    public var speed: Float
    public var repeatMode: AnimationRepeatMode

    public init(
        source: any AnimationDefinition, name: String = "", bindTarget: BindTarget? = nil, blendLayer: Int32 = 0,
        repeatMode: AnimationRepeatMode = .none, fillMode: AnimationFillMode = [],
        trimStart: TimeInterval? = nil, trimEnd: TimeInterval? = nil, trimDuration: TimeInterval? = nil,
        offset: TimeInterval = 0, delay: TimeInterval = 0, speed: Float = 1
    ) {
        self.source = source
        self.name = name
        self.bindTarget = bindTarget ?? .nothing
        self.blendLayer = blendLayer
        self.repeatMode = repeatMode
        self.fillMode = fillMode
        self.trimStart = trimStart
        self.trimEnd = trimEnd
        self.trimDuration = trimDuration
        self.offset = offset
        self.delay = delay
        self.speed = speed
    }

    public var duration: TimeInterval { source.map { timing.givenDuration(of: $0.timing.givenDuration(of: $0.duration)) } ?? 0 }
}

/// Clips that start together. Of two that move the same thing, the later one
/// is seen.
public struct AnimationGroup: AnimationDefinition {
    public var group: [any AnimationDefinition]
    public var name: String
    public var blendLayer: Int32 = 0
    /// Kept, and changes nothing: what moves is up to each.
    public var bindTarget = BindTarget.nothing
    public var fillMode: AnimationFillMode
    public var trimStart: TimeInterval?
    public var trimEnd: TimeInterval?
    public var trimDuration: TimeInterval?
    public var offset: TimeInterval
    public var delay: TimeInterval
    public var speed: Float
    public var repeatMode: AnimationRepeatMode

    public init(
        group: [any AnimationDefinition], name: String = "", repeatMode: AnimationRepeatMode = .none, fillMode: AnimationFillMode = [],
        trimStart: TimeInterval? = nil, trimEnd: TimeInterval? = nil, trimDuration: TimeInterval? = nil,
        offset: TimeInterval = 0, delay: TimeInterval = 0, speed: Float = 1
    ) {
        self.group = group
        self.name = name
        self.repeatMode = repeatMode
        self.fillMode = fillMode
        self.trimStart = trimStart
        self.trimEnd = trimEnd
        self.trimDuration = trimDuration
        self.offset = offset
        self.delay = delay
        self.speed = speed
    }

    public var duration: TimeInterval { group.map { $0.timing.givenDuration(of: $0.duration) }.max() ?? 0 }
}
#endif
