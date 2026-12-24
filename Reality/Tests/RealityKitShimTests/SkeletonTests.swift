@testable import RealityKitShim
@testable import RealityParity
import SpriteKitShim
import Testing

/// How meshes hang on their joints, and what a frame has of it.
struct SkeletonTests {
    private func renderer(_ models: [ModelEntity]) throws -> RealityRenderer {
        let renderer = try RealityRenderer(), camera = Entity()
        camera.components.set(OrthographicCameraComponent())
        camera.look(at: SIMD3(0, 0, 0), from: SIMD3(0, 0, 10), relativeTo: nil)
        renderer.entities.append(camera)
        renderer.activeCamera = camera
        renderer.entities.append(contentsOf: models)
        return renderer
    }

    private func frame(_ renderer: RealityRenderer) throws -> RealityFrame { try #require(renderer.makeFrame(width: 100, height: 100)) }

    /// Where a frame has a point that hangs on one joint.
    private func moved(_ point: SIMD3<Float>, joint: Int, in frame: RealityFrame) -> SIMD3<Float> {
        let p = SIMD4(point, 1), at = joint * 3
        return SIMD3((frame.joints[at] * p).sum(), (frame.joints[at + 1] * p).sum(), (frame.joints[at + 2] * p).sum())
    }

    private let reed = Reed(joints: 2, height: 1)

    @Test func aJointCarriesWhatHangsOnIt() throws {
        let model = ModelEntity(mesh: try reed.mesh(), materials: [SimpleMaterial()])
        let renderer = try renderer([model])
        #expect(try moved(SIMD3(0, 1, 0), joint: 1, in: frame(renderer)) == SIMD3(0, 1, 0))
        // A quarter turn about the upper joint, half a metre up, of a foot
        // that has moved.
        model.jointTransforms = [Transform(translation: SIMD3(0.2, 0, 0)), Transform(rotation: Transform(roll: .pi / 2).rotation, translation: SIMD3(0, 0.5, 0))]
        let top = try moved(SIMD3(0, 1, 0), joint: 1, in: frame(renderer))
        #expect(length(top - SIMD3(-0.3, 0.5, 0)) < 1e-6)
        #expect(try moved(SIMD3(0, 1, 0), joint: 0, in: frame(renderer)) == SIMD3(0.2, 1, 0))
    }

    @Test func aPoseIsWorkedOutOnce() throws {
        let model = ModelEntity(mesh: try reed.mesh(), materials: [SimpleMaterial()]), renderer = try renderer([model])
        func version() throws -> UInt64 { _ = try frame(renderer); return try #require(model.pose?.skin).version }
        let first = try version()
        model.position.x = 0.1
        #expect(try version() == first)
        // Changed where it is, too.
        model.components[SkeletalPosesComponent.self]?.poses[0].jointTransforms[1].translation.y = 0.7
        let second = try version()
        #expect(second != first)
        #expect(try version() == second)
    }

    /// What is in view is told by the pose, not by the mesh.
    @Test func aPoseCanLeaveTheView() throws {
        let mesh = try reed.mesh(), near = ModelEntity(mesh: mesh, materials: [SimpleMaterial()]), far = ModelEntity(mesh: mesh, materials: [SimpleMaterial()])
        far.position.x = 50
        let renderer = try renderer([near, far])
        #expect(try frame(renderer).draws.count == 1)
        for (model, x) in [(near, Float(50)), (far, -50)] { model.jointTransforms = [Transform(translation: SIMD3(x, 0, 0))] }
        let frame = try frame(renderer)
        #expect(frame.draws.map { frame.placements[$0.placement].world.columns.3.x } == [50])
        #expect(frame.joints.count == 6)
        // Weights of a half go half the way, and less than none, anywhere.
        for (whole, x, count) in [(Float(0.5), Float(-50), 0), (0.5, -100, 1), (-1, -50, 1)] {
            let loose = ModelEntity(mesh: try Reed(joints: 2, height: 1, whole: whole).mesh(), materials: [SimpleMaterial()])
            loose.position.x = 50
            loose.jointTransforms = [Transform(translation: SIMD3(x, 0, 0))]
            #expect(try self.frame(self.renderer([loose])).draws.count == count)
        }
    }

    /// A mesh no longer shown goes, though its pose is kept.
    @Test func aPoseHoldsNoMesh() throws {
        let model = ModelEntity(mesh: try reed.mesh(), materials: [SimpleMaterial()]), renderer = try renderer([model])
        model.jointTransforms = reed.bend(0.2)
        _ = try frame(renderer)
        weak var skin = model.model?.mesh.storage.skin
        #expect(skin != nil)
        model.model = nil
        #expect(skin == nil && !model.components.has(SkeletalPosesComponent.self))
        model.model = ModelComponent(mesh: try reed.mesh(), materials: [])
        #expect(model.jointTransforms == reed.bend(0.2))
    }

    /// What was posed for the mesh before doesn't hold up the next, once it
    /// was drawn, even one of which nothing hangs on the joints.
    @Test func aPoseIsForTheMeshThereIs() throws {
        let model = ModelEntity(mesh: try reed.mesh(), materials: [SimpleMaterial()]), renderer = try renderer([model]), longer = Reed(joints: 3, height: 1)
        _ = try frame(renderer)
        var contents = MeshResource.Contents(), part = longer.part(), skeleton = longer.skeleton
        part.jointInfluences = nil
        for index in skeleton.joints.indices { skeleton.joints[index].name = "other \(index)" }
        contents.models = [.init(id: "stiff", parts: [part])]
        contents.skeletons = [skeleton]
        model.model?.mesh = try .generate(from: contents)
        #expect(model.jointNames == ["other 0", "other 1", "other 2"])
        model.jointTransforms = longer.bend(0.3)
        #expect(model.jointTransforms == skeleton.joints.map(\.restPoseTransform))
        _ = try frame(renderer)
        model.components[SkeletalPosesComponent.self]?.poses.default?["other 1"] = longer.bend(0.3)[1]
        #expect(model.jointTransforms[1] == longer.bend(0.3)[1])
    }

    @Test func aCrowdIsOneBatch() throws {
        let mesh = try reed.mesh(), clay = SimpleMaterial()
        let models = (0..<5).map { index in
            let model = ModelEntity(mesh: mesh, materials: [clay])
            model.jointTransforms = reed.bend(Float(index) * 0.1)
            return model
        }
        let frame = try frame(renderer(models))
        #expect(frame.batches == [0..<5])
        #expect(Set(frame.draws.map(\.pose)) == [0, 2, 4, 6, 8])
    }

    @Test func aVertexKeepsItsLargestInfluences() {
        func hung(_ given: [(Int, Float)], joints: Int = 12) -> VertexInfluences {
            VertexInfluences(.init(influences: .init(given.map { MeshJointInfluence(jointIndex: $0.0, weight: $0.1) }), influencesPerVertex: given.count), count: 1, joints: joints, positions: [SIMD3(1, 2, 3)])
        }
        let twice = hung([(3, 0.25), (1, 0), (3, 0.25), (5, 0.5)])
        #expect(twice.joints == [3, 5, 0, 0] && twice.weights == [0.5, 0.5, 0, 0] && twice.sums == 1...1)
        #expect(twice.boxes.map(\.joint) == [3, 5])
        let many = hung((0..<10).map { ($0, $0 < 2 ? 0.02 : 0.12) })
        #expect(many.perVertex == 8 && Set(many.joints) == Set(2..<10))
        #expect(abs(many.weights.reduce(0, +) - 1) < 1e-5)
        #expect(hung([(20, 0.5), (0, 0.5)]).sums == 0.5...0.5 && hung([(0, 1.5), (1, -0.5)]).sums == nil)
    }

    @Test func refusesPartsThatDoNotAddUp() throws {
        func make(_ change: (inout MeshResource.Part) -> Void) throws {
            var contents = MeshResource.Contents(), part = reed.part()
            change(&part)
            contents.models = [.init(id: "reed", parts: [part])]
            contents.skeletons = [reed.skeleton]
            _ = try MeshResource.generate(from: contents)
        }
        try make { _ in }
        #expect(throws: (any Error).self) { try make { $0.normals = .init([SIMD3(0, 1, 0)]) } }
        #expect(throws: (any Error).self) { try make { $0.triangleIndices = .init([0, 1, 1_000_000] as [UInt32]) } }
        #expect(throws: (any Error).self) { try make { $0.jointInfluences = .init(influences: .init([MeshJointInfluence]()), influencesPerVertex: 2) } }
    }

    @Test func aModelStandsWhereItsInstancesDo() throws {
        var contents = MeshResource.Contents(), part = reed.part()
        part.skeletonID = nil
        contents.models = [.init(id: "reed", parts: [part])]
        contents.instances = [.init(id: "left", model: "reed", at: Transform(translation: SIMD3(-0.5, 0, 0)).matrix), .init(id: "right", model: "reed", at: Transform(translation: SIMD3(0.5, 0, 0)).matrix)]
        let mesh = try MeshResource.generate(from: contents), model = ModelEntity(mesh: mesh, materials: [SimpleMaterial()])
        model.position.y = -0.5
        let frame = try frame(renderer([model]))
        #expect(frame.draws.map { frame.placements[$0.placement].world.columns.3.x } == [-0.5, 0.5])
        #expect(frame.batches == [0..<2] && frame.joints.isEmpty)
        #expect(mesh.bounds.extents.x > 1.2)
    }
}
