import Foundation
#if SPRITEKIT_SHIM
import RealityKitShim
#else
import AppKit
import RealityKit
import simd
#endif

/// Clips, played step by step on both sides: where they have an entity and its
/// joints, what their controllers say, and which events come of them. Apple's
/// numbers are kept in `Pictures/clips.json`, and the port's tests hold it to
/// them.
///
/// Steps are whole numbers of 16ths: Apple's clock ticks 6000 times a second,
/// and drifts with any others.
@MainActor enum Clips {
    static func measure() throws -> [String: [Float]] {
        var results: [String: [Float]] = [:]
        for (index, kind) in Kind.allCases.enumerated() {
            for seed in 0..<kind.count { results["\(kind) \(seed)"] = try random(kind, UInt64(index * 1000 + seed)) }
        }
        for (name, run) in cases {
            let stage = try Stage()
            try run(stage)
            results[name] = stage.log
        }
        return results
    }

    static func random(_ kind: Kind, _ seed: UInt64) throws -> [Float] {
        var chance = Chance(state: seed)
        return try Stage().random(kind, &chance)
    }

    /// What a run of the random ones is about.
    enum Kind: CaseIterable {
        case timed, viewed, faded, handled, joined, grouped, layered, all, backwards, spanned, moved

        var count: Int { 16 }
    }

    /// SplitMix64.
    struct Chance {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
        mutating func pick<T>(_ values: [T]) -> T { values[Int(next() % UInt64(values.count))] }
        mutating func roll(_ sides: Int) -> Bool { next() % UInt64(sides) == 0 }
        mutating func whole(_ range: ClosedRange<Int>) -> Int { range.lowerBound + Int(next() % UInt64(range.count)) }
    }

    // MARK: By name

    private static func walk(_ from: Float = 0, count: Int = 9, _ change: (inout SampledAnimation<Transform>) -> Void = { _ in }) throws -> AnimationResource {
        var clip = SampledAnimation<Transform>(frames: (0..<count).map { place(from + Float($0), 0.1 * Float($0)) }, frameInterval: 0.125, bindTarget: .transform)
        change(&clip)
        return try .generate(with: clip)
    }

    private static func bend(_ from: Float = 0, _ names: [String] = joints, _ change: (inout SampledAnimation<JointTransforms>) -> Void = { _ in }) throws -> AnimationResource {
        var clip = SampledAnimation<JointTransforms>(
            jointNames: names, frames: (0..<9).map { frame in JointTransforms(names.indices.map { place(from + Float(frame * ($0 + 1)), 0.05 * Float(frame)) }) }, frameInterval: 0.125, bindTarget: .jointTransforms
        )
        change(&clip)
        return try .generate(with: clip)
    }

    private static let cases: [String: @MainActor (Stage) throws -> Void] = [
        "disabled": { stage in
            stage.play(try walk())
            stage.play(try walk(100), transitionDuration: 0.5, blendLayerOffset: 1)
            try stage.steps(14) { step in
                if step == 3 { stage.played[1].pause() }
                if step == 5 { stage.entity.isEnabled = false }
                if step == 8 { stage.entity.isEnabled = true }
            }
        },
        "removed": { stage in
            stage.play(try walk())
            try stage.steps(12) { step in
                if step == 4 { stage.renderer.entities.remove(stage.entity) }
                if step == 7 { stage.renderer.entities.append(stage.entity) }
            }
        },
        "removed while held": { stage in
            stage.play(try walk())
            try stage.steps(12) { step in
                if step == 2 { stage.played[0].pause() }
                if step == 4 { stage.renderer.entities.remove(stage.entity) }
                if step == 7 { stage.renderer.entities.append(stage.entity) }
            }
        },
        "let go": { stage in
            var other: Entity? = Entity()
            if let other {
                stage.renderer.entities.append(other)
                stage.played.append(other.playAnimation(try walk()))
            }
            try stage.steps(3)
            if let other { stage.renderer.entities.remove(other) }
            other = nil
            try stage.steps(3)
        },
        "disabled as it fades": { stage in
            stage.play(try walk())
            try stage.steps(26) { step in
                if step == 3 { stage.played[0].stop(blendOutDuration: 0.5) }
                if step == 6 { stage.entity.isEnabled = false }
                if step == 9 { stage.entity.isEnabled = true }
            }
        },
        "disabled for long as it fades": { stage in
            stage.play(try walk())
            try stage.steps(26) { step in
                if step == 3 { stage.played[0].stop(blendOutDuration: 0.25) }
                if step == 5 { stage.entity.isEnabled = false }
                if step == 14 { stage.entity.isEnabled = true }
            }
        },
        "removed as it fades": { stage in
            stage.play(try walk())
            try stage.steps(26) { step in
                if step == 3 { stage.played[0].stop(blendOutDuration: 0.5) }
                if step == 6 { stage.renderer.entities.remove(stage.entity) }
                if step == 9 { stage.renderer.entities.append(stage.entity) }
            }
        },
        "filled and disabled": { stage in
            stage.play(try walk(count: 3) { $0.fillMode = .forwards })
            try stage.steps(26) { step in
                if step == 9 { stage.entity.isEnabled = false }
                if step == 11 { stage.entity.isEnabled = true }
            }
        },
        "filled and removed": { stage in
            stage.play(try walk(count: 3) { $0.fillMode = .forwards })
            try stage.steps(26) { step in
                if step == 9 { stage.renderer.entities.remove(stage.entity) }
                if step == 11 { stage.renderer.entities.append(stage.entity) }
            }
        },
        "repeated no times": { stage in
            stage.play(try walk(count: 3).repeat(count: 0))
            try stage.steps(20)
        },
        "for no time": { stage in
            stage.play(try walk(count: 3) { $0.trimDuration = 0 })
            try stage.steps(10)
        },
        "over and over for no time": { stage in
            stage.play(try walk(count: 3) { ($0.trimDuration, $0.repeatMode) = (0, .autoReverse) })
            try stage.steps(20)
        },
        "fewer than no times": { stage in
            stage.play(try walk(count: 3).repeat(count: -1))
            try stage.steps(4)
        },
        "no time, then more": { stage in
            stage.play(try .sequence(with: [walk(count: 3) { $0.trimDuration = 0 }, walk(20, count: 3)]))
            try stage.steps(12)
        },
        "some, then no time": { stage in
            stage.play(try .sequence(with: [walk(20, count: 3), walk(count: 3).repeat(count: 0)]))
            try stage.steps(12)
        },
        "no time, viewed": { stage in
            let clip = try walk(count: 3) { $0.trimDuration = 0 }
            stage.play(try .generate(with: AnimationView(source: clip.definition, speed: 0.5)))
            try stage.steps(8)
            stage.play(try clip.repeat())
            try stage.steps(8)
            stage.play(try .group(with: [clip]))
            try stage.steps(8)
        },
        "stopped and disabled": { stage in
            stage.play(try walk())
            try stage.steps(9) { step in
                if step == 3 {
                    stage.played[0].stop()
                    stage.entity.isEnabled = false
                }
                if step == 6 { stage.entity.isEnabled = true }
            }
        },
        "filled, stopped and disabled": { stage in
            stage.play(try walk(count: 3) { $0.fillMode = .forwards })
            try stage.steps(14) { step in
                if step == 9 {
                    stage.played[0].stop()
                    stage.entity.isEnabled = false
                }
                if step == 11 { stage.entity.isEnabled = true }
            }
        },
        "replaced while disabled": { stage in
            stage.play(try walk())
            try stage.steps(12) { step in
                if step == 3 { stage.entity.isEnabled = false }
                if step == 5 { stage.play(try walk(20)) }
                if step == 7 { stage.entity.isEnabled = true }
            }
        },
        "filled, and replaced while disabled": { stage in
            stage.play(try walk(count: 3) { $0.fillMode = .forwards })
            try stage.steps(16) { step in
                if step == 9 { stage.entity.isEnabled = false }
                if step == 11 { stage.play(try walk(20)) }
                if step == 13 { stage.entity.isEnabled = true }
            }
        },
        "faded while disabled": { stage in
            stage.play(try walk())
            try stage.steps(16) { step in
                if step == 3 { stage.entity.isEnabled = false }
                if step == 5 { stage.played[0].stop(blendOutDuration: 0.125) }
                if step == 9 { stage.entity.isEnabled = true }
            }
        },
        "stopped and removed": { stage in
            stage.play(try walk())
            try stage.steps(9) { step in
                if step == 3 {
                    stage.played[0].stop()
                    stage.renderer.entities.remove(stage.entity)
                }
                if step == 6 { stage.renderer.entities.append(stage.entity) }
            }
        },
        "replaced and removed": { stage in
            stage.play(try walk())
            try stage.steps(9) { step in
                if step == 3 {
                    stage.play(try walk(20))
                    stage.renderer.entities.remove(stage.entity)
                }
                if step == 6 { stage.renderer.entities.append(stage.entity) }
            }
        },
        "stopped, freed": { stage in
            var other: Entity? = Entity()
            if let other {
                stage.renderer.entities.append(other)
                stage.played.append(other.playAnimation(try walk()))
            }
            try stage.steps(3)
            stage.played[0].stop()
            if let other { stage.renderer.entities.remove(other) }
            other = nil
            try stage.steps(2)
        },
        "played while away": { stage in
            stage.play(try walk())
            try stage.steps(14) { step in
                if step == 3 {
                    stage.played[0].stop()
                    stage.renderer.entities.remove(stage.entity)
                }
                if step == 5 {
                    stage.play(try walk(20))
                    stage.played[1].time = 0.5
                    stage.played.append(stage.entity.playAnimation(try bend(), blendLayerOffset: 1, startsPaused: true))
                }
                if step == 7 { stage.renderer.entities.append(stage.entity) }
                if step == 9 { stage.played[2].resume() }
            }
        },
        "waiting before its scene": { stage in
            stage.renderer.entities.remove(stage.entity)
            stage.play(try walk())
            stage.played[0].pause()
            stage.played.append(stage.entity.playAnimation(try bend(), blendLayerOffset: 1, startsPaused: true))
            stage.played[1].time = 0.25
            try stage.steps(10) { step in
                if step == 2 { stage.renderer.entities.append(stage.entity) }
                if step == 6 { for each in stage.played { each.resume() } }
            }
        },
        "waiting before the first frame": { stage in
            stage.renderer.entities.remove(stage.entity)
            stage.play(try walk())
            stage.played.append(stage.entity.playAnimation(try bend(), blendLayerOffset: 1, startsPaused: true))
            stage.renderer.entities.append(stage.entity)
            stage.played[0].pause()
            try stage.steps(8) { if $0 == 4 { for each in stage.played { each.resume() } } }
        },
        "paused while away": { stage in
            stage.play(try walk())
            try stage.steps(10) { step in
                if step == 3 { stage.renderer.entities.remove(stage.entity) }
                if step == 5 { stage.played[0].pause() }
                if step == 6 { stage.renderer.entities.append(stage.entity) }
            }
        },
        "played while leaving": { stage in
            stage.play(try walk())
            try stage.steps(12) { step in
                if step == 3 {
                    stage.renderer.entities.remove(stage.entity)
                    stage.play(try walk(20))
                    stage.played[1].time = 0.5
                }
                if step == 6 { stage.renderer.entities.append(stage.entity) }
            }
        },
        "frames of no time": { stage in
            stage.play(try walk(count: 3) { $0.frameInterval = 0 })
            try stage.steps(3)
            stage.play(try walk(20, count: 3) { $0.frameInterval = 0 }.repeat())
            try stage.steps(3)
        },
        "two before a frame": { stage in
            stage.play(try walk())
            stage.play(try walk(20))
            try stage.steps(4)
        },
        "elsewhere": { stage in
            stage.play(try walk())
            let parent = Entity()
            stage.renderer.entities.append(parent)
            try stage.steps(8) { if $0 == 3 { parent.addChild(stage.entity) } }
        },
        "copied": { stage in
            stage.play(try walk())
            try stage.steps(3)
            let copy = stage.entity.clone(recursive: true)
            stage.renderer.entities.append(copy)
            try stage.steps(3)
            stage.write(copy.transform)
        },
        "one after another": { stage in
            let next = try walk(50, count: 3)
            let told = stage.renderer.subscribe(to: AnimationEvents.PlaybackCompleted.self, on: stage.entity) { event in
                if stage.played.count < 4 { stage.play(next) }
            }
            stage.play(try walk(count: 3))
            try stage.steps(30)
            told.cancel()
        },
        "one after another's": { stage in
            let next = try walk(50, count: 3), other = Entity()
            stage.renderer.entities.append(other)
            let told = stage.renderer.subscribe(to: AnimationEvents.PlaybackCompleted.self, on: stage.entity) { _ in
                if stage.played.count < 2 { stage.played.append(other.playAnimation(next)) }
            }
            stage.play(try walk(count: 3))
            try stage.steps(16) { _ in stage.write(other.transform) }
            told.cancel()
        },
        "two at once": { stage in
            stage.play(try walk())
            stage.play(try bend(), transitionDuration: 0.25)
            try stage.steps(20) { step in
                if step == 4 { stage.play(try walk(100), transitionDuration: 0.25) }
                if step == 8 { stage.play(try bend(-50)) }
            }
        },
        "all stopped": { stage in
            stage.play(try walk())
            stage.play(try bend())
            try stage.steps(8) { if $0 == 4 { stage.entity.stopAllAnimations() } }
        },
        "some joints": { stage in
            stage.play(try bend(3, ["foot", "none", "hip", "foot"]))
            try stage.steps(12)
        },
        "some parts": { stage in
            stage.play(try bend { ($0.isScaleAnimated, $0.isTranslationAnimated) = (false, false) })
            try stage.steps(6)
        },
        "in a sequence": { stage in
            stage.play(try .sequence(with: [walk(count: 3), walk(20, count: 3) { $0.fillMode = .both }, bend { $0.fillMode = .forwards }]))
            try stage.steps(30)
        },
        "in a group": { stage in
            stage.play(try .group(with: [walk(), bend(), walk(20, count: 6) { $0.delay = 0.5 }]))
            try stage.steps(24)
        },
        "repeated": { stage in
            stage.play(try walk(count: 3).repeat())
            stage.play(try bend().repeat(count: 2))
            try stage.steps(44)
        },
        "placed": { stage in
            stage.play(try walk())
            try stage.steps(6) { if $0 == 3 { stage.entity.position.x = 77 } }
        },
        "moved, eased": { stage in
            for timing in timings {
                stage.move(to: place(20, 0.5, 2), for: 1, timing)
                try stage.steps(18)
                stage.entity.transform = place(0)
            }
        },
        "moved in the world": { stage in
            let parent = Entity()
            (parent.position, parent.scale, parent.orientation) = (V3(5, 6, 7), V3(1, 2, 1), simd_quatf(angle: 0.5, axis: V3(0, 0, 1)))
            stage.renderer.entities.append(parent)
            parent.addChild(stage.entity)
            stage.move(to: place(20, 0.5, 2), for: 0.25)
            try stage.steps(6)
            stage.played.append(stage.entity.move(to: place(2).matrix, relativeTo: parent, duration: 0.25, timingFunction: .linear))
            try stage.steps(6)
            stage.played.append(stage.entity.move(to: place(2, 0.25), relativeTo: stage.entity, duration: 0.25))
            try stage.steps(6)
        },
        "moved and placed": { stage in
            stage.move(to: place(10, 0.5), for: 0.5)
            stage.entity.position.x = 50
            try stage.steps(11) { step in
                if step == 3 {
                    stage.entity.position.x = 30
                    stage.write(stage.entity.transform)
                }
            }
        },
        "moved again": { stage in
            stage.move(to: place(10), for: 0.5)
            stage.move(to: place(20), for: 0.5)
            try stage.steps(11) { if $0 == 3 { stage.move(to: place(0), for: 0.25) } }
        },
        "moved and stopped": { stage in
            stage.move(to: place(10), for: 0.5)
            try stage.steps(6) { if $0 == 3 { stage.played[0].stop() } }
            stage.move(to: place(20), for: 0.5)
            stage.played[1].stop()
            try stage.steps(2)
        },
        "moved, faded and placed": { stage in
            stage.move(to: place(10), for: 0.5)
            try stage.steps(20) { step in
                if step == 3 { stage.played[0].stop(blendOutDuration: 0.125) }
                if step == 9 { stage.entity.position.x = 30 }
                if step == 12 { stage.move(to: place(20), for: 0.125) }
                if step == 17 { stage.entity.position.x = 40 }
            }
        },
        "moved as a clip plays": { stage in
            stage.play(try walk())
            try stage.steps(24) { step in
                if step == 2 { stage.move(to: place(50), for: 0.25) }
                if step == 20 { stage.entity.position.x = 30 }
            }
        },
        "played as it moves": { stage in
            stage.move(to: place(50), for: 1)
            try stage.steps(24) { step in
                if step == 2 { stage.play(try walk(count: 5), transitionDuration: 0.125) }
                if step == 4 { stage.entity.position.x = 30 }
            }
        },
        "moved for no time": { stage in
            stage.move(to: place(50), for: 0)
            try stage.steps(3)
            stage.move(to: place(30), for: -1)
            try stage.steps(3)
        },
        "moved in no scene": { stage in
            stage.renderer.entities.remove(stage.entity)
            stage.move(to: place(50), for: 0.25)
            stage.note()
            stage.renderer.entities.append(stage.entity)
            try stage.steps(3)
        },
        "moved, disabled and removed": { stage in
            stage.move(to: place(50), for: 0.5)
            try stage.steps(26) { step in
                if step == 3 { stage.entity.isEnabled = false }
                if step == 5 { stage.entity.isEnabled = true }
                if step == 9 { stage.renderer.entities.remove(stage.entity) }
                if step == 12 { stage.renderer.entities.append(stage.entity) }
            }
        },
        "moved, its transform removed": { stage in
            stage.move(to: place(50), for: 0.5)
            try stage.steps(6) { if $0 == 3 { stage.entity.components.remove(Transform.self) } }
        },
        "moved, its transform back": { stage in
            stage.move(to: place(50), for: 0.5)
            try stage.steps(10) { step in
                if step == 2 { stage.entity.components.remove(Transform.self) }
                if step == 4 {
                    stage.entity.components.set(place(20, 0.5, 2))
                    stage.note()
                }
            }
        },
        "moved to no size and back": { stage in
            stage.move(to: place(20, 0.5, 0), for: 0.25)
            try stage.steps(6)
            stage.move(to: place(0, 1, 2), for: 0.25)
            try stage.steps(6)
        },
        "moved, facing": { stage in
            stage.move(to: place(50), for: 0.5)
            try stage.steps(10) { if $0 == 3 { stage.entity.look(at: V3(30, 5, 0), from: V3(30, 0, 0), relativeTo: nil) } }
        },
        "moved, away and placed": { stage in
            for isBack in [false, true] {
                stage.move(to: place(20, 0.5, 2), for: 0.5)
                try stage.steps(8) { step in
                    guard step == 3 else { return }
                    stage.entity.position.y = 3
                    stage.renderer.entities.remove(stage.entity)
                    stage.note()
                    stage.entity.position.x = 40
                    stage.entity.scale = V3(3, 3, 3)
                    stage.note()
                    if isBack { stage.renderer.entities.append(stage.entity) }
                }
                if !isBack { stage.renderer.entities.append(stage.entity) }
            }
        },
        "to other parents": { stage in
            let parents = [Entity(), Entity()]
            (parents[0].position.y, parents[1].position.y) = (1, 2)
            stage.renderer.entities.append(contentsOf: parents)
            for isMoved in [true, false] {
                if isMoved { stage.move(to: place(20, 0.5, 2), for: 1) } else { stage.play(try walk()) }
                try stage.steps(20) { step in
                    switch step {
                    case 2: parents[0].addChild(stage.entity)
                    case 4: parents[1].addChild(stage.entity, preservingWorldTransform: true)
                    case 6: stage.renderer.entities.append(stage.entity)
                    case 8: parents[0].addChild(stage.entity)
                    case 10:
                        stage.entity.removeFromParent()
                        stage.note()
                        parents[1].addChild(stage.entity)
                    case 12:
                        stage.renderer.entities.remove(parents[1])
                        stage.note()
                    case 14: stage.renderer.entities.append(parents[1])
                    default: return
                    }
                    stage.note()
                }
            }
        },
        "taken away on hearing of it": { stage in
            for isMoved in [true, false] {
                for event in 0..<3 {
                    for (isBack, isPlaced) in [(false, false), (true, false), (false, true)] {
                        if isMoved { stage.move(to: place(20, 0.5, 2), for: 0.125) } else { stage.play(try walk(count: 3)) }
                        var isDone = false
                        @MainActor func hear() {
                            guard !isDone else { return }
                            isDone = true
                            stage.renderer.entities.remove(stage.entity)
                            if isPlaced { stage.entity.position.x = 60 }
                            stage.write(stage.entity.transform)
                            if isBack { stage.renderer.entities.append(stage.entity) }
                        }
                        let subscription: Any = switch event {
                        case 0: stage.renderer.subscribe(to: AnimationEvents.PlaybackStarted.self) { _ in hear() }
                        case 1: stage.renderer.subscribe(to: AnimationEvents.PlaybackCompleted.self) { _ in hear() }
                        default: stage.renderer.subscribe(to: AnimationEvents.PlaybackTerminated.self) { _ in hear() }
                        }
                        try stage.steps(8)
                        if !isBack { stage.renderer.entities.append(stage.entity) }
                        try stage.steps(8)
                        withExtendedLifetime(subscription) {}
                        stage.entity.stopAllAnimations()
                        try stage.steps(1)
                        stage.entity.transform = place(0)
                    }
                }
            }
        },
        "others taken away on hearing of it": { stage in
            typealias Act = @MainActor (_ first: Entity, _ other: Entity, _ next: AnimationResource) -> Void
            let renderer = stage.renderer, parent = Entity(), next = try walk(30, count: 4)
            renderer.entities.append(parent)
            let acts: [Act] = [
                { first, _, next in renderer.entities.remove(first); renderer.entities.append(first); first.playAnimation(next) },
                { first, _, next in renderer.entities.remove(first); first.playAnimation(next); renderer.entities.append(first) },
                { first, _, next in first.playAnimation(next); renderer.entities.remove(first); renderer.entities.append(first) },
                { _, other, _ in renderer.entities.remove(other); renderer.entities.append(other) },
                { _, other, _ in parent.addChild(other); renderer.entities.append(other); other.removeFromParent(); parent.addChild(other) },
                { _, other, _ in renderer.entities.remove(other); parent.addChild(other) },
                { _, other, next in other.playAnimation(next) },
                { first, other, _ in renderer.entities.removeAll { $0 === first || $0 === other }; other.transform = place(5) },
            ]
            for isMoved in [false, true] {
                for (isOver, act) in [false, true].flatMap({ isOver in acts.map { (isOver, $0) } }) {
                    let first = Entity(), other = Entity()
                    renderer.entities.append(contentsOf: [first, other])
                    if isMoved {
                        first.move(to: place(10), relativeTo: nil, duration: 0.125, timingFunction: .linear)
                        other.move(to: place(20), relativeTo: nil, duration: 0.5, timingFunction: .linear)
                    } else {
                        first.playAnimation(try walk(count: 2))
                        other.playAnimation(try walk(10, count: 5))
                    }
                    var isDone = false
                    @MainActor func hear(_ entity: Entity?) {
                        guard entity === first, !isDone else { return }
                        isDone = true
                        act(first, other, next)
                    }
                    let subscription: Any = isOver
                        ? renderer.subscribe(to: AnimationEvents.PlaybackTerminated.self) { hear($0.playbackController.entity) }
                        : renderer.subscribe(to: AnimationEvents.PlaybackCompleted.self) { hear($0.playbackController.entity) }
                    for _ in 0..<18 {
                        try stage.step()
                        stage.write(first.transform)
                        stage.write(other.transform)
                    }
                    withExtendedLifetime(subscription) {}
                    first.removeFromParent()
                    other.removeFromParent()
                    renderer.entities.removeAll { $0 === first || $0 === other }
                }
            }
        },
        "all taken away at once": { stage in
            let some = (0..<3).map { _ in Entity() }
            stage.renderer.entities.append(contentsOf: some)
            for one in some { one.playAnimation(try walk()) }
            try stage.steps(1)
            let subscription = stage.renderer.subscribe(to: AnimationEvents.PlaybackTerminated.self) { event in
                if event.playbackController.entity === some[2] { stage.renderer.entities.remove(some[0]) }
            }
            stage.renderer.entities.removeAll()
            stage.log.append(Float(stage.renderer.entities.count))
            try stage.steps(1)
            withExtendedLifetime(subscription) {}
        },
        "taken away before it moved": { stage in
            stage.play(try walk(count: 2))
            var isDone = false
            let subscription = stage.renderer.subscribe(to: AnimationEvents.PlaybackCompleted.self) { _ in
                guard !isDone else { return }
                isDone = true
                stage.renderer.entities.remove(stage.entity)
                stage.entity.stopAllAnimations()
            }
            for step in 0..<8 {
                if step == 4 { stage.move(to: place(50), for: 0.25) }
                try stage.renderer.update(1.0 / 16)
            }
            stage.renderer.entities.append(stage.entity)
            stage.entity.transform = place(0)
            stage.move(to: place(10), for: 0.25)
            try stage.steps(8)
            withExtendedLifetime(subscription) {}
        },
        "placed on hearing of the end": { stage in
            stage.move(to: place(20), for: 0.125)
            let subscription = stage.renderer.subscribe(to: AnimationEvents.PlaybackCompleted.self) { _ in
                stage.entity.position.x = 60
                stage.write(stage.entity.transform)
            }
            try stage.steps(6)
            withExtendedLifetime(subscription) {}
        },
        "copied as it moves": { stage in
            stage.move(to: place(50), for: 0.5)
            try stage.steps(3)
            let copy = stage.entity.clone(recursive: true)
            stage.renderer.entities.append(copy)
            try stage.steps(3)
            stage.write(copy.transform)
        },
        "to more than all of it": { stage in
            stage.play(try .generate(with: FromToByAnimation<Float>(from: 0.5, to: 3, duration: 0.25, bindTarget: .opacity)))
            try stage.steps(6)
            stage.entity.components.set(OpacityComponent(opacity: 7))
            try stage.steps(1)
        },
        "its opacity removed": { stage in
            stage.entity.components.set(OpacityComponent(opacity: 0.5))
            stage.play(try .generate(with: SampledAnimation<Float>(frames: [0, 1, 0.5], frameInterval: 0.125, bindTarget: .opacity)))
            try stage.steps(8) { step in
                if step == 2 { stage.entity.components.set(OpacityComponent(opacity: 0.25)) }
                if step == 4 { stage.entity.components.remove(OpacityComponent.self) }
            }
        },
        "a number for a transform": { stage in
            stage.play(try .generate(with: SampledAnimation<Float>(frames: [0, 1, 0.5], frameInterval: 0.125, bindTarget: .transform)))
            stage.play(try .generate(with: FromToByAnimation<Transform>(from: place(0), to: place(1), duration: 0.25, bindTarget: .opacity)))
            try stage.steps(3)
        },
    ]

    static let timings: [AnimationTimingFunction] = [
        .default, .linear, .easeIn, .easeOut, .easeInOut, .cubicBezier(controlPoint1: SIMD2(0.2, 0.9), controlPoint2: SIMD2(0.7, -0.4)),
    ]

    nonisolated static let joints = ["hip", "knee", "foot"]

    static func place(_ x: Float, _ turn: Float = 0, _ size: Float = 1) -> Transform {
        Transform(scale: V3(size, size, size), rotation: simd_quatf(angle: turn, axis: V3(0, 0, 1)), translation: V3(x, 0, 0))
    }

    /// An entity in a renderer, with what is told of it written down.
    @MainActor final class Stage {
        let renderer: RealityRenderer
        let entity: ModelEntity
        var played: [AnimationPlaybackController] = []
        var log: [Float] = []
        private var told: [Float] = []
        private var subscriptions: [Any] = []

        init() throws {
            renderer = try RealityRenderer()
            var part = MeshResource.Part(id: "part", materialIndex: 0)
            part.positions = .init([V3(0, 0, 0), V3(1, 0, 0), V3(0, 1, 0)])
            part.triangleIndices = .init([0, 1, 2])
            part.skeletonID = "leg"
            part.jointInfluences = .init(influences: .init((0..<3).map { MeshJointInfluence(jointIndex: $0, weight: 1) }), influencesPerVertex: 1)
            var contents = MeshResource.Contents()
            contents.models = [.init(id: "model", parts: [part])]
            contents.skeletons = .init([MeshResource.Skeleton(id: "leg", joints: joints.enumerated().map { index, name in
                .init(name: name, parentIndex: index == 0 ? nil : index - 1, inverseBindPoseMatrix: Transform().matrix, restPoseTransform: place(Float(10 * (index + 1)), 0.1, 2))
            })])
            entity = ModelEntity(mesh: try .generate(from: contents), materials: [])
            entity.transform = place(-9, 0.3, 0.5)
            renderer.entities.append(entity)
            subscriptions = [
                renderer.subscribe(to: AnimationEvents.PlaybackStarted.self) { [unowned self] in tell(1, $0.playbackController) },
                renderer.subscribe(to: AnimationEvents.PlaybackLooped.self) { [unowned self] in tell(2, $0.playbackController) },
                renderer.subscribe(to: AnimationEvents.PlaybackCompleted.self) { [unowned self] in tell(3, $0.playbackController) },
                renderer.subscribe(to: AnimationEvents.PlaybackTerminated.self) { [unowned self] in tell(4, $0.playbackController) },
            ]
        }

        private func tell(_ event: Float, _ controller: AnimationPlaybackController) {
            told.append(event * 10 + Float(played.firstIndex(of: controller) ?? 9))
        }

        func write(_ transform: Transform) {
            let turn = transform.rotation.vector
            log += [transform.translation.x, transform.translation.y, transform.scale.x, 2 * asin(turn.w < 0 ? -turn.z : turn.z)]
        }

        func note() {
            write(entity.transform)
            for joint in entity.jointTransforms { write(joint) }
            if let opacity = entity.components[OpacityComponent.self] { log.append(opacity.opacity) }
            for each in played {
                let duration = Float(each.duration)
                log += [Float(each.time), duration.isFinite ? duration : -1]
                log.append([each.isPlaying, each.isPaused, each.isComplete, each.isStopped, each.isValid].reduce(0) { $0 * 2 + ($1 ? 1 : 0) })
            }
        }

        func step(_ time: Double = 1.0 / 16) throws {
            try renderer.update(time)
            note()
            // In one step, only which.
            log.append(-100)
            log += told.sorted()
            told = []
            log.append(-200)
        }

        func play(_ clip: AnimationResource, transitionDuration: TimeInterval = 0, blendLayerOffset: Int = 0) {
            played.append(entity.playAnimation(clip, transitionDuration: transitionDuration, blendLayerOffset: blendLayerOffset))
        }

        func move(to place: Transform, for duration: TimeInterval, _ timing: AnimationTimingFunction = .linear) {
            played.append(entity.move(to: place, relativeTo: nil, duration: duration, timingFunction: timing))
        }

        func steps(_ count: Int, _ before: (Int) throws -> Void = { _ in }) throws {
            for index in 0..<count {
                try before(index)
                try step()
            }
        }

        // MARK: At random

        func random(_ kind: Kind, _ chance: inout Chance) throws -> [Float] {
            let steps = 40, isWhole = kind == .all
            var plays: Set<Int> = [chance.pick([0, 0, 1])]
            if [.faded, .layered, .all, .spanned, .moved].contains(kind) { for _ in 0..<chance.whole(1...3) { plays.insert(chance.whole(1...24)) } }
            let fading: Set<Kind> = [.faded, .layered, .all, .backwards, .spanned], handling: Set<Kind> = [.handled, .all, .backwards, .moved]
            for step in 0..<steps {
                if kind == .moved, chance.roll(8) { entity.position.x = Float(chance.whole(-20...20)) }
                if kind == .moved, plays.contains(step), !chance.roll(4) {
                    played.append(entity.move(to: place(Float(chance.whole(-20...20)), Float(chance.whole(-30...30)) / 20, Float(chance.whole(2...8)) / 4), relativeTo: chance.pick([nil, nil, entity]), duration: Double(chance.whole(1...16)) / 16, timingFunction: timing(&chance)))
                } else if plays.contains(step) {
                    let definition = try clip(kind, &chance), clip = try AnimationResource.generate(with: definition)
                    let fades = fading.contains(kind) || kind == .joined && (definition as? SampledAnimation<JointTransforms>)?.isWhole == true && chance.roll(2)
                    let transition = fades ? Double(chance.pick([0, 4, 8, 16, 24])) / 32 : 0
                    let layer = [.layered, .all, .spanned].contains(kind) ? chance.pick([0, 0, 1, 2]) : 0
                    let handoff: AnimationHandoffType = fades ? chance.pick([.default, .default, .compose, .snapshotAndReplace(), .replace(), .snapshotAndReplace(applyToAllLayers: false), .replace(applyToAllLayers: false)]) : .default
                    played.append(entity.playAnimation(clip, transitionDuration: transition, blendLayerOffset: layer, startsPaused: handling.contains(kind) && chance.roll(6), handoffType: handoff))
                    if fading.contains(kind), chance.roll(3) { played[played.count - 1].blendFactor = chance.pick([0, 0.25, 0.5, 0.75]) }
                }
                if handling.contains(kind), chance.roll(kind == .backwards ? 4 : 6), let controller = played.randomElement(&chance) { handle(controller, kind, &chance) }
                try self.step([.handled, .grouped, .all, .backwards, .spanned, .moved].contains(kind) ? 1.0 / 16 : chance.pick([1.0 / 16, 1.0 / 16, 1.0 / 8]))
            }
            return log
        }

        private func handle(_ controller: AnimationPlaybackController, _ kind: Kind, _ chance: inout Chance) {
            let what = kind == .backwards && chance.roll(2) ? 7 : chance.whole(0...7)
            switch what {
            case 0, 1: controller.pause()
            case 2, 3: controller.resume()
            case 4: controller.stop()
            case 5: controller.stop(blendOutDuration: Double(chance.whole(1...8)) / 16)
            case 6: controller.time = Double(chance.whole(0...max(0, Int(min(controller.duration, 2) * 16) - 1))) / 16
            default: controller.speed = kind == .backwards ? chance.pick([-1, -2, -0.5, 1]) : chance.pick([0.5, 2, 1, 0])
            }
        }

        private func clip(_ kind: Kind, _ chance: inout Chance) throws -> any AnimationDefinition {
            switch kind {
            case .timed: return timed(sampled(kind, &chance), &chance)
            case .backwards: return chance.roll(2) ? timed(sampled(kind, &chance), &chance) : sampled(kind, &chance)
            case .spanned: return chance.roll(4) ? timed(span(&chance), &chance) : span(&chance)
            case .moved: return chance.roll(2) ? span(&chance) : sampled(kind, &chance)
            case .viewed:
                var clip: any AnimationDefinition = chance.roll(2) ? timed(sampled(kind, &chance), &chance) : sampled(kind, &chance)
                for _ in 0..<chance.whole(1...2) { clip = view(of: clip, &chance) }
                return clip
            case .grouped, .all:
                guard kind == .grouped || chance.roll(3) else { return chance.roll(3) ? timed(sampled(kind, &chance), &chance) : sampled(kind, &chance) }
                let all = (0..<chance.whole(1...3)).map { _ in chance.roll(3) ? timed(sampled(kind, isAlone: false, &chance), isAlone: false, &chance) : sampled(kind, isAlone: false, &chance) }
                if kind == .all || chance.roll(2) { return try AnimationResource.sequence(with: all.map { try .generate(with: $0) }).definition }
                let group = AnimationGroup(group: all)
                return chance.roll(3) ? timed(group, &chance) : group
            default: return sampled(kind, &chance)
            }
        }

        private func timing(_ chance: inout Chance) -> AnimationTimingFunction {
            chance.pick(timings + [.linear])
        }

        /// From one to another of what an entity has.
        private func span(_ chance: inout Chance) -> any AnimationDefinition {
            func some<T>(_ value: T, _ chance: inout Chance) -> T? { chance.roll(2) ? value : nil }
            func place(_ chance: inout Chance) -> Transform { Clips.place(Float(chance.whole(-20...20)), Float(chance.whole(-20...20)) / 20, Float(chance.whole(2...8)) / 4) }
            func leg(_ chance: inout Chance) -> JointTransforms { JointTransforms([place(&chance), place(&chance), place(&chance)]) }
            func part(_ chance: inout Chance) -> Float { Float(chance.whole(0...8)) / 8 }
            let duration = Double(chance.whole(1...16)) / 16, timing = timing(&chance), isAdditive = chance.roll(4)
            switch chance.whole(0...2) {
            case 0:
                return FromToByAnimation<Transform>(
                    from: some(place(&chance), &chance), to: some(place(&chance), &chance), by: some(place(&chance), &chance), duration: duration, timing: timing, isAdditive: isAdditive, bindTarget: .transform
                )
            case 1:
                return FromToByAnimation<JointTransforms>(
                    jointNames: joints, from: some(leg(&chance), &chance), to: some(leg(&chance), &chance), by: some(leg(&chance), &chance), duration: duration, timing: timing, isAdditive: isAdditive, bindTarget: .jointTransforms
                )
            default:
                return FromToByAnimation<Float>(
                    from: some(part(&chance), &chance), to: some(part(&chance), &chance), by: some(part(&chance), &chance), duration: duration, timing: timing, isAdditive: isAdditive, bindTarget: .opacity
                )
            }
        }

        private func sampled(_ kind: Kind, isAlone: Bool = true, _ chance: inout Chance) -> any AnimationDefinition {
            let count = chance.whole(1...8), from = Float(chance.whole(-20...20))
            var values: [Transform] = []
            for _ in 0..<count * 3 { values.append(place(from + Float(chance.whole(-4...4)), Float(chance.whole(-30...30)) / 20, Float(chance.whole(2...8)) / 4)) }
            let tween = !isAlone || kind == .grouped ? .linear : chance.pick([TweenMode.linear, .linear, .hold]), interval = tween == .hold ? 0.071 : Float(chance.pick([1, 2, 2, 4])) / 16
            let isAdditive = isAlone && [.layered, .all, .joined].contains(kind) && chance.roll(4), layer = Int32([.layered, .grouped, .all].contains(kind) && chance.roll(4) ? 1 : 0)
            if [.joined, .layered, .all].contains(kind) || kind == .grouped && chance.roll(2) {
                var clip = SampledAnimation<JointTransforms>(
                    jointNames: joints, frames: (0..<count).map { JointTransforms(values[$0 * 3..<$0 * 3 + 3]) }, tweenMode: tween, frameInterval: interval, isAdditive: isAdditive,
                    bindTarget: .jointTransforms, blendLayer: layer
                )
                // Apple's draws the parts a clip leaves out towards none at all
                // while it isn't there as a whole, or is added.
                if kind == .joined && !isAdditive {
                    if chance.roll(4) { clip.isScaleAnimated = false }
                    if chance.roll(4) { clip.isRotationAnimated = false }
                    if chance.roll(4) { clip.isTranslationAnimated = false }
                }
                return clip
            }
            return SampledAnimation<Transform>(frames: Array(values.prefix(count)), tweenMode: tween, frameInterval: interval, isAdditive: isAdditive, bindTarget: .transform, blendLayer: layer)
        }

        private func timed(_ clip: any AnimationDefinition, isAlone: Bool = true, isNested: Bool = false, _ chance: inout Chance) -> any AnimationDefinition {
            func some(_ low: Int, _ high: Int) -> Double { Double(chance.whole(low...high)) / 16 }
            var clip = clip
            // Something is always left of it.
            let length = clip.duration.isFinite ? Int(clip.duration * 16) : 16
            if !isNested, chance.roll(4), length > 1 { clip.trimStart = some(0, length - 1) }
            if isNested {
                // No more than one thing of one that has its own.
                switch chance.whole(0...3) {
                case 0: clip.delay = some(0, 8)
                case 1: clip.speed = chance.pick([0.5, 2, 4])
                case 2: clip.repeatMode = chance.pick([.repeat, .autoReverse, .cumulative])
                default: clip.trimDuration = some(1, 30)
                }
                return clip
            }
            if chance.roll(4) { clip.trimEnd = (clip.trimStart ?? 0) + some(1, 20) }
            if chance.roll(4) { clip.trimDuration = some(1, 30) }
            if chance.roll(4) { clip.offset = some(-6, 10) }
            if chance.roll(4) { clip.delay = some(0, 8) }
            if chance.roll(4) { clip.speed = isAlone ? chance.pick([0.5, 2, -1, -2, 4]) : -1 }
            if chance.roll(3) { clip.repeatMode = chance.pick([.repeat, .autoReverse, .cumulative]) }
            if chance.roll(4) { clip.fillMode = chance.pick([.forwards, .both, .backwards]) }
            return clip
        }

        private func view(of clip: any AnimationDefinition, _ chance: inout Chance) -> any AnimationDefinition {
            timed(AnimationView(source: clip), isNested: !(clip is SampledAnimation<Transform>), &chance)
        }
    }
}

extension SampledAnimation where Value == JointTransforms {
    fileprivate var isWhole: Bool { isScaleAnimated && isRotationAnimated && isTranslationAnimated }
}

extension Array {
    fileprivate func randomElement(_ chance: inout Clips.Chance) -> Element? { isEmpty ? nil : chance.pick(self) }
}
