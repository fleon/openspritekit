@testable import RealityKitShim
@testable import RealityParity
import Testing

struct ClipTests {
    /// Runs in which Apple's does what the port leaves alone
    /// (`Docs/RealityKit.md`, "Not matched").
    private static let odd: Set<String> = ["grouped 8", "viewed 1", "faded while disabled", "backwards 1", "backwards 2", "backwards 5", "backwards 14"]

    /// Clips stepped through, against Apple's numbers for the same steps.
    @Test func matchApple() throws {
        let apple = try AppleNumbers.load("clips.json", as: [String: [Float]].self)
        let port = try Clips.measure()
        #expect(apple.keys.sorted() == port.keys.sorted())
        for (name, numbers) in apple.sorted(by: { $0.key < $1.key }) {
            let mine = port[name] ?? [], isAlike = numbers.count == mine.count && zip(numbers, mine).allSatisfy { abs($0 - $1) <= 4e-3 * max(1, abs($0)) }
            #expect(isAlike != Self.odd.contains(name), "\(name): \(Self.firstOff(numbers, mine))")
        }
    }

    /// Joints are found by name again for another mesh.
    @Test func anotherMeshIsBoundAfresh() throws {
        let renderer = try RealityRenderer(), model = ModelEntity(mesh: try Self.chain(["a", "b", "c"]), materials: [])
        renderer.entities.append(model)
        let clip = try Self.clip(["a", "b", "c"], [1, 2, 3])
        for (names, expected) in [(["c"], [3]), (["c", "a", "b"], [3, 1, 2]), (["b", "a"], [2, 1])] as [([String], [Float])] {
            let playing = model.playAnimation(clip, blendLayerOffset: 1)
            try renderer.update(0.1)
            playing.stop()
            try renderer.update(0.1)
            model.model?.mesh = try Self.chain(names)
            // One that was drawn takes no pose until it is again.
            model.pose?.isHeld = false
            model.playAnimation(clip, blendLayerOffset: 1)
            try renderer.update(0.1)
            #expect(model.jointTransforms.map(\.translation.x) == expected)
            model.stopAllAnimations()
            try renderer.update(0.1)
        }
    }

    /// Poses a clip made that nobody read go with the component.
    @Test func theComponentGoesUnread() throws {
        let renderer = try RealityRenderer(), model = ModelEntity(mesh: try Self.chain(["a"]), materials: [])
        renderer.entities.append(model)
        model.playAnimation(try Self.clip(["a"], [1]))
        try renderer.update(0.1)
        model.components.remove(SkeletalPosesComponent.self)
        #expect(!model.components.has(SkeletalPosesComponent.self))
        _ = model.jointTransforms
        try renderer.update(0.1)
        #expect(model.jointTransforms[0].translation.x == 1)
    }

    /// A pose that a clip holds still is worked out once.
    @Test func whatIsHeldStillIsNotWorkedOutAgain() throws {
        let renderer = try RealityRenderer(), model = ModelEntity(mesh: try Self.chain(["a"]), materials: [])
        renderer.entities.append(model)
        model.playAnimation(try Self.clip(["a"], [1, 2]), startsPaused: true)
        try renderer.update(0.1)
        #expect(model.pose?.isStale == true)
        model.pose?.isStale = false
        try renderer.update(0.1)
        #expect(model.pose?.isStale == false)
    }

    /// Out of a scene no frame comes to drop the clips that others replaced.
    @Test func clipsOutOfASceneDoNotPileUp() throws {
        struct Weak { weak var it: AnimationPlaybackController? }
        let model = Entity(), clip = try AnimationResource.generate(with: SampledAnimation<Transform>(frames: [Transform()], bindTarget: .transform))
        let played = (0..<200).map { _ in Weak(it: model.playAnimation(clip)) }
        #expect(played.count { $0.it != nil } <= 17)
        #expect(played.last?.it?.isValid == true)
    }

    @Test func aCancelledSubscriptionLetsGo() throws {
        final class Listener { var subscription: EventSubscription? }
        let renderer = try RealityRenderer()
        weak var gone: Listener?
        do {
            let listener = Listener()
            listener.subscription = renderer.subscribe(to: AnimationEvents.PlaybackStarted.self) { _ in _ = listener.subscription }
            gone = listener
            listener.subscription?.cancel()
        }
        #expect(gone == nil)
    }

    /// What goes with the handler may cancel it too.
    @Test func cancellingTwiceAtOnceIsFine() throws {
        final class Holder {
            var subscription: EventSubscription?
            deinit { subscription?.cancel() }
        }
        let renderer = try RealityRenderer(), subscription: EventSubscription
        weak var gone: Holder?
        do {
            let holder = Holder()
            subscription = renderer.subscribe(to: AnimationEvents.PlaybackStarted.self) { _ in _ = holder }
            holder.subscription = subscription
            gone = holder
        }
        subscription.cancel()
        #expect(gone == nil)
    }

    /// Whoever listens to one entity hears of its end, too.
    @Test func theEndOfWhatIsGoneIsTold() throws {
        let renderer = try RealityRenderer(), clip = try AnimationResource.generate(with: SampledAnimation<Transform>(frames: [Transform(), Transform()], frameInterval: 1, bindTarget: .transform))
        var entity: Entity? = Entity(), ended = 0
        let subscription = renderer.subscribe(to: AnimationEvents.PlaybackTerminated.self, on: entity) { _ in ended += 1 }
        defer { subscription.cancel() }
        if let entity {
            renderer.entities.append(entity)
            entity.playAnimation(clip)
        }
        try renderer.update(0.1)
        if let entity { renderer.entities.remove(entity) }
        entity = nil
        try renderer.update(0.1)
        #expect(ended == 1)
    }

    /// Two that are played on, under one root, and what is to be done as the
    /// first is heard to have ended.
    private final class Pair {
        let renderer: RealityRenderer, parent = Entity(), other = Entity()
        var first: Entity? = Entity(), second: Entity? = Entity()
        var told: [EventSubscription] = [], ended: [String] = []

        init(_ act: @escaping @MainActor (Pair) -> Void) throws {
            renderer = try RealityRenderer()
            for entity in [parent, other] { renderer.entities.append(entity) }
            let clip = try AnimationResource.generate(with: SampledAnimation<Transform>(frames: (0..<3).map { Transform(translation: V3(Float($0), 0, 0)) }, frameInterval: 0.1, bindTarget: .transform))
            for (entity, name) in [(first, "first"), (second, "second")] {
                guard let entity else { continue }
                entity.name = name
                parent.addChild(entity)
                entity.playAnimation(name == "first" ? clip : clip.repeat())
            }
            told.append(renderer.subscribe(to: AnimationEvents.PlaybackTerminated.self) { [weak self] event in
                guard let self else { return }
                let name = event.playbackController.entity?.name ?? "gone"
                ended.append(name)
                if name == "first" { act(self) }
            })
            try renderer.update(0.1)
        }

        deinit { for each in told { each.cancel() } }
    }

    /// As on Apple, all under it are heard of first, and it leaves after.
    @Test func whatLeavesIsHeardOfWhereItWas() throws {
        // Put back in its place while it is there still: that does nothing.
        let back = try Pair { $0.renderer.entities.append($0.parent) }
        back.renderer.entities.remove(back.parent)
        #expect(back.ended == ["first", "second"])
        #expect(back.renderer.entities.count == 1)
        // What was put somewhere else before its turn has ended for good.
        let moved = try Pair { pair in pair.second.map { pair.other.addChild($0) } }
        moved.renderer.entities.remove(moved.parent)
        for _ in 0..<3 { try moved.renderer.update(0.1) }
        #expect(moved.ended == ["first", "second"])
        #expect(moved.second?.parent === moved.other)
        // Taken away one by one, it has only moved.
        let children = try Pair { pair in pair.second.map { pair.other.addChild($0) } }
        children.parent.children.removeAll()
        #expect(children.ended == ["first"])
        #expect(children.second?.parent === children.other)
        // What is added meanwhile goes too.
        let added = try Pair { $0.renderer.entities.append(Entity()) }
        added.renderer.entities.removeAll()
        #expect(added.renderer.entities.isEmpty)
        #expect(added.ended == ["first", "second"])
    }

    /// Children before what they are under. Of all there are the first root,
    /// and then from the last on.
    @Test func whoIsHeardOfFirst() throws {
        let renderer = try RealityRenderer(), clip = try AnimationResource.generate(with: SampledAnimation<Transform>(frames: [Transform()], frameInterval: 1, bindTarget: .transform)).repeat()
        func grow(_ name: String, _ children: [Entity] = []) -> Entity {
            let entity = Entity()
            entity.name = name
            for child in children { entity.addChild(child) }
            return entity
        }
        let below = grow("below"), all = [grow("0", [grow("a", [below]), grow("b")]), grow("1"), grow("2"), grow("3")]
        var ended: [String] = []
        let told = renderer.subscribe(to: AnimationEvents.PlaybackTerminated.self) { event in
            ended.append(event.playbackController.entity?.name ?? "")
            // Out of a root still to come: heard of all the same.
            if ended.count == 1 { all[1].addChild(all[2]) }
        }
        defer { told.cancel() }
        renderer.entities.append(contentsOf: all)
        for name in ["0", "a", "below", "b", "1", "2", "3"] { all.lazy.compactMap { $0.findEntity(named: name) }.first?.playAnimation(clip) }
        try renderer.update(0.1)
        renderer.entities.removeAll()
        #expect(ended == ["below", "a", "b", "0", "3", "2", "1"])
        #expect(renderer.entities.isEmpty)
    }

    /// Where it is to be is worked out before its clips are heard of. It is put
    /// there after, or before if that is under another.
    @Test func whatKeepsItsPlaceAsItLeaves() throws {
        for isUnderAnother in [false, true] {
            let pair = try Pair { $0.first?.position.x = 7 }, outside = Entity()
            pair.parent.position.x = 10
            outside.position.x = 1000
            if isUnderAnother { pair.first.map { outside.addChild($0, preservingWorldTransform: true) } } else { pair.first?.removeFromParent(preservingWorldTransform: true) }
            #expect(pair.ended == ["first"])
            #expect(pair.first?.position.x == (isUnderAnother ? 7 : 10))
        }
    }

    /// Heard of even if whoever hears of another lets go of it.
    @Test func whatIsLetGoMeanwhileIsHeardOf() throws {
        let pair = try Pair { $0.second?.removeFromParent(); $0.second = nil }
        pair.renderer.entities.remove(pair.parent)
        #expect(pair.ended == ["first", "second"])
        let alone = try Pair { _ in }
        let done = alone.renderer.subscribe(to: AnimationEvents.PlaybackCompleted.self) { event in event.playbackController.entity?.removeFromParent() }
        defer { done.cancel() }
        alone.first = nil
        for _ in 0..<5 { try alone.renderer.update(0.1) }
        #expect(alone.ended == ["gone"])
    }

    /// Played from a handler on one that has left, a clip waits.
    @Test func whatIsPlayedOnOneThatIsAwayWaits() throws {
        let clip = try AnimationResource.generate(with: SampledAnimation<Transform>(frames: [Transform](repeating: Transform(translation: V3(9, 0, 0)), count: 3), frameInterval: 0.1, bindTarget: .transform))
        let pair = try Pair { $0.second?.playAnimation(clip) }
        pair.second?.stopAllAnimations()
        try pair.renderer.update(0.1)
        pair.second?.removeFromParent()
        for _ in 0..<5 { try pair.renderer.update(0.1) }
        #expect(pair.ended == ["second", "first"])
        #expect(pair.second?.position.x != 9)
        pair.second.map { pair.other.addChild($0) }
        try pair.renderer.update(0.1)
        #expect(pair.second?.position.x == 9)
    }

    @Test func aRendererThatIsGoneIsLeft() throws {
        var one: RealityRenderer? = try RealityRenderer()
        let other = try RealityRenderer(), entity = Entity()
        one?.entities.append(entity)
        let playing = entity.playAnimation(try .generate(with: SampledAnimation<Transform>(frames: [Transform](repeating: Transform(), count: 9), frameInterval: 0.125, bindTarget: .transform)))
        for _ in 0..<3 { try one?.update(0.125) }
        one?.entities.remove(entity)
        one = nil
        other.entities.append(entity)
        try other.update(0.125)
        #expect(playing.time == 0)
    }

    /// The renderer that has it last starts it again, whichever goes first.
    @Test func anotherRendererStartsItAgain() throws {
        let one = try RealityRenderer(), other = try RealityRenderer(), entity = Entity()
        one.entities.append(entity)
        let playing = entity.playAnimation(try .generate(with: SampledAnimation<Transform>(frames: [Transform](repeating: Transform(), count: 9), frameInterval: 0.125, bindTarget: .transform)))
        var ended = 0
        let told = one.subscribe(to: AnimationEvents.PlaybackTerminated.self) { _ in ended += 1 }
        defer { told.cancel() }
        for _ in 0..<3 { try one.update(0.125) }
        #expect(playing.time == 0.25)
        one.entities.remove(entity)
        other.entities.append(entity)
        try other.update(0.125)
        #expect(playing.time == 0)
        #expect(ended == 1)
        try one.update(0.125)
        try other.update(0.125)
        #expect(playing.time == 0.125)
        #expect(ended == 1)
    }

    private static func chain(_ names: [String]) throws -> MeshResource {
        var part = MeshResource.Part(id: "part", materialIndex: 0)
        part.positions = .init([V3(0, 0, 0), V3(1, 0, 0), V3(0, 1, 0)])
        part.triangleIndices = .init([0, 1, 2])
        part.skeletonID = "chain"
        part.jointInfluences = .init(influences: .init((0..<3).map { _ in MeshJointInfluence(jointIndex: 0, weight: 1) }), influencesPerVertex: 1)
        var contents = MeshResource.Contents()
        contents.models = [.init(id: "model", parts: [part])]
        contents.skeletons = .init([MeshResource.Skeleton(id: "chain", joints: names.enumerated().map { index, name in
            .init(name: name, parentIndex: index == 0 ? nil : index - 1, inverseBindPoseMatrix: Transform().matrix, restPoseTransform: Transform())
        })])
        return try .generate(from: contents)
    }

    /// Each joint held at its own place along x, or, for one joint, a frame
    /// for each.
    private static func clip(_ names: [String], _ places: [Float]) throws -> AnimationResource {
        let transforms = places.map { Transform(translation: V3($0, 0, 0)) }, frames = names.count == 1 ? transforms.map { JointTransforms([$0]) } : [JointTransforms(transforms), JointTransforms(transforms)]
        return try .generate(with: SampledAnimation<JointTransforms>(jointNames: names, frames: frames, frameInterval: 10, bindTarget: .jointTransforms))
    }

    /// The first step that differs. Each ends in -200.
    private static func firstOff(_ apple: [Float], _ port: [Float]) -> String {
        for (step, (a, b)) in zip(apple.split(separator: -200), port.split(separator: -200)).enumerated() where a.count != b.count || zip(a, b).contains(where: { abs($0 - $1) > 4e-3 * max(1, abs($0)) }) {
            return "step \(step), Apple \(Array(a)), port \(Array(b))"
        }
        return "\(apple.count) numbers, \(port.count) of the port's"
    }
}
