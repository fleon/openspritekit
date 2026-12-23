@testable import RealityKitShim
import Testing

/// What a frame holds: what is in view, in what order, under which lights.
struct RealityFrameTests {
    private func renderer() throws -> RealityRenderer {
        let renderer = try RealityRenderer()
        let camera = Entity()
        camera.components.set(OrthographicCameraComponent())
        camera.look(at: SIMD3(0, 0, 0), from: SIMD3(0, 0, 10), relativeTo: nil)
        renderer.entities.append(camera)
        renderer.activeCamera = camera
        return renderer
    }

    private func add(_ mesh: MeshResource, _ material: any Material, at position: SIMD3<Float>, to renderer: RealityRenderer) -> ModelEntity {
        let model = ModelEntity(mesh: mesh, materials: [material])
        model.position = position
        renderer.entities.append(model)
        return model
    }

    @Test func leavesOutWhatIsOutOfView() throws {
        let renderer = try renderer(), box = MeshResource.generateBox(size: 0.5)
        for x in [Float(0), 1.2, 1.3, -3] { _ = add(box, SimpleMaterial(), at: SIMD3(x, 0, 0), to: renderer) }
        _ = add(box, SimpleMaterial(), at: SIMD3(0, 0, 11), to: renderer)
        _ = add(box, SimpleMaterial(), at: SIMD3(0, 0, 0), to: renderer).isEnabled = false
        #expect(renderer.makeFrame(width: 100, height: 100).placements.map(\.world.columns.3.x) == [0, 1.2])
        // A wider picture sees more to its sides.
        #expect(renderer.makeFrame(width: 200, height: 100).draws.count == 3)
        renderer.entities[4].components[ModelComponent.self]?.boundsMargin = 2
        #expect(renderer.makeFrame(width: 100, height: 100).draws.count == 3)
    }

    @Test func sortsOnlyWhatDepthDecides() throws {
        let renderer = try renderer(), box = MeshResource.generateBox(size: 0.1), ball = MeshResource.generateSphere(radius: 0.1)
        var ghost = UnlitMaterial(color: .red)
        ghost.readsDepth = false
        _ = add(box, SimpleMaterial(), at: SIMD3(0, 0, 0), to: renderer)
        _ = add(ball, SimpleMaterial(), at: SIMD3(0, 0, 1), to: renderer)
        _ = add(box, SimpleMaterial(), at: SIMD3(0, 0, 2), to: renderer)
        _ = add(box, ghost, at: SIMD3(0, 0, -1), to: renderer)
        _ = add(box, SimpleMaterial(), at: SIMD3(0, 0, 3), to: renderer)
        let depths = renderer.makeFrame(width: 100, height: 100).draws.map { $0.depth.rounded() }
        // Before the ghost, the two boxes together and the nearer first; then
        // the ghost, and what came after it.
        #expect(depths[3] == 11)
        #expect(depths[4] == 7)
        #expect(Array(depths[0..<3]) == [8, 10, 9] || Array(depths[0..<3]) == [9, 8, 10])
    }

    @Test func keepsTheLastCamera() throws {
        let renderer = try renderer()
        let before = renderer.makeFrame(width: 100, height: 100).viewProjection
        renderer.activeCamera = nil
        #expect(renderer.makeFrame(width: 100, height: 100).viewProjection == before)
        renderer.activeCamera = Entity()
        #expect(renderer.makeFrame(width: 100, height: 100).viewProjection == before)
    }

    @Test func cameraMustBeInTheScene() throws {
        let renderer = try renderer()
        _ = add(.generateBox(size: 1), SimpleMaterial(), at: SIMD3(0, 0, 0), to: renderer)
        #expect(renderer.makeFrame(width: 100, height: 100).draws.count == 1)
        renderer.entities.remove(at: 0)
        #expect(renderer.makeFrame(width: 100, height: 100).draws.isEmpty)
    }

    @Test func colorsAreLinearDisplayP3() {
        let material = PhysicallyBasedMaterial.BaseColor(tint: SKColor(red: 0.5, green: 0.25, blue: 0.75, alpha: 1))
        // Apple's for the same tint.
        let apple = SIMD3<Float>(0.1852, 0.0563, 0.4832)
        for channel in 0..<3 { #expect(abs(material.linear[channel] - apple[channel]) < 3e-4) }
    }

    @Test func entityGoesWithItsParent() {
        let parent = Entity(), child = Entity()
        child.name = "child"
        parent.addChild(child)
        #expect(parent.findEntity(named: "child") === child)
        #expect(child.isEnabledInHierarchy)
        parent.isEnabled = false
        #expect(!child.isEnabledInHierarchy)
        #expect(!child.isActive)
        let copy = parent.clone(recursive: true)
        #expect(copy.children.count == 1 && copy.children[0] !== child && copy.children[0].name == "child")
        parent.children.removeAll()
        #expect(child.parent == nil)
        var outlived: Entity? = Entity()
        outlived?.addChild(child)
        outlived = nil
        #expect(child.parent == nil)
    }
}
