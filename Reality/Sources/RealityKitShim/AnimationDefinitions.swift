#if SPRITEKIT_SHIM
import Foundation
import SpriteKitShim

/// What a clip can hold a value of at each of its frames.
public protocol AnimatableData {}

extension Transform: AnimatableData {}
extension JointTransforms: AnimatableData {}
extension Float: AnimatableData {}

/// What of an entity a clip moves.
public enum BindTarget: Equatable, Sendable {
    /// Nothing: what a clip has that was given no target. It plays, and moves
    /// nothing.
    case `internal`(InternalBindPath)
    case transform
    /// The first skeleton's joints.
    case jointTransforms
    /// Its `OpacityComponent`, which it gets if it has none.
    case opacity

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

    var times: ClipTiming {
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

/// From one value to another. Without a `from` it begins `by` before its `to`,
/// or without both of those at what is beneath it, wherever that is by then.
/// Without a `to` it ends `by` further on than it
/// began, or with neither of them at what is beneath it. With no value at all
/// it ends at none (`Transform.identity`).
public struct FromToByAnimation<Value: AnimatableData>: AnimationDefinition {
    public var name: String
    public var blendLayer: Int32
    public var bindTarget: BindTarget
    public var fillMode: AnimationFillMode
    /// Whether it is a change to what is beneath it, rather than instead.
    public var isAdditive: Bool
    public var timing: AnimationTimingFunction
    public var trimStart: TimeInterval?
    public var trimEnd: TimeInterval?
    public var trimDuration: TimeInterval?
    public var offset: TimeInterval
    public var delay: TimeInterval
    public var speed: Float
    public var repeatMode: AnimationRepeatMode
    public var duration: TimeInterval
    var from: Value?, to: Value?, by: Value?
    /// Of joints only.
    var joints: [String] = []
    var parts = AnimatedParts.all

    public init(
        name: String = "", from: Value? = nil, to: Value? = nil, by: Value? = nil, duration: TimeInterval = 1.0, timing: AnimationTimingFunction = .linear,
        isAdditive: Bool = false, bindTarget: BindTarget? = nil, blendLayer: Int32 = 0, repeatMode: AnimationRepeatMode = .none, fillMode: AnimationFillMode = [],
        trimStart: TimeInterval? = nil, trimEnd: TimeInterval? = nil, trimDuration: TimeInterval? = nil,
        offset: TimeInterval = 0, delay: TimeInterval = 0, speed: Float = 1.0
    ) {
        self.name = name
        (self.from, self.to, self.by) = (from, to, by)
        self.duration = duration
        self.timing = timing
        self.isAdditive = isAdditive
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
}

extension FromToByAnimation where Value == Transform {
    public var fromValue: Transform? { get { from } set { from = newValue } }
    public var toValue: Transform? { get { to } set { to = newValue } }
    public var byValue: Transform? { get { by } set { by = newValue } }
}

extension FromToByAnimation where Value == Float {
    public var fromValue: Float? { get { from } set { from = newValue } }
    public var toValue: Float? { get { to } set { to = newValue } }
    public var byValue: Float? { get { by } set { by = newValue } }
}

extension FromToByAnimation where Value == JointTransforms {
    /// Each value has a transform for each of `jointNames`, in their order.
    public init(
        jointNames: [String], name: String = "", isScaleAnimated: Bool = true, isRotationAnimated: Bool = true, isTranslationAnimated: Bool = true,
        from: Value? = nil, to: Value? = nil, by: Value? = nil, duration: TimeInterval = 1.0, timing: AnimationTimingFunction = .linear,
        isAdditive: Bool = false, bindTarget: BindTarget? = nil, blendLayer: Int32 = 0, repeatMode: AnimationRepeatMode = .none, fillMode: AnimationFillMode = [],
        trimStart: TimeInterval? = nil, trimEnd: TimeInterval? = nil, trimDuration: TimeInterval? = nil,
        offset: TimeInterval = 0, delay: TimeInterval = 0, speed: Float = 1.0
    ) {
        self.init(
            name: name, from: from, to: to, by: by, duration: duration, timing: timing, isAdditive: isAdditive, bindTarget: bindTarget, blendLayer: blendLayer,
            repeatMode: repeatMode, fillMode: fillMode, trimStart: trimStart, trimEnd: trimEnd, trimDuration: trimDuration, offset: offset, delay: delay, speed: speed
        )
        joints = jointNames
        (self.isScaleAnimated, self.isRotationAnimated, self.isTranslationAnimated) = (isScaleAnimated, isRotationAnimated, isTranslationAnimated)
    }

    public var jointNames: [String] { get { joints } set { joints = newValue } }
    public var fromValue: JointTransforms? { get { from } set { from = newValue } }
    public var toValue: JointTransforms? { get { to } set { to = newValue } }
    public var byValue: JointTransforms? { get { by } set { by = newValue } }
    public var isScaleAnimated: Bool { get { parts.contains(.scale) } set { parts.set(.scale, newValue) } }
    public var isRotationAnimated: Bool { get { parts.contains(.rotation) } set { parts.set(.rotation, newValue) } }
    public var isTranslationAnimated: Bool { get { parts.contains(.translation) } set { parts.set(.translation, newValue) } }
}

/// How far along a movement is as its time goes by.
public struct AnimationTimingFunction: Hashable, Sendable {
    private var first: SIMD2<Float>, second: SIMD2<Float>

    /// Off quickly, and slowly in.
    public static var `default`: AnimationTimingFunction { cubicBezier(controlPoint1: SIMD2(0.25, 0.1), controlPoint2: SIMD2(0.25, 1)) }
    public static var linear: AnimationTimingFunction { cubicBezier(controlPoint1: SIMD2(0, 0), controlPoint2: SIMD2(1, 1)) }
    public static var easeIn: AnimationTimingFunction { cubicBezier(controlPoint1: SIMD2(0.42, 0), controlPoint2: SIMD2(1, 1)) }
    public static var easeOut: AnimationTimingFunction { cubicBezier(controlPoint1: SIMD2(0, 0), controlPoint2: SIMD2(0.58, 1)) }
    public static var easeInOut: AnimationTimingFunction { cubicBezier(controlPoint1: SIMD2(0.42, 0), controlPoint2: SIMD2(0.58, 1)) }

    /// A curve from (0, 0) to (1, 1) that leaves towards one point and comes
    /// in from another.
    public static func cubicBezier(controlPoint1: SIMD2<Float>, controlPoint2: SIMD2<Float>) -> AnimationTimingFunction { AnimationTimingFunction(first: controlPoint1, second: controlPoint2) }

    /// The curve's height at `x`, both from 0 to 1.
    func callAsFunction(_ x: Float) -> Float {
        guard x > 0 else { return 0 }
        guard x < 1 else { return 1 }
        if first == SIMD2(0, 0), second == SIMD2(1, 1) { return x }
        func at(_ t: Float, _ a: Float, _ b: Float) -> Float { ((1 + 3 * (a - b)) * t + 3 * (b - 2 * a)) * t * t + 3 * a * t }
        var low: Float = 0, high: Float = 1
        for _ in 0..<24 {
            let middle = (low + high) / 2
            if at(middle, first.x, second.x) < x { low = middle } else { high = middle }
        }
        return at((low + high) / 2, first.y, second.y)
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

    public var duration: TimeInterval { source.map { times.givenDuration(of: $0.times.givenDuration(of: $0.duration)) } ?? 0 }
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

    public var duration: TimeInterval { group.map { $0.times.givenDuration(of: $0.duration) }.max() ?? 0 }
}
#endif
