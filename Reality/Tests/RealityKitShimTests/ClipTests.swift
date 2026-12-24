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
