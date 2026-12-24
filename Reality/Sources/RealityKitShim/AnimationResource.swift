#if SPRITEKIT_SHIM
import Foundation
import SpriteKitShim

/// A clip, ready to be played on any number of entities.
@preconcurrency @MainActor public class AnimationResource: Resource {
    public final let name: String?
    public let definition: any AnimationDefinition
    let clip: Clip

    private init(_ definition: any AnimationDefinition) throws {
        self.definition = definition
        name = definition.name
        clip = try Clip.lay(out: definition)
    }

    /// Throws for a clip with no frames.
    public static func generate(with definition: any AnimationDefinition) throws -> AnimationResource { try AnimationResource(definition) }

    /// They start together. Of two that move the same thing, the later one is
    /// seen.
    public static func group(with resources: [AnimationResource]) throws -> AnimationResource {
        try AnimationResource(AnimationGroup(group: resources.map(\.definition)))
    }

    /// One after the other.
    public static func sequence(with resources: [AnimationResource]) throws -> AnimationResource {
        guard !resources.isEmpty else { throw AnimationError.invalidDefinition("a sequence of no clips") }
        var start: TimeInterval = 0
        var group = AnimationGroup(group: resources.map { each in
            defer { start += each.clip.givenDuration }
            return start == 0 ? each.definition : AnimationView(source: each.definition, fillMode: each.clip.fill, delay: start)
        })
        group.fillMode = (resources.last?.clip.fill ?? []).intersection(.forwards).union(resources[0].clip.fill.intersection(.backwards))
        return try AnimationResource(group)
    }

    /// Over and over, for as long as this from when it starts.
    public func `repeat`(duration: TimeInterval = .infinity) -> AnimationResource {
        var view = AnimationView(source: definition, name: name ?? "", repeatMode: .repeat)
        view.trimDuration = duration
        return AnimationResource(view, clip: Clip(view, of: clip))
    }

    public func `repeat`(count: Int) -> AnimationResource { self.repeat(duration: clip.givenDuration * TimeInterval(count)) }

    private init(_ definition: any AnimationDefinition, clip: Clip) {
        self.definition = definition
        name = definition.name
        self.clip = clip
    }
}

enum AnimationError: Error {
    case invalidDefinition(String)
}

/// How what a clip has is laid out in time.
struct ClipTiming {
    /// The part of the source that is played.
    let first: TimeInterval
    let last: TimeInterval?
    /// Nil for one of no time, too: Apple's plays it as if there was none.
    let trimDuration: TimeInterval?
    /// Whether it says that it lasts no time all the same.
    private let isNoTime: Bool
    let offset: TimeInterval
    let delay: TimeInterval
    let speed: TimeInterval
    let repeatMode: AnimationRepeatMode

    init(trimStart: TimeInterval?, trimEnd: TimeInterval?, trimDuration: TimeInterval?, offset: TimeInterval, delay: TimeInterval, speed: Float, repeatMode: AnimationRepeatMode) {
        first = trimStart ?? 0
        last = trimEnd
        isNoTime = trimDuration.map { $0 == 0 || $0.isNaN } ?? false
        self.trimDuration = isNoTime ? nil : trimDuration
        self.offset = offset
        self.delay = delay
        self.speed = TimeInterval(speed)
        self.repeatMode = repeatMode
    }

    /// Whether it changes nothing.
    var isPlain: Bool { first == 0 && last == nil && trimDuration == nil && !isNoTime && offset == 0 && delay == 0 && speed == 1 && repeatMode == .none }

    private func period(of source: TimeInterval) -> TimeInterval { min(trimDuration ?? .infinity, (last ?? source) - first) }

    func duration(of source: TimeInterval) -> TimeInterval {
        delay + (trimDuration ?? (repeatMode == .none ? period(of: source) : .infinity)) / abs(speed)
    }

    func givenDuration(of source: TimeInterval) -> TimeInterval { isNoTime ? delay : duration(of: source) }

    /// When in the source it is at `time`. Nil when it isn't anywhere.
    func place(at time: TimeInterval, of source: TimeInterval, isFilledBefore: Bool, isTurned: Bool = false) -> TimeInterval? {
        let speed = isTurned ? -speed : speed
        let since = isFilledBefore ? max(0, time - delay) : time - delay, period = period(of: source)
        let end = last ?? source, gone = since * abs(speed)
        guard since >= 0, period >= 0, gone.isFinite else { return nil }
        // Of no time, it is at its start.
        guard period > 0 else { return first }
        if repeatMode == .none {
            if speed >= 0 { return first + max(offset, min(max(min(gone, period) + offset, 0), period)) }
            // Backwards, Apple's stops short by the offset, or waits at the
            // start for as long as one below 0.
            if offset <= 0 { return first + max(0, min(period - gone, period + offset)) }
            return min(max(first + offset, min(first + offset + (trimDuration ?? .infinity), end) - gone), end)
        }
        var at = gone + offset, isBackwards = speed < 0
        if period.isFinite {
            let turns = (at / period).rounded(.down)
            at -= turns * period
            if repeatMode == .autoReverse, turns.truncatingRemainder(dividingBy: 2) != 0 { isBackwards.toggle() }
        }
        // Backwards from the end of the clip, however short its turns are.
        return isBackwards ? end - at : first + at
    }

    /// How many times it has been through, whatever its offset.
    func turns(by time: TimeInterval, of source: TimeInterval) -> TimeInterval {
        guard period(of: source) > 0 else { return 0 }
        let turns = (max(0, time - delay) * abs(speed) / period(of: source)).rounded(.down)
        return repeatMode == .none ? min(turns, 1) : turns
    }
}

/// A definition, laid out to be read quickly.
final class Clip {
    enum Content {
        case transforms(Frames)
        case joints(Frames, names: [String], parts: AnimatedParts)
        /// Each value in a transform's x (`Transform.init(_:)`), for one way of
        /// mixing them all.
        case opacities(Frames)
        case nothing
        case view(Clip)
        case group([Clip])
    }

    let content: Content
    let timing: ClipTiming?
    let layer: Int
    /// What it shows before and after, itself.
    let fill: AnimationFillMode
    /// Whether it goes on when it is through.
    let isFilled: Bool
    /// Whether it has its first values while it is delayed.
    private let isFilledBefore: Bool
    /// Whether what it lays out in time does.
    private let isSourceFilled: Bool
    /// The layers of all it has.
    let layers: Set<Int>
    /// Of a group, those that begin during another and outlast it, by when
    /// they begin.
    private let overlaps: [Overlap]

    private struct Overlap {
        /// The one that goes, and the one that comes.
        let from: Int, to: Int
        let start: TimeInterval, end: TimeInterval
    }
    let isAdditive: Bool
    /// Whether all it has is.
    var isAllAdditive: Bool {
        switch content {
        case .transforms, .joints, .opacities: isAdditive
        case .nothing: false
        case .view(let source): source.isAllAdditive
        case .group(let clips): clips.allSatisfy(\.isAllAdditive)
        }
    }
    /// Of its content, once through.
    private let length: TimeInterval
    let duration: TimeInterval
    /// What it is said to be.
    var givenDuration: TimeInterval { timing?.givenDuration(of: length) ?? duration }

    /// A view that changes nothing is what it is a view of.
    static func lay(out definition: any AnimationDefinition) throws -> Clip {
        if let view = definition as? AnimationView, let source = view.source, view.times.isPlain, view.blendLayer == 0, view.fillMode.isEmpty { return try lay(out: source) }
        return try Clip(definition)
    }

    private init(_ definition: any AnimationDefinition) throws {
        var isAdditive = false
        switch definition {
        case let clip as SampledAnimation<Transform>:
            content = clip.bindTarget == .transform ? .transforms(.track(try Track(clip, width: 1) { $0 + CollectionOfOne($1) })) : .nothing
            isAdditive = clip.additive
        case let clip as SampledAnimation<JointTransforms>:
            let width = clip.joints.count
            content = clip.bindTarget == .jointTransforms ? .joints(.track(try Track(clip, width: width) {
                // As Apple's: a frame that hasn't one for each has none.
                $0 + ($1.count == width ? $1.all : [Transform](repeating: .identity, count: width))
            }), names: clip.joints, parts: clip.parts) : .nothing
            isAdditive = clip.additive
        case let clip as FromToByAnimation<Transform>:
            content = clip.bindTarget == .transform ? .transforms(.span(Span(clip) { [$0] })) : .nothing
            isAdditive = clip.isAdditive
        case let clip as FromToByAnimation<JointTransforms>:
            let width = clip.joints.count
            content = clip.bindTarget == .jointTransforms ? .joints(.span(Span(clip) { $0.count == width ? $0.all : [Transform](repeating: .identity, count: width) }), names: clip.joints, parts: clip.parts) : .nothing
            isAdditive = clip.isAdditive
        case let clip as SampledAnimation<Float>:
            content = clip.bindTarget == .opacity ? .opacities(.track(try Track(clip, width: 1) { $0 + CollectionOfOne(Transform($1)) })) : .nothing
            isAdditive = clip.additive
        case let clip as FromToByAnimation<Float>:
            content = clip.bindTarget == .opacity ? .opacities(.span(Span(clip) { [Transform($0)] })) : .nothing
            isAdditive = clip.isAdditive
        case let view as AnimationView:
            guard let source = view.source else { throw AnimationError.invalidDefinition("a view of no clip") }
            content = .view(try Self.lay(out: source))
        case let group as AnimationGroup:
            content = .group(try group.group.map { try Self.lay(out: $0) })
        default:
            throw AnimationError.invalidDefinition("the runtime has no \(type(of: definition))")
        }
        self.isAdditive = isAdditive
        layer = Int(definition.blendLayer)
        let isFilled = definition.fillMode.contains(.forwards), isPlain = definition.times.isPlain, isView = definition is AnimationView
        // As Apple's: one that is trimmed, repeated or the like is a view of
        // itself, and the view isn't filled.
        fill = isPlain || isView ? definition.fillMode : []
        self.isFilled = isFilled && (isPlain || isView)
        isSourceFilled = isFilled && !isView
        isFilledBefore = isView && definition.fillMode.contains(.backwards)
        length = switch content {
        case .view(let source): source.givenDuration
        case .group(let clips): clips.map(\.givenDuration).max() ?? 0
        default: definition.duration
        }
        switch content {
        case .view(let source): layers = Set(source.layers.map { [layer] in layer + $0 })
        case .group(let clips): layers = Set(clips.flatMap(\.layers).map { [layer] in layer + $0 })
        default: layers = [layer]
        }
        overlaps = if case .group(let clips) = content { Self.overlaps(of: clips) } else { [] }
        timing = definition.times.isPlain ? nil : definition.times
        duration = timing?.duration(of: length) ?? length
    }

    /// A view of one that is laid out already.
    init(_ view: AnimationView, of source: Clip) {
        content = .view(source)
        timing = view.times
        layer = 0
        fill = []
        isFilled = false
        isSourceFilled = false
        isFilledBefore = false
        layers = source.layers
        overlaps = []
        isAdditive = false
        length = source.givenDuration
        duration = view.times.duration(of: length)
    }

    private static func overlaps(of clips: [Clip]) -> [Overlap] {
        var overlaps: [Overlap] = []
        for (to, next) in clips.enumerated() {
            for (from, clip) in clips.enumerated() where !clip.moves.isDisjoint(with: next.moves) {
                let start = next.timing?.delay ?? 0
                if start > clip.timing?.delay ?? 0, start < clip.duration - 1e-6, clip.duration < next.duration { overlaps.append(Overlap(from: from, to: to, start: start, end: clip.duration)) }
            }
        }
        return overlaps.sorted { ($0.start, $0.end) < ($1.start, $1.end) }
    }

    /// Everything it has at `time`, in the order it was put together, and how
    /// much of each there is. Where a part has ended since `before`, that
    /// part's end. One played backwards is at `time` from its end.
    func read(at time: TimeInterval, before: TimeInterval?, isBackwards: Bool = false, layer above: Int = 0, share: Float = 1, _ body: (_ clip: Clip, _ time: TimeInterval, _ layer: Int, _ share: Float) -> Void) {
        guard var at = within(duration, time, before, isFilled) else { return }
        var before = before
        if let timing {
            guard let place = timing.place(at: at, of: length, isFilledBefore: isFilledBefore, isTurned: isBackwards) else { return }
            before = before.flatMap { timing.place(at: $0, of: length, isFilledBefore: isFilledBefore, isTurned: isBackwards) }
            guard let within = within(length, place, before, isSourceFilled) else { return }
            at = within
        } else if isBackwards {
            (at, before) = (length - at, before.map { length - $0 })
        }
        let layer = above + layer
        switch content {
        case .nothing: break
        case .transforms, .joints, .opacities: body(self, at, layer, share)
        case .view(let source): source.read(at: at, before: before, layer: layer, share: share, body)
        case .group(let clips):
            guard overlaps.contains(where: { at >= $0.start && at < $0.end }) else {
                for clip in clips { clip.read(at: at, before: before, layer: layer, share: share, body) }
                return
            }
            readFading(clips, at: at, before: before, layer: layer, share: share, body)
        }
    }

    /// As Apple's: of two in a group, the one that ends first goes as the
    /// other comes, over all the time that both are there.
    private func readFading(_ clips: [Clip], at time: TimeInterval, before: TimeInterval?, layer: Int, share: Float, _ body: (_ clip: Clip, _ time: TimeInterval, _ layer: Int, _ share: Float) -> Void) {
        var fading: [(index: Int, part: Float)] = []
        for overlap in overlaps where time >= overlap.start && time < overlap.end && !fading.contains(where: { $0.index == overlap.to }) {
            if !fading.contains(where: { $0.index == overlap.from }) { fading.append((overlap.from, 1)) }
            let part = Float((time - overlap.start) / (overlap.end - overlap.start)), come = part * part * (3 - 2 * part)
            for index in fading.indices { fading[index].part *= 1 - come }
            fading.append((overlap.to, come))
        }
        for (index, clip) in clips.enumerated() where !fading.contains(where: { $0.index == index }) { clip.read(at: time, before: before, layer: layer, share: share, body) }
        // The one that goes over the one that comes.
        var sum: Float = 0
        for (index, part) in fading.reversed() {
            sum += part
            clips[index].read(at: time, before: before, layer: layer, share: sum > 0 ? share * part / sum : 0, body)
        }
    }

    private func within(_ end: TimeInterval, _ time: TimeInterval, _ before: TimeInterval?, _ isFilled: Bool) -> TimeInterval? {
        guard end >= 0 else { return nil }
        if time >= 0, time <= end { return time }
        guard isFilled || before.map({ $0 >= 0 && $0 < end }) == true else { return nil }
        return min(max(time, 0), end)
    }

    func turns(by time: TimeInterval) -> TimeInterval { timing?.turns(by: time, of: length) ?? (time >= length ? 1 : 0) }

    func hasBegun(by time: TimeInterval) -> Bool { timing.map { time >= $0.delay && (time < duration || isFilled) } ?? (duration > 0 || isFilled) }

    var moves: AnimationPlaybackController.Targets {
        switch content {
        case .transforms: .transform
        case .joints: .joints
        case .opacities: .opacity
        case .nothing: []
        case .view(let source): source.moves
        case .group(let clips): clips.reduce([]) { $0.union($1.moves) }
        }
    }
}

/// What a clip has for each thing it moves.
enum Frames {
    case track(Track)
    case span(Span)

    /// The first thing's, over what is beneath the clip.
    func value(at time: TimeInterval, over below: Transform) -> Transform {
        switch self {
        case .track(let track):
            let (from, to, part) = track.place(at: time)
            return part == 0 ? track.values[from] : mix(track.values[from], track.values[to], part)
        case .span(let span): return span.value(0, span.part(at: time), over: below)
        }
    }
}

/// From one value to another.
struct Span {
    private let from: [Transform]?, to: [Transform]?, by: [Transform]?
    private let timing: AnimationTimingFunction
    private let duration: TimeInterval

    init<Value>(_ clip: FromToByAnimation<Value>, _ read: (Value) -> [Transform]) {
        (from, to, by) = (clip.from.map(read), clip.to.map(read), clip.by.map(read))
        timing = clip.timing
        duration = clip.duration
    }

    func part(at time: TimeInterval) -> Float { duration > 0 ? timing(Float(time / duration)) : 1 }

    func value(_ index: Int, _ part: Float, over below: Transform) -> Transform {
        // As Apple's: with only an end and a way there, it begins that far off.
        let start = from?[index] ?? (to?[index]).flatMap { to in by?[index].way(to: to) } ?? below
        return mix(start, to?[index] ?? by?[index].followed(by: start) ?? (from == nil ? .identity : below), part)
    }
}

/// The frames of a clip, end to end.
struct Track {
    let values: [Transform]
    /// How many a frame has.
    let width: Int
    let count: Int
    private let start: TimeInterval
    private let end: TimeInterval
    private let interval: TimeInterval
    private let isHeld: Bool

    init<Value>(_ clip: SampledAnimation<Value>, width: Int, _ add: ([Transform], Value) -> [Transform]) throws {
        guard !clip.frames.isEmpty else { throw AnimationError.invalidDefinition("a clip of no frames") }
        var all: [Transform] = []
        all.reserveCapacity(width * clip.frames.count)
        for frame in clip.frames { all.append(contentsOf: add([], frame)) }
        // Turned to unit length, as Apple's are when they are read.
        for index in all.indices {
            let turn = all[index].rotation.vector, size = (turn * turn).sum()
            if size > 0, abs(size - 1) > 1e-6 { all[index].rotation = simd_quatf(vector: turn / size.squareRoot()) }
        }
        values = all
        self.width = width
        count = clip.frames.count
        start = clip.start
        end = clip.end
        interval = TimeInterval(clip.frameInterval)
        isHeld = clip.tweenMode == .hold
    }

    /// The frames on both sides of `time`, and how far it is from the first to
    /// the second.
    func place(at time: TimeInterval) -> (from: Int, to: Int, part: Float) {
        guard interval > 0 else { return (0, 0, 0) }
        let last = count - 1
        if time >= end { return (last, last, 0) }
        let at = max(0, (time - start) / interval)
        guard at < TimeInterval(last) else { return (last, last, 0) }
        let from = Int(at)
        return isHeld ? (from + (at > TimeInterval(from) ? 1 : 0), from, 0) : (from, from + 1, Float(at - TimeInterval(from)))
    }
}

/// From one turn to the other the short way, at an even speed.
@inline(__always) func mix(_ a: simd_quatf, _ b: simd_quatf, _ part: Float) -> simd_quatf {
    let from = a.vector
    var to = b.vector, cosine = (from * to).sum()
    if cosine < 0 { (to, cosine) = (-to, -cosine) }
    var (left, right) = (1 - part, part)
    if cosine < 0.9995 {
        let angle = acos(min(cosine, 1)), sine = sin(angle)
        (left, right) = (sin(left * angle) / sine, sin(right * angle) / sine)
    }
    let mixed = from * left + to * right
    return simd_quatf(vector: mixed / (mixed * mixed).sum().squareRoot())
}

extension Transform {
    init(_ number: Float) { self.init(translation: SIMD3(number, 0, 0)) }

    /// With another within it, or only part of the way to that. As Apple's: as
    /// a child's is within its parent's, but that the scale isn't turned.
    func followed(by other: Transform, _ weight: Float = 1) -> Transform {
        let other = weight == 1 ? other : mix(.identity, other, weight)
        return Transform(scale: scale * other.scale, rotation: rotation * other.rotation, translation: translation + scale * rotation.act(other.translation))
    }
}

extension Transform {
    /// What `followed(by:)` this comes to `other`.
    fileprivate func way(to other: Transform) -> Transform {
        let back = rotation.inverse
        return Transform(scale: other.scale / scale, rotation: back * other.rotation, translation: back.act(other.translation - translation) / scale)
    }
}

@inline(__always) func mix(_ a: Transform, _ b: Transform, _ part: Float) -> Transform {
    Transform(scale: a.scale + (b.scale - a.scale) * part, rotation: mix(a.rotation, b.rotation, part), translation: a.translation + (b.translation - a.translation) * part)
}
#endif
