#if SPRITEKIT_SHIM
import Foundation
import SpriteKitShim

/// One clip being played on an entity. It goes on playing if nothing holds on
/// to this.
@preconcurrency @MainActor public class AnimationPlaybackController: Hashable {
    public internal(set) weak var entity: Entity?

    /// Nil once it is over.
    fileprivate var clip: Clip?
    /// Over the clip's own.
    fileprivate let layer: Int
    /// An offset takes the place of the clip's own.
    fileprivate var layers: Set<Int> { layer != 0 ? [layer] : clip?.layers ?? [] }
    fileprivate let transition: TimeInterval
    /// Which of the entity's it still moves: another clip may have taken over
    /// one of them.
    fileprivate var targets: Targets
    fileprivate let moved: Targets
    /// Those another has just started from.
    fileprivate var taken: Targets = []
    fileprivate var state = State.waiting
    fileprivate var isHeld: Bool { didSet { isHeldOutside = isHeld && isOutside } }
    /// Whether it was told to wait while its entity was in no scene. As
    /// Apple's, it goes on once there.
    fileprivate var isHeldOutside = false
    /// How fast the next frame moves it on, and nil for not at all: what it
    /// was told by the frame before.
    fileprivate var pace: Float?
    /// Whether that last was back towards its start.
    fileprivate var isBackwards = false
    /// Whether, first of all to move an entity, it comes in from no transform
    /// at all rather than from the entity's.
    fileprivate let isBare: Bool
    /// Whether the entity's own transform stays as it is beneath it, for the
    /// game to change, and `target` what that is from its first frame on.
    fileprivate let isApart: Bool
    fileprivate var target: Transform?
    /// Until its first frame.
    fileprivate var handoff: AnimationHandoffType?
    fileprivate var now: TimeInterval = 0
    /// The time it was last seen at.
    fileprivate var before: TimeInterval?
    /// Whether `now` is still to be shown before it moves on.
    fileprivate var isNew = true
    fileprivate var isSet = false
    fileprivate var hasBeenSeen = false
    /// Whether it was played while its entity was in no scene: it hasn't left
    /// one, then.
    fileprivate var isFromOutside = false
    /// Under what its entity was then.
    fileprivate let place: ObjectIdentifier?
    /// Whether it was playing when it was stopped.
    fileprivate var hadBegun = false
    /// What it comes in and fades by: `now`, but a frame late when that is
    /// set.
    fileprivate var clock: TimeInterval = 0
    /// Whether it has been there as a whole: it stays, wherever it is set.
    fileprivate var hasArrived = false
    /// Whether it has been told to fade.
    fileprivate var isFading = false
    /// Whether that was its end.
    fileprivate var hasFaded = false
    fileprivate var hasCompleted = false
    fileprivate var turns: TimeInterval = 0
    /// When it began to fade out, and how long that takes. No time until the
    /// frame that is told.
    fileprivate var fade: (from: TimeInterval?, of: TimeInterval)?
    /// Asked to fade otherwise while it was: as Apple's, one more frame is
    /// seen of it, and then it ends where it is.
    fileprivate var cut: Cut?
    fileprivate enum Cut { case asked, seen }
    /// Those it goes on beneath until one of them has come in.
    fileprivate var successors: [AnimationPlaybackController] = []

    /// 1 for the whole of it, and 0 for none.
    public var blendFactor: Float = 1
    public var speed: Float = 1

    fileprivate enum State {
        case waiting, started
        /// Its entity has left the scene. It starts again if it comes back.
        case left
        /// Over from the next frame on, which still has its values: as they
        /// are, or for the clip that took over to start from.
        case stopped, takenOver
        /// Over, and told so.
        case told
        case gone
    }

    struct Targets: OptionSet {
        let rawValue: UInt8
        static let transform = Targets(rawValue: 1)
        static let joints = Targets(rawValue: 2)
        static let opacity = Targets(rawValue: 4)
    }

    fileprivate init(_ clip: Clip, on entity: Entity, transition: TimeInterval, layer: Int, isHeld: Bool, handoff: AnimationHandoffType, target: Transform? = nil) {
        self.entity = entity
        self.clip = clip
        self.transition = transition
        self.layer = layer
        self.isHeld = isHeld
        self.handoff = handoff
        self.target = target
        isApart = target != nil
        place = entity.parentEntity.map(ObjectIdentifier.init)
        isBare = handoff.composes(at: layer) || handoff.kind == .replace
        moved = clip.moves
        targets = moved
        isFromOutside = isOutside
        isHeldOutside = isHeld && isOutside
    }

    /// One that never was.
    fileprivate init() {
        (transition, layer, isHeld, isBare, isApart, moved, targets, place, state) = (0, 0, false, false, false, [], [], nil, .gone)
    }

    private var isOutside: Bool { entity?.root.renderer == nil }

    fileprivate var isOver: Bool {
        switch state {
        case .waiting, .started, .left: false
        case .stopped, .takenOver, .told, .gone: true
        }
    }
    /// Whether its end is still to be told.
    fileprivate var hadStarted: Bool { state == .started || (hasBeenSeen || hadBegun) && (state == .stopped || state == .takenOver) }
    private var hasLeft: Bool { state == .left || state == .started && entity?.root.renderer == nil }

    public var isPaused: Bool { !isOver && !hasLeft && fade == nil && (isHeld || entity?.isActive != true) }
    public var isPlaying: Bool { !isOver && !hasLeft && fade == nil && !isPaused }
    public var isStopped: Bool { isOver && entity != nil }
    public var isComplete: Bool { isStopped }
    /// False once it is over and that has been told.
    public var isValid: Bool { state != .gone }

    public var duration: TimeInterval { clip?.givenDuration ?? 0 }

    /// Since it began, however often it has repeated.
    public var time: TimeInterval {
        get { now }
        set {
            guard !isOver else { return }
            now = newValue
            (isNew, isSet) = (true, true)
        }
    }

    /// The next frame still moves it on, as it is only told by then. So it is
    /// with `resume()` and `speed`.
    public func pause() {
        if !isOver, fade == nil { isHeld = true }
    }

    public func resume() { if !isOver, fade == nil { isHeld = false } }

    /// What it moves stays where it is, unless another clip moves it too.
    public func stop() {
        guard !isOver || state == .takenOver else { return }
        hadBegun = hadBegun || state == .started
        state = .stopped
    }

    /// Goes back to what is beneath it, over this many seconds.
    public func stop(blendOutDuration: TimeInterval) {
        guard !isOver else { return }
        if !(blendOutDuration > 0) { stop() } else if let fade { if cut == nil, fade.of != blendOutDuration { cut = .asked } } else {
            fade = (nil, blendOutDuration)
            // One that never was seen starts, even if it was to wait.
            if before == nil { isHeld = false }
        }
    }

    /// To its start, as if it hadn't been seen.
    fileprivate func rewind() {
        (now, before, isNew, hasBeenSeen, turns, clock, hasArrived, hasCompleted) = (0, nil, true, false, 0, 0, false, false)
    }

    fileprivate func give(up targets: Targets) {
        self.targets.subtract(targets)
        if self.targets.isEmpty { state = .takenOver }
    }

    public nonisolated static func == (lhs: AnimationPlaybackController, rhs: AnimationPlaybackController) -> Bool { lhs === rhs }
    public nonisolated func hash(into hasher: inout Hasher) { hasher.combine(ObjectIdentifier(self)) }

    /// How much of it there is.
    fileprivate var weight: Float {
        var weight = blendFactor
        // As Apple's: one told to go is all there first, even if it was still
        // coming in.
        guard hasBeenSeen || fade == nil && transition <= 0 else { return 0 }
        // Backwards, Apple's comes in from all of it and fades out from none.
        func some(_ part: Float) -> Float { isBackwards ? 1 - part : part }
        if isFading { weight *= some(1 - eased(faded(by: clock))) } else if transition > 0 { weight *= hasArrived ? 1 : some(eased(abs(clock) / transition)) }
        return weight
    }

    /// How far it has faded, 1 being all of it.
    fileprivate func faded(by clock: TimeInterval) -> TimeInterval {
        guard isFading, let fade, let from = fade.from else { return 0 }
        return (isBackwards ? abs(from - clock) : clock - from) / fade.of
    }

    private func eased(_ part: TimeInterval) -> Float {
        let part = Float(min(max(part, 0), 1))
        return part * part * (3 - 2 * part)
    }
}

/// What becomes of the clips an entity is playing when another starts. Only
/// those that move the same thing are ended.
public struct AnimationHandoffType: Equatable, Sendable {
    fileprivate enum Kind { case `default`, snapshot, replace, compose }
    fileprivate let kind: Kind
    fileprivate var hasAllLayers = true

    fileprivate func composes(at offset: Int) -> Bool { kind == .compose || kind == .default && offset != 0 }

    /// They end now, and the new one comes in over where they had got to.
    public static func snapshotAndReplace(applyToAllLayers: Bool = true) -> AnimationHandoffType { AnimationHandoffType(kind: .snapshot, hasAllLayers: applyToAllLayers) }
    /// They go on while the new one comes in, and then end.
    public static func replace(applyToAllLayers: Bool = true) -> AnimationHandoffType { AnimationHandoffType(kind: .replace, hasAllLayers: applyToAllLayers) }
    /// They go on, and are seen again when it is over.
    public static var compose: AnimationHandoffType { AnimationHandoffType(kind: .compose) }
    /// `snapshotAndReplace()` for a clip played at no offset of layers, and
    /// `compose` for others.
    public static var `default`: AnimationHandoffType { AnimationHandoffType(kind: .default) }
}

extension Entity {
    @discardableResult public func playAnimation(
        _ animation: AnimationResource, transitionDuration: TimeInterval = 0, blendLayerOffset: Int = 0, startsPaused: Bool = false,
        handoffType: AnimationHandoffType = .default
    ) -> AnimationPlaybackController {
        let new = AnimationPlaybackController(animation.clip, on: self, transition: transitionDuration, layer: blendLayerOffset, isHeld: startsPaused, handoff: handoffType)
        play(new)
        return new
    }

    @discardableResult public func playAnimation(_ animation: AnimationResource, transitionDuration: TimeInterval, startsPaused: Bool) -> AnimationPlaybackController {
        playAnimation(animation, transitionDuration: transitionDuration, blendLayerOffset: 0, startsPaused: startsPaused)
    }

    /// Takes it there over `duration` seconds. As on Apple, that is where it is
    /// from the next frame on, and what is seen of it only comes after: set its
    /// transform meanwhile, and it goes there instead, from as far off. In no
    /// scene it stays where it is.
    @discardableResult public func move(
        to target: Transform, relativeTo referenceEntity: Entity?, duration: TimeInterval, timingFunction: AnimationTimingFunction = .default
    ) -> AnimationPlaybackController {
        move(to: target.matrix, relativeTo: referenceEntity, duration: duration, timingFunction: timingFunction)
    }

    @discardableResult public func move(
        to target: float4x4, relativeTo referenceEntity: Entity?, duration: TimeInterval, timingFunction: AnimationTimingFunction = .default
    ) -> AnimationPlaybackController {
        guard root.renderer != nil else { return AnimationPlaybackController() }
        var target = Transform(matrix: fromReference(referenceEntity) * target)
        // As Apple's: nothing goes to a scale of 0, which there's no way back
        // from, but to the least there is.
        let least = Float.ulpOfOne, size = target.scale
        if min(size.x.magnitude, size.y.magnitude, size.z.magnitude) < least {
            func kept(_ size: Float) -> Float { size < 0 ? min(size, -least) : max(size, least) }
            target.scale = SIMD3(kept(size.x), kept(size.y), kept(size.z))
            target = Transform(matrix: target.matrix)
        }
        let from = target.matrix.inverse * (player?.own ?? transform).matrix
        let way = FromToByAnimation<Transform>(from: Transform(matrix: from), to: .identity, duration: duration, timing: timingFunction, isAdditive: true, bindTarget: .transform)
        guard let clip = try? Clip.lay(out: way) else { return AnimationPlaybackController() }
        let new = AnimationPlaybackController(clip, on: self, transition: 0, layer: 0, isHeld: false, handoff: .compose, target: target)
        play(new)
        return new
    }

    private func play(_ new: AnimationPlaybackController) {
        let player = player ?? AnimationPlayer(self)
        self.player = player
        player.play(new)
    }

    public func stopAllAnimations(recursive: Bool = true) {
        player?.stopAll()
        if recursive { for child in childEntities { child.stopAllAnimations() } }
    }
}

/// The clips an entity is playing.
///
/// What each thing they move comes to is worked out every frame from the
/// bottom: what the entity had before the first of them (`base`), then clip by
/// clip, those of a higher layer over those of a lower and the newer over the
/// older, each as much as it weighs.
@MainActor final class AnimationPlayer {
    private weak var entity: Entity?
    private let entityID: ObjectIdentifier
    private var clips: [AnimationPlaybackController] = []
    private var baseTransform: Transform?
    /// The entity's own transform, while what is seen is another: from when it
    /// is told to move.
    private(set) var own: Transform?
    /// Whether what moves it began with being told to: its own transform is
    /// what the clips are seen over then, and what it goes back to.
    private var isApart = false
    private var baseJoints: [Transform]?
    private var baseOpacity: Transform?
    /// Where the entity is to be from this frame on.
    private var target: Transform?
    /// Holding on to the clip keeps another from having its place in memory.
    private var bindings: [ObjectIdentifier: (clip: Clip, joints: [Int])] = [:]
    /// The renderer whose frames move it.
    private weak var renderer: RealityRenderer?

    /// All that have clips.
    private static var all: [AnimationPlayer] = []
    private var isListed = false

    init(_ entity: Entity) {
        self.entity = entity
        entityID = ObjectIdentifier(entity)
    }

    func play(_ new: AnimationPlaybackController) {
        // Out of a scene no frame comes to drop those that are over.
        if clips.count >= 16, renderer == nil, new.isFromOutside {
            begin()
            for clip in clips where clip.isOver && !clip.hasBeenSeen { forget(clip) }
            clips.removeAll { $0.state == .gone }
        }
        clips.append(new)
        if !isListed {
            isListed = true
            Self.all.append(self)
        }
    }

    /// Makes room for those played since the last frame: by then one of them
    /// may have been stopped, and never was.
    private func begin() {
        guard clips.contains(where: { $0.handoff != nil }) else { return }
        for (index, new) in clips.enumerated() {
            guard let handoff = new.handoff else { continue }
            new.handoff = nil
            // As Apple's: of two since the last frame, it is the first's, even
            // if that has been stopped and others go on.
            if let there = new.target, target == nil { target = there }
            guard !new.isOver else { forget(new); continue }
            guard !handoff.composes(at: new.layer) else { continue }
            for old in clips[..<index] where !old.isOver && !old.targets.isDisjoint(with: new.targets) {
                // Even of those that go on, as Apple's.
                if handoff.kind != .replace { old.taken.formUnion(old.targets.intersection(new.targets)) }
                guard handoff.hasAllLayers || !old.layers.isDisjoint(with: new.layers) else { continue }
                if handoff.kind == .replace, new.transition > 0 { old.successors.append(new) } else { old.give(up: new.targets) }
            }
        }
        clips.removeAll { $0.state == .gone }
    }

    func stopAll() { for clip in clips { clip.stop() } }

    // MARK: A frame

    /// Whether its clips are being gone through: who hears of one then may take
    /// the entity away.
    private var isBusy = false
    /// Those it had when it was taken away then.
    private var leaving: [AnimationPlaybackController]?
    private var hasLeft: Bool { leaving != nil }

    static var isAnyPlaying: Bool { !all.isEmpty }

    /// An entity whose clips have ended, held as it may have no other holder,
    /// and those clips.
    typealias Gone = (entity: Entity, clips: [AnimationPlaybackController])

    /// These and all under them are leaving a scene. Their clips are over at
    /// once, and they are where their own transforms have them.
    static func leave(_ entities: [Entity], _ renderer: RealityRenderer) -> [Gone] {
        var leaving: [Gone] = []
        func find(_ entity: Entity) {
            for child in entity.childEntities { find(child) }
            if let player = entity.player, player.isListed, player.renderer === renderer, !player.hasLeft { leaving.append((entity, player.clips)) }
        }
        for entity in entities { find(entity) }
        for index in leaving.indices {
            let (entity, had) = leaving[index]
            leaving[index].clips = []
            // Who heard of the last may have taken this one away before.
            guard let player = entity.player, player.renderer === renderer, !player.hasLeft else { continue }
            if player.isBusy {
                player.restore(entity)
                // Those just played are none of them.
                player.leaving = player.clips.filter { $0.handoff == nil }
            } else {
                // What was played on it since goes on where that was.
                let place = entity.parentEntity.map(ObjectIdentifier.init), clips = player.clips
                leaving[index].clips = clips.filter { clip in clip.handoff == nil || clip.place != place || had.contains { $0 === clip } }
                player.leave(renderer, leaving[index].clips)
            }
        }
        return leaving
    }

    /// They have left. The clips of what is back already are over for good, as
    /// Apple's, and those of what has come into another scene start again.
    static func settle(_ entity: Entity, _ gone: [Gone], from renderer: RealityRenderer?) {
        finish(gone, in: renderer)
        guard entity.root.renderer != nil else { return }
        func start(_ entity: Entity) {
            if let player = entity.player, player.renderer == nil { for clip in player.clips where clip.state == .left { clip.state = .waiting } }
            for child in entity.childEntities { start(child) }
        }
        start(entity)
    }

    static func finish(_ gone: [Gone], in renderer: RealityRenderer?) {
        for (entity, clips) in gone where !clips.isEmpty && entity.root.renderer === renderer { entity.player?.finish(clips) }
    }

    /// They won't start again.
    private func finish(_ gone: [AnimationPlaybackController]) {
        for clip in gone where clip.state != .gone { if clip.hasCompleted { forget(clip) } else { (clip.state, clip.now) = (.told, 0) } }
        clips.removeAll { $0.state == .gone }
    }

    /// Goes through its clips. If its entity was taken away meanwhile, that
    /// ends them after, and as on Apple they don't start again if it is in a
    /// scene already; those played since do.
    private func whileBusy(_ body: () -> Void) {
        let wasBusy = isBusy
        isBusy = true
        body()
        isBusy = wasBusy
        guard !wasBusy, let gone = leaving else { return }
        leaving = nil
        // Nothing else held it.
        guard let entity else { return endAll() }
        let isBack = entity.root.renderer != nil, completed = gone.filter(\.hasCompleted)
        leave(renderer, isBack ? gone : nil)
        guard isBack else { return }
        for clip in completed { clip.hasCompleted = true }
        finish(gone)
    }

    static func update(_ renderer: RealityRenderer, by elapsed: TimeInterval) {
        guard !all.isEmpty else { return }
        for player in all { player.whileBusy { player.advance(renderer, by: elapsed) } }
        for player in all where player.entity == nil && (player.renderer == nil || player.renderer === renderer) { player.endAll() }
        // With those that were played since, by the game as it was told of one,
        // or that it took away and put back.
        for player in all { player.join(renderer) }
        for player in all where player.renderer === renderer {
            // Who heard of one before may have played another on this.
            player.join(renderer)
            player.whileBusy { player.show(renderer) }
        }
        all.removeAll { player in
            player.isListed = !player.clips.isEmpty
            if !player.isListed { player.renderer = nil }
            return !player.isListed
        }
    }

    private func advance(_ renderer: RealityRenderer, by elapsed: TimeInterval) {
        guard let entity else { return }
        guard entity.root.renderer === renderer else {
            if self.renderer === renderer { leave(renderer) }
            return
        }
        // One that is no more counts too.
        if self.renderer !== renderer, self.renderer != nil || clips.contains(where: { $0.hasBeenSeen && $0.state != .told }) { leave(self.renderer) }
        self.renderer = renderer
        begin()
        let isEnabled = entity.isEnabledInHierarchy
        for clip in clips {
            // Taken away by one who heard of the last: the rest is for `leave`.
            if hasLeft { return }
            if clip.state == .told { forget(clip) }
            guard let content = clip.clip else { continue }
            if clip.isHeldOutside { clip.isHeld = false }
            if clip.state == .left { clip.state = .waiting }
            // One that fades goes on with it. The others start again when it
            // is back.
            guard isEnabled || clip.fade != nil || clip.isOver else {
                if clip.isHeld { continue }
                if clip.hasCompleted { clip.state = .waiting }
                clip.rewind()
                continue
            }
            let pace = clip.pace
            let isBackwards = pace ?? (clip.isHeld ? 0 : clip.speed) < 0
            let hasTurned = isBackwards != clip.isBackwards
            clip.isBackwards = isBackwards
            func reached(_ time: TimeInterval) -> TimeInterval { clip.isBackwards ? -time : time }
            // One held just there isn't through, and one held beyond is.
            let before = clip.before ?? 0, isStill = pace ?? 0 == 0
            if content.duration < 0 {
                if clip.before != nil { end(clip, renderer); continue }
            } else if !clip.hasCompleted, isStill ? reached(before) > content.duration : reached(before) >= content.duration {
                complete(clip, renderer)
                // As Apple's: one whose entity leaves as it completes starts
                // again when that is back.
                if hasLeft { return }
                if !content.isFilled {
                    clip.clock = before + elapsed * TimeInterval(pace ?? 0)
                    end(clip, renderer)
                    continue
                }
            }
            if clip.faded(by: clip.clock) >= 1, isStill ? clip.faded(by: before) > 1 : clip.faded(by: before) >= 1 {
                clip.hasFaded = true
                end(clip, renderer)
                continue
            }
            clip.pace = clip.isHeld ? nil : clip.speed
            let wasSet = clip.isSet
            clip.isSet = false
            clip.isFading = clip.fade?.from != nil
            // As Apple's: one that turns just then comes in once more.
            if !hasTurned, min(abs(clip.clock), abs(clip.before ?? 0)) >= clip.transition { clip.hasArrived = true }
            clip.clock = clip.isNew ? (clip.before ?? 0) + elapsed * TimeInterval(clip.before == nil ? 0 : pace ?? 0) : clip.now
            if clip.isNew {
                clip.isNew = false
                // One set back from its last frame starts again.
                if wasSet, let before = clip.before, before + elapsed * TimeInterval(pace ?? 0) >= content.duration { clip.state = .waiting }
            } else if let pace {
                // To the nanosecond, so that tenths come to whole seconds.
                clip.now = ((clip.now + elapsed * TimeInterval(pace)) * 1e9).rounded() / 1e9
                clip.clock = clip.now
            }
            if clip.fade != nil, !clip.isFading { clip.fade?.from = clip.clock }
            if clip.cut == .seen { end(clip, renderer); continue }
            if clip.cut == .asked, clip.isFading { clip.cut = .seen }
            // Back before its beginning, it is to begin again.
            if clip.state == .started, !isBackwards, clip.now < 0 { clip.state = .waiting }
            guard pace != nil, clip.hasBeenSeen else { continue }
            let turns = content.turns(by: min(abs(clip.now), content.duration))
            if turns != clip.turns, reached(clip.now) < content.duration || content.isFilled && reached(clip.now) == content.duration { renderer.tell(AnimationEvents.PlaybackLooped(playbackController: clip), of: entity) }
            clip.turns = turns
            // One that goes on needn't show its end first.
            if content.isFilled, reached(clip.now) > content.duration, !clip.hasCompleted { complete(clip, renderer) }
        }
        for clip in clips where !clip.isOver || clip.state == .takenOver {
            guard !clip.successors.isEmpty else { continue }
            // One that is over before it was there as a whole leaves this one.
            if clip.successors.contains(where: { $0.weight >= 1 }) { end(clip, renderer) } else { clip.successors.removeAll(where: \.isOver) }
        }
    }

    /// Those played as the others moved on are in this frame already.
    private func join(_ renderer: RealityRenderer) {
        guard self.renderer == nil && !clips.isEmpty || clips.contains(where: { $0.handoff != nil }), let entity, entity.root.renderer === renderer, entity.isEnabledInHierarchy else { return }
        self.renderer = renderer
        begin()
        for clip in clips where clip.isHeldOutside { clip.isHeld = false }
        for clip in clips where clip.isNew && !clip.isOver { (clip.isNew, clip.pace, clip.isBackwards) = (false, clip.isHeld ? nil : clip.speed, clip.speed < 0) }
    }

    private func complete(_ clip: AnimationPlaybackController, _ renderer: RealityRenderer) {
        clip.hasCompleted = true
        // Nothing moves it any more, so what the game sets as it hears of it
        // is seen at once.
        if let entity, clip.fade == nil, clip.clip?.isFilled == false, !clips.contains(where: { $0 !== clip && $0.clip != nil && !$0.isOver && $0.moved.contains(.transform) }) { restore(entity) }
        if let entity { renderer.tell(AnimationEvents.PlaybackCompleted(playbackController: clip), of: entity) }
    }

    private func end(_ clip: AnimationPlaybackController, _ renderer: RealityRenderer) {
        clip.state = .told
        if let entity { renderer.tell(AnimationEvents.PlaybackTerminated(playbackController: clip), of: entity) }
        if hasLeft { clip.now = 0 } else { forget(clip) }
    }

    private func forget(_ clip: AnimationPlaybackController) {
        (clip.state, clip.now, clip.clip) = (.gone, 0, nil)
    }

    /// Its entity is no more.
    private func endAll() {
        for clip in clips {
            let hadStarted = clip.hadStarted
            forget(clip)
            if hadStarted { renderer?.tell(AnimationEvents.PlaybackTerminated(playbackController: clip), ofGone: entityID) }
        }
        clips = []
    }

    private func leave(_ renderer: RealityRenderer?, _ gone: [AnimationPlaybackController]? = nil) {
        self.renderer = nil
        // Where one was to go that was never seen to is for when it is back.
        target = target == nil ? nil : clips.first { $0.target != nil && !$0.hasBeenSeen && !$0.isOver && $0.handoff == nil }?.target
        if let entity { restore(entity) }
        isApart = false
        (baseTransform, baseJoints, baseOpacity) = (nil, nil, nil)
        for clip in gone ?? clips {
            if clip.state == .told || clip.isFromOutside && !clip.hasBeenSeen && !clip.isOver { continue }
            let hadStarted = clip.hadStarted
            if clip.isOver, !hadStarted { forget(clip) } else if clip.isOver || clip.isHeld || clip.fade != nil { (clip.state, clip.now) = (.told, 0) } else {
                clip.state = .left
                clip.rewind()
            }
            if hadStarted, let entity { renderer?.tell(AnimationEvents.PlaybackTerminated(playbackController: clip), of: entity) }
        }
        clips.removeAll { $0.state == .gone }
    }

    /// Puts the entity where its clips have it.
    private func show(_ renderer: RealityRenderer) {
        guard let entity else { return }
        let moved = clips.reduce(AnimationPlaybackController.Targets()) { $0.union($1.moved) }
        if moved.contains(.transform) { showTransform(on: entity) } else { baseTransform = nil }
        target = nil
        if moved.contains(.joints) { showJoints(on: entity) } else { (baseJoints, bindings) = (nil, [:]) }
        if moved.contains(.opacity) { showOpacity(on: entity) } else { baseOpacity = nil }
        for clip in clips {
            let wasSeen = clip.hasBeenSeen
            clip.hasBeenSeen = true
            clip.taken = []
            clip.before = clip.now
            switch clip.state {
            case .waiting where (clip.isBackwards || clip.now >= 0) && clip.clip?.hasBegun(by: clip.isBackwards ? abs(clip.now) : max(clip.clock, clip.now)) == true:
                clip.state = .started
                renderer.tell(AnimationEvents.PlaybackStarted(playbackController: clip), of: entity)
            case .stopped:
                if wasSeen || clip.hadBegun { end(clip, renderer) } else { forget(clip) }
            case .takenOver:
                if !wasSeen, clip.clip?.hasBegun(by: 0) == true { renderer.tell(AnimationEvents.PlaybackStarted(playbackController: clip), of: entity) }
                (clip.state, clip.now) = (.told, 0)
                renderer.tell(AnimationEvents.PlaybackTerminated(playbackController: clip), of: entity)
            default: break
            }
        }
        clips.removeAll { $0.state == .gone }
        if clips.isEmpty { (baseTransform, baseJoints, baseOpacity, bindings) = (nil, nil, nil, [:]) }
    }

    /// Part of a clip, as it is now.
    private struct Piece {
        let clip: Clip
        let time: TimeInterval
        let weight: Float
        let layer: Int
        let isApart: Bool
        let isStopped: Bool
    }

    /// What there is for one thing they move, from the bottom up. Nil when
    /// none moves it.
    private func pieces(of target: AnimationPlaybackController.Targets, taken: Bool) -> [Piece]? {
        var pieces: [Piece] = [], isMoved = false
        for owner in clips {
            guard let clip = owner.clip else { continue }
            if taken {
                guard owner.taken.contains(target) else { continue }
            } else {
                guard owner.targets.contains(target), !owner.isOver || owner.state == .stopped && owner.hasBeenSeen else { continue }
            }
            isMoved = true
            var weight = owner.weight
            // As Apple's: one that is added goes as another takes its place.
            if !owner.successors.isEmpty, clip.isAllAdditive {
                for next in owner.successors where next.clip?.isAllAdditive == true && !next.layers.isDisjoint(with: owner.layers) { weight *= 1 - next.weight }
            }
            guard weight != 0 else { continue }
            func place(_ time: TimeInterval) -> TimeInterval { min(owner.isBackwards ? abs(time) : time, clip.duration) }
            clip.read(at: place(owner.now), before: owner.before.map(place), isBackwards: owner.isBackwards) { clip, time, layer, share in
                if clip.moves == target { pieces.append(Piece(clip: clip, time: time, weight: weight * share, layer: owner.layer != 0 ? owner.layer : layer, isApart: owner.isApart, isStopped: owner.isOver)) }
            }
        }
        // Those of a layer stay in the order they were played, under those that
        // leave the entity's own transform alone.
        func height(_ piece: Piece) -> Int { piece.isApart ? .max : piece.layer }
        if pieces.count > 1, zip(pieces, pieces.dropFirst()).contains(where: { height($0) > height($1) }) {
            pieces = pieces.enumerated().sorted { (height($0.element), $0.offset) < (height($1.element), $1.offset) }.map(\.element)
        }
        return isMoved ? pieces : nil
    }

    /// Whether what they move starts afresh, and from no transform at all. Nil
    /// if one was moving it already.
    private func isBare(_ target: AnimationPlaybackController.Targets) -> Bool? {
        let all = clips.filter { $0.clip != nil && !$0.isApart && $0.moved.contains(target) }
        return all.contains(where: \.hasBeenSeen) ? nil : all.first?.isBare
    }

    private func showTransform(on entity: Entity) {
        let active = clips.filter { $0.clip != nil && $0.moved.contains(.transform) && (!$0.isOver || $0.taken.contains(.transform)) }
        guard let first = active.first else {
            // As Apple's: it goes back to its own unless the last of them faded
            // out, or it was told to move while a clip moved it. Then it stays
            // where it is seen, wherever the game puts it, until it is told to
            // move again.
            if isApart, own != nil, !clips.contains(where: \.hasFaded) {
                restore(entity)
            } else if !isApart, let going = pieces(of: .transform, taken: false) {
                // Those that were stopped, once more.
                show(going, over: baseTransform ?? entity.transform, on: entity)
            }
            (baseTransform, isApart) = (nil, false)
            return
        }
        let isNew = !active.contains(where: \.hasBeenSeen)
        // One that the game has taken away meanwhile stays away.
        guard isNew || entity.localTransform != nil else { return }
        var going = pieces(of: .transform, taken: false) ?? []
        if isNew {
            restore(entity)
            isApart = first.isApart
            if isApart, own == nil { own = entity.transform }
            // As Apple's: of one that was stopped just then, nothing is seen.
            if isApart { (baseTransform, going) = (nil, going.filter { !$0.isStopped }) } else if let bare = isBare(.transform) { baseTransform = bare ? .identity : entity.transform }
        }
        // Under a parent of no size there's nowhere to go.
        if let target, (target.scale + target.translation).sum().isFinite { own = target }
        var base = baseTransform ?? (isApart ? own : nil) ?? entity.transform
        let taken = pieces(of: .transform, taken: true)
        for piece in taken ?? [] { add(piece, to: &base) }
        if taken != nil || !isApart { baseTransform = base }
        show(going, over: base, on: entity)
    }

    /// To its own transform, where clips were seen over that.
    private func restore(_ entity: Entity) {
        guard isApart, let own else { return }
        if entity.localTransform != nil { entity.localTransform = own }
        self.own = nil
    }

    private func show(_ pieces: [Piece], over base: Transform, on entity: Entity) {
        var now = base
        for piece in pieces { add(piece, to: &now) }
        entity.localTransform = now
    }

    private func add(_ piece: Piece, to now: inout Transform) {
        let frames: Frames
        switch piece.clip.content {
        case .transforms(let its), .opacities(let its): frames = its
        default: return
        }
        let value = frames.value(at: piece.time, over: now)
        now = piece.clip.isAdditive ? now.followed(by: value, piece.weight) : piece.weight == 1 ? value : mix(now, value, piece.weight)
    }

    /// The game has set the entity's transform. While it is told to move, that
    /// is only seen from the next frame on. One given back to an entity that had
    /// none is only seen until then.
    func place(_ transform: Transform) -> Bool {
        guard own != nil, entity?.localTransform != nil else { return false }
        own = transform
        return true
    }


    private func showOpacity(on entity: Entity) {
        let taken = pieces(of: .opacity, taken: true), going = pieces(of: .opacity, taken: false), bare = isBare(.opacity)
        guard taken != nil || going != nil else { baseOpacity = nil; return }
        // One that the game has taken away meanwhile stays away.
        guard bare != nil || entity.opacityComponent != nil else { return }
        if taken == nil, let bare { baseOpacity = bare ? .identity : nil }
        var now = baseOpacity ?? Transform(entity.opacityComponent?.opacity ?? 1)
        for piece in taken ?? [] { add(piece, to: &now) }
        baseOpacity = now
        for piece in going ?? [] { add(piece, to: &now) }
        entity.opacityComponent = OpacityComponent(opacity: now.translation.x)
    }

    private func showJoints(on entity: Entity) {
        let taken = pieces(of: .joints, taken: true), going = pieces(of: .joints, taken: false)
        guard taken != nil || going != nil else { (baseJoints, bindings) = (nil, [:]); return }
        guard let pose = entity.pose, !pose.isLeft, let names = pose.skin?.skin.names.first else { return }
        if taken == nil, let bare = isBare(.joints) { (baseJoints, bindings) = (bare ? [Transform](repeating: .identity, count: names.count) : nil, [:]) }
        if baseJoints?.count != names.count { (baseJoints, bindings) = (pose.transforms[0], [:]) }
        guard var base = baseJoints else { return }
        if let taken, !taken.isEmpty {
            for piece in taken { add(piece, to: &base, names) }
            baseJoints = base
        }
        for piece in going ?? [] { add(piece, to: &base, names) }
        entity.animate(base)
    }

    /// Which of the skeleton's joints each of the clip's is, or -1.
    private func binding(of clip: Clip, _ given: [String], _ names: [String]) -> [Int] {
        if let known = bindings[ObjectIdentifier(clip)] { return known.joints }
        // A game may make a clip each time it plays one.
        if bindings.count >= 16 { bindings = [:] }
        var joints = given.map { names.firstIndex(of: $0) ?? -1 }, taken = Set<Int>()
        // The first of two by one name.
        for index in joints.indices where joints[index] >= 0 && !taken.insert(joints[index]).inserted { joints[index] = -1 }
        bindings[ObjectIdentifier(clip)] = (clip, joints)
        return joints
    }

    private func add(_ piece: Piece, to joints: inout [Transform], _ names: [String]) {
        guard case .joints(let frames, let given, let parts) = piece.clip.content else { return }
        let binding = binding(of: piece.clip, given, names), weight = piece.weight, isAdditive = piece.clip.isAdditive, isWhole = weight == 1 && parts == .all && !isAdditive
        joints.withUnsafeMutableBufferPointer { joints in
            func put(_ value: Transform, _ joint: Int) {
                if isWhole { joints[joint] = value; return }
                let old = joints[joint]
                var value = value
                if parts != .all {
                    let still = isAdditive ? Transform.identity : old
                    if !parts.contains(.scale) { value.scale = still.scale }
                    if !parts.contains(.rotation) { value.rotation = still.rotation }
                    if !parts.contains(.translation) { value.translation = still.translation }
                }
                joints[joint] = isAdditive ? old.followed(by: value, weight) : weight == 1 ? value : mix(old, value, weight)
            }
            switch frames {
            case .track(let track):
                let (from, to, part) = track.place(at: piece.time)
                track.values.withUnsafeBufferPointer { values in
                    for index in binding.indices where binding[index] >= 0 {
                        let first = values[from * track.width + index]
                        put(part == 0 ? first : mix(first, values[to * track.width + index], part), binding[index])
                    }
                }
            case .span(let span):
                let part = span.part(at: piece.time)
                for index in binding.indices where binding[index] >= 0 { put(span.value(index, part, over: joints[binding[index]]), binding[index]) }
            }
        }
    }
}
#endif
