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

    private func frame(_ renderer: RealityRenderer, width: Int = 100) throws -> RealityFrame { try #require(renderer.makeFrame(width: width, height: 100)) }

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
        let frame = try frame(renderer)
        #expect(frame.draws.map { frame.placements[$0.placement].world.columns.3.x }.sorted() == [0, 1.2])
        // A wider picture sees more to its sides.
        #expect(try self.frame(renderer, width: 200).draws.count == 3)
        renderer.entities[4].components[ModelComponent.self]?.boundsMargin = 2
        #expect(try self.frame(renderer).draws.count == 3)
    }

    @Test func sortsOnlyWhatDepthDecides() throws {
        let renderer = try renderer(), box = MeshResource.generateBox(size: 0.1), ball = MeshResource.generateSphere(radius: 0.1)
        var ghost = PhysicallyBasedMaterial()
        ghost.readsDepth = false
        _ = add(box, SimpleMaterial(), at: SIMD3(0, 0, 0), to: renderer)
        _ = add(ball, SimpleMaterial(), at: SIMD3(0, 0, 1), to: renderer)
        _ = add(box, SimpleMaterial(), at: SIMD3(0, 0, 2), to: renderer)
        _ = add(box, ghost, at: SIMD3(0, 0, -1), to: renderer)
        _ = add(box, SimpleMaterial(), at: SIMD3(0, 0, 3), to: renderer)
        #expect(try frame(renderer).draws.map { $0.depth.rounded() } == [10, 9, 8, 11, 7])
        for _ in 0..<20 { _ = add(ball, SimpleMaterial(), at: SIMD3(0, 0, -2), to: renderer) }
        let depths = try frame(renderer).draws.map { $0.depth.rounded() }
        // Before the ghost, the two boxes together and the nearer first; then
        // the ghost, and what came after it.
        #expect(Array(depths.prefix(5)) == [8, 10, 9, 11, 7])
    }

    /// One kind of material after another, whatever their places, as on Apple.
    @Test func drawsKindsInOrder() throws {
        let renderer = try renderer(), box = MeshResource.generateBox(size: 0.1)
        let shader = CustomMaterial.SurfaceShader(named: "shown", in: try RuntimeLibrary(["void shown() {}"]))
        var unlitCut = UnlitMaterial(color: .red), cut = PhysicallyBasedMaterial()
        unlitCut.opacityThreshold = 0.1
        cut.opacityThreshold = 0.1
        let materials: [any Material] = [
            unlitCut, try CustomMaterial(surfaceShader: shader, lightingModel: .unlit), cut, UnlitMaterial(color: .red),
            PhysicallyBasedMaterial(), try CustomMaterial(surfaceShader: shader, lightingModel: .lit),
        ]
        for (index, material) in materials.enumerated() { _ = add(box, material, at: SIMD3(0, 0, Float(index % 3)), to: renderer) }
        #expect(try frame(renderer).draws.map(\.surface.drawnKind) == [0, 1, 2, 3, 4, 5])
    }

    @Test func drawsWhatIsSeenThroughLast() throws {
        let renderer = try renderer(), box = MeshResource.generateBox(size: 0.1)
        for (z, alpha) in [(Float(1), 0.5), (-1, 0.5), (0, 1), (2, 0.5)] {
            _ = add(box, SimpleMaterial(color: SKColor(red: 1, green: 0, blue: 0, alpha: alpha), isMetallic: false), at: SIMD3(0, 0, z), to: renderer)
        }
        #expect(try frame(renderer).draws.map { $0.depth.rounded() } == [10, 11, 9, 8])
    }

    /// By how far off its middle is, not by how deep, as on Apple.
    @Test func whatIsSeenThroughIsSortedByDistance() throws {
        let renderer = try renderer(), sheet = MeshResource.generatePlane(width: 12, height: 1)
        let glass = SimpleMaterial(color: SKColor(red: 1, green: 0, blue: 0, alpha: 0.5), isMetallic: false)
        for (x, z) in [(Float(0), Float(0)), (5, 1)] { _ = add(sheet, glass, at: SIMD3(x, 0, z), to: renderer) }
        #expect(try frame(renderer).draws.map { ($0.depth * 10).rounded() } == [103, 100])
    }

    @Test func whatFadesIsBatched() throws {
        let renderer = try renderer(), meshes = [MeshResource.generateBox(size: 0.1), .generateBox(size: 0.05)], one = Entity(components: OpacityComponent(opacity: 0.5))
        for index in 0..<60 { one.addChild(ModelEntity(mesh: meshes[index % 2], materials: [SimpleMaterial()])) }
        renderer.entities.append(one)
        let frame = try frame(renderer)
        #expect(frame.batches == [0..<30, 30..<60])
        #expect(frame.fades.map(\.solid) == [0..<60])
    }

    @Test func whatFadesAsOneStaysTogether() throws {
        let renderer = try renderer(), box = MeshResource.generateBox(size: 0.1)
        let glass = SimpleMaterial(color: SKColor(red: 1, green: 0, blue: 0, alpha: 0.5), isMetallic: false)
        let one = Entity(components: OpacityComponent(opacity: 0.5))
        for (z, material) in [(Float(2), glass), (-2, SimpleMaterial()), (1, SimpleMaterial())] {
            let model = ModelEntity(mesh: box, materials: [material])
            model.position.z = z
            one.addChild(model)
        }
        renderer.entities.append(one)
        for z in [Float(-1), 0.5] { _ = add(box, glass, at: SIMD3(0, 0, z), to: renderer) }
        var frame = try frame(renderer)
        // The middle of the three is at 0. The solid ones come first of them.
        #expect(frame.draws.map(\.fade) == [-1, 0, 0, 0, -1])
        #expect(frame.draws.map { frame.placements[$0.placement].world.columns.3.z } == [-1, -2, 1, 2, 0.5])
        #expect(frame.fades.map(\.opacity) == [0.5])
        #expect(frame.fades.first?.solid == 1..<3)
        // Those of one mesh and material at once, but none of another fade.
        #expect(frame.batches == [0..<1, 1..<3, 3..<4, 4..<5])
        one.children[1].components.set(OpacityComponent(opacity: 0.5))
        frame = try self.frame(renderer)
        #expect(frame.fades.map(\.opacity) == [0.5, 0.25])
        #expect(frame.draws.map(\.fade) == [1, -1, -1, 0, 0])
        one.components.set(OpacityComponent(opacity: 0))
        #expect(try self.frame(renderer).draws.count == 2)
        one.components.set(OpacityComponent(opacity: 5))
        #expect(one.components[OpacityComponent.self]?.opacity == 1)
        frame = try self.frame(renderer)
        #expect(frame.fades.map(\.opacity) == [0.5])
        #expect(frame.draws.count { $0.fade < 0 } == 4)
    }

    @Test func drawsAPartWithoutBounds() throws {
        let renderer = try renderer(), model = add(.generateBox(size: 0.1), SimpleMaterial(), at: SIMD3(50, 0, 0), to: renderer)
        #expect(try frame(renderer).draws.isEmpty)
        model.model?.mesh.storage.parts[0].bounds = .empty
        #expect(try frame(renderer).draws.count == 1)
    }

    @Test func asksOnceForAlikeOnes() throws {
        let renderer = try renderer(), box = MeshResource.generateBox(width: 0.1, height: 0.1, depth: 0.1, splitFaces: true), ball = MeshResource.generateSphere(radius: 0.1)
        let red = SimpleMaterial(color: .red, isMetallic: false), green = SimpleMaterial(color: .green, isMetallic: false)
        for index in 0..<4 {
            let model = ModelEntity(mesh: box, materials: [red, green, red, green, red, index == 0 ? green : red])
            model.position.x = Float(index) * 0.2
            renderer.entities.append(model)
            _ = add(ball, red, at: SIMD3(0, Float(index) * 0.2, 0), to: renderer)
        }
        let frame = try frame(renderer)
        // The balls, five sides of all four boxes, and the sixth of one and of
        // three.
        #expect(frame.batches.map(\.count).sorted() == [1, 3, 4, 4, 4, 4, 4, 4])
        #expect(frame.batches.flatMap { $0 } == Array(frame.draws.indices))
        for batch in frame.batches { #expect(Set(frame.draws[batch].map { "\($0.part.indexOffset) \($0.surface.baseColor)" }).count == 1) }
    }

    @Test func whatIsSeenThroughIsOnlyAskedForInOrder() throws {
        let renderer = try renderer(), ball = MeshResource.generateSphere(radius: 0.1)
        for (z, red) in [(Float(0), 1.0), (1, 1), (2, 0), (3, 1)] {
            _ = add(ball, SimpleMaterial(color: SKColor(red: red, green: 0, blue: 0, alpha: 0.5), isMetallic: false), at: SIMD3(0, 0, z), to: renderer)
        }
        #expect(try frame(renderer).batches == [0..<2, 2..<3, 3..<4])
    }

    @Test func instancesAreSeenWhereTheyStand() throws {
        let renderer = try renderer(), ball = MeshResource.generateSphere(radius: 0.1), data = try LowLevelInstanceData(instanceCount: 2)
        data.withMutableTransforms { $0[0] = Transform(translation: SIMD3(-50, 0, 0)).matrix; $0[1] = Transform(translation: SIMD3(-60, 0, 0)).matrix }
        let model = add(ball, SimpleMaterial(), at: SIMD3(50, 0, 0), to: renderer)
        #expect(try frame(renderer).draws.isEmpty)
        model.components.set(try MeshInstancesComponent(mesh: ball, instances: data))
        #expect(try frame(renderer).draws.map { $0.instances === data } == [true])
        data.withMutableTransforms { $0[0].columns.3.x = -80 }
        #expect(try frame(renderer).draws.isEmpty)
        // It has moved, and the box given for it says otherwise.
        model.components.set(try MeshInstancesComponent(mesh: ball, instances: data, bounds: BoundingBox(min: SIMD3(-50, 0, 0), max: SIMD3(-49, 1, 1))))
        #expect(try frame(renderer).draws.count == 1)
    }

    /// Those before the last one that has any, or had, are hidden, and still
    /// cast if plain. Those after it are as without the component.
    /// Which decides how its samples are resolved.
    @Test func countsWhatItsCopiesDraw() throws {
        let renderer = try renderer(), box = MeshResource.generateBox(size: 0.1), data = try LowLevelInstanceData(instanceCount: 5)
        data.withMutableTransforms { for i in 0..<5 { $0[i] = matrix_identity_float4x4 } }
        _ = add(box, SimpleMaterial(), at: SIMD3(0, 0, 0), to: renderer)
        #expect(try frame(renderer).indexCount == 36)
        add(box, SimpleMaterial(), at: SIMD3(0, 0, 0), to: renderer).components.set(try MeshInstancesComponent(mesh: box, instances: data))
        #expect(try frame(renderer).indexCount == 36 * 6)
        // The first is drawn even so.
        data.instanceCount = 0
        #expect(try frame(renderer).indexCount == 36 * 2)
    }

    @Test func partsWithNoInstances() throws {
        let renderer = try renderer(), data = try LowLevelInstanceData(instanceCount: 1)
        data.withMutableTransforms { $0[0] = .identity }
        let box = MeshResource.generateBox(width: 0.5, height: 0.5, depth: 0.5, splitFaces: true)
        sun(.init(shadowProjection: .fixed(zNear: 0.5, zFar: 8, orthographicScale: 10), depthBias: 2), from: SIMD3(5, 0, 0), in: renderer)
        let model = add(box, SimpleMaterial(), at: SIMD3(0, 0, 0), to: renderer)
        model.model?.materials = Array(repeating: SimpleMaterial(), count: 6)
        func seen(_ component: MeshInstancesComponent) throws -> [Int] {
            model.components.set(component)
            let frame = try frame(renderer)
            return [frame.draws.count, frame.draws.count { $0.instances != nil }, frame.shadows[0].casters.count]
        }
        var component = MeshInstancesComponent()
        #expect(try seen(component) == [6, 0, 6])
        component[partIndex: 2] = .init(data: data)
        #expect(try seen(component) == [4, 1, 6])
        component[partIndex: 2] = nil
        #expect(try seen(component) == [3, 0, 6])
        let own = try CustomMaterial(surfaceShader: .init(named: "own", in: RuntimeLibrary(["void own() {}"])), lightingModel: .lit)
        model.model?.materials = Array(repeating: own, count: 6)
        #expect(try seen(component) == [3, 0, 3])
        // With no material there is one, whatever the component says.
        model.model?.materials = []
        #expect(try seen(MeshInstancesComponent(mesh: box, instances: data)) == [6, 0, 0])
    }

    @Test func onlyAShaderOfTheGamesOwnCastsFromEachCopy() throws {
        let renderer = try renderer(), ball = MeshResource.generateSphere(radius: 0.1), data = try LowLevelInstanceData(instanceCount: 1)
        data.withMutableTransforms { $0[0] = .identity }
        let own = try CustomMaterial(surfaceShader: .init(named: "own", in: RuntimeLibrary(["void own() {}"])), lightingModel: .lit)
        sun(.init(shadowProjection: .fixed(zNear: 0.5, zFar: 8, orthographicScale: 10), depthBias: 2), from: SIMD3(5, 0, 0), in: renderer)
        for material in [SimpleMaterial(), own] as [any Material] {
            add(ball, material, at: SIMD3(0, 0, 0), to: renderer).components.set(try MeshInstancesComponent(mesh: ball, instances: data))
        }
        let shadow = try #require(try frame(renderer).shadows.first)
        #expect(shadow.casters.count == 2 && shadow.batches.count == 2 && shadow.casters.filter { $0.instances === data }.count == 1)
    }

    /// The frame can't know where a shader puts things: only the margin tells,
    /// for the picture and for a shadow, as on Apple.
    @Test func aModifierMovesWhatCasts() throws {
        let renderer = try renderer(), box = MeshResource.generateBox(size: 0.5), library = try RuntimeLibrary(["void up() {}\nvoid sway() { uniforms_time(); }"])
        sun(.init(shadowProjection: .fixed(zNear: 0.5, zFar: 8, orthographicScale: 10), depthBias: 2), from: SIMD3(5, 0, 0), in: renderer)
        func moving(_ name: String) throws -> CustomMaterial { try CustomMaterial(from: SimpleMaterial(), geometryModifier: .init(named: name, in: library)) }
        let plain = add(box, SimpleMaterial(), at: SIMD3(0, 0, 0), to: renderer), up = add(box, try moving("up"), at: SIMD3(0, 0, 0), to: renderer)
        let casters = try #require(try frame(renderer).shadows.first).casters
        #expect(casters.count == 2 && casters.count { $0.surface == nil } == 1 && casters.compactMap(\.surface?.modifier?.name) == ["up"])
        up.position.y = 6
        #expect(try frame(renderer).shadows[0].casters.count == 1 && frame(renderer).draws.count == 1)
        up.model?.boundsMargin = 2
        #expect(try frame(renderer).shadows[0].casters.count == 2)
        up.model?.boundsMargin = 6
        #expect(try frame(renderer).draws.count == 2)
        // Its copies cast each from its own place.
        let data = try LowLevelInstanceData(instanceCount: 3)
        data.withMutableTransforms { for i in 0..<3 { $0[i] = .identity } }
        for model in [plain, up] { model.components.set(try MeshInstancesComponent(mesh: box, instances: data)) }
        #expect(try frame(renderer).shadows[0].casters.map { $0.instances?.drawnCount ?? 1 }.sorted() == [1, 3])
    }

    /// `geometry_instance_id` is which of its mesh's places a part is of, so
    /// those that differ in it can't go together.
    @Test func aModifierIsToldWhichInstanceItIs() throws {
        let renderer = try renderer(), library = try RuntimeLibrary(["void up() {}\nvoid count() { geometry_instance_id(); }"])
        var contents = MeshResource.Contents()
        contents.models = .init([.init(id: "tile", parts: [MeshResource.Part(id: "all", materialIndex: 0).filled()])])
        contents.instances = .init([Float(-0.3), 0, 0.3].enumerated().map { .init(id: "tile \($0.offset)", model: "tile", at: Transform(translation: SIMD3($0.element, 0, 0)).matrix) })
        let mesh = try MeshResource.generate(from: contents), own = try CustomMaterial(from: SimpleMaterial(), geometryModifier: .init(named: "count", in: library))
        let model = add(mesh, own, at: SIMD3(0, 0, 0), to: renderer)
        #expect(try frame(renderer).draws.map(\.counts.y).sorted() == [0, 1, 2] && frame(renderer).batches.count == 3)
        // Nobody else asks.
        for other in [try CustomMaterial(from: SimpleMaterial(), geometryModifier: .init(named: "up", in: library)), SimpleMaterial()] as [any Material] {
            model.model?.materials = [other]
            #expect(try frame(renderer).draws.allSatisfy { $0.counts == SIMD2() } && frame(renderer).batches.count == 1)
        }
    }

    private func sun(_ shadow: DirectionalLightComponent.Shadow?, from: SIMD3<Float>, in renderer: RealityRenderer) {
        let sun = DirectionalLight()
        sun.shadow = shadow
        sun.look(at: SIMD3(0, 0, 0), from: from, relativeTo: nil)
        renderer.entities.append(sun)
    }

    @Test func findsWhatCastsInTheLightsViewNotTheCameras() throws {
        let renderer = try renderer(), box = MeshResource.generateBox(size: 0.1)
        // Ten wide, from half a metre off the light to eight off it.
        sun(.init(shadowProjection: .fixed(zNear: 0.5, zFar: 8, orthographicScale: 10), depthBias: 2), from: SIMD3(5, 0, 0), in: renderer)
        for place in [SIMD3<Float>(0, 0, 0), SIMD3(3, 4.9, 0), SIMD3(3, 5.2, 0), SIMD3(4.9, 0, 0), SIMD3(-3.2, 0, 0)] { _ = add(box, SimpleMaterial(), at: place, to: renderer) }
        _ = add(box, UnlitMaterial(color: .red), at: SIMD3(0, 0, 0), to: renderer)
        _ = add(box, SimpleMaterial(color: SKColor(red: 1, green: 0, blue: 0, alpha: 0.5), isMetallic: false), at: SIMD3(0, 0, 0), to: renderer)
        var film = PhysicallyBasedMaterial()
        film.writesDepth = false
        _ = add(box, film, at: SIMD3(0, 0, 0), to: renderer)
        add(box, SimpleMaterial(), at: SIMD3(0, 0, 0), to: renderer).components.set(DynamicLightShadowComponent(castsShadow: false))
        let frame = try frame(renderer), shadow = try #require(frame.shadows.first)
        #expect(frame.lights.map(\.shadow) == [0])
        #expect(shadow.casters.map { frame.placements[$0.placement].world.columns.3.xyz } == [SIMD3(0, 0, 0), SIMD3(3, 4.9, 0)])
        #expect(shadow.casters.allSatisfy { $0.culling == .back })
        #expect(abs(shadow.offset - 2 * 10 / 1019) < 1e-6)
        // Halfway between the ends, and at the edge.
        let middle = shadow.projection * SIMD4<Float>(0.75, 5, 0, 1)
        #expect(abs(middle.z) < 1e-5 && abs(abs(middle.y) - 1) < 1e-5 && abs(middle.x) < 1e-5)
    }

    @Test func givesTheFirstEightLightsAShadow() throws {
        let renderer = try renderer()
        sun(nil, from: SIMD3(0, 5, 0), in: renderer)
        for index in 0..<10 { sun(.init(shadowProjection: .fixed(), depthBias: 1, cullMode: .front), from: SIMD3(Float(index), 5, 1), in: renderer) }
        #expect(try frame(renderer).lights.map(\.shadow) == [nil, 0, 1, 2, 3, 4, 5, 6, 7, nil, nil])
    }

    @Test func leavesOutAShadowThatCannotBe() throws {
        let renderer = try renderer()
        for shadow in [
            DirectionalLightComponent.Shadow(shadowProjection: .fixed(zNear: 2, zFar: 1), depthBias: 1), .init(shadowProjection: .fixed(orthographicScale: 0), depthBias: 1),
            .init(shadowProjection: .fixed(orthographicScale: .nan), depthBias: 1), .init(shadowProjection: .fixed(), depthBias: .nan), .init(shadowProjection: .automatic(maximumDistance: 0), depthBias: 1),
        ] { sun(shadow, from: SIMD3(0, 5, 0), in: renderer) }
        let frame = try frame(renderer)
        #expect(frame.lights.count == 5 && frame.shadows.isEmpty)
        // A flattened light shines nowhere.
        renderer.entities[1].scale = SIMD3(0, 1, 1)
        #expect(try self.frame(renderer).lights.count == 4)
    }

    @Test func fitsAShadowToAPerspectiveView() throws {
        let renderer = try renderer(), box = MeshResource.generateBox(size: 0.1)
        sun(.init(), from: SIMD3(0, 5, 0), in: renderer)
        // Far above what is seen, and still in the light's way.
        _ = add(box, SimpleMaterial(), at: SIMD3(0, 300, 8), to: renderer)
        // An orthographic view counts as one that widens from its near plane,
        // here 0.01 away, as on Apple.
        let flat = try #require(try frame(renderer).shadows.first)
        #expect(abs(flat.offset * 1019 / (2 * 500 * Float(2).squareRoot()) - 1) < 1e-3)
        let camera = try #require(renderer.activeCamera)
        camera.components.remove(OrthographicCameraComponent.self)
        camera.components.set(PerspectiveCameraComponent(near: 0.01, far: 100, fieldOfViewInDegrees: 60))
        let shadow = try #require(try frame(renderer).shadows.first), side = 2 * 5 * Float(3).squareRoot() / 3
        let width = (side * side * 2 + 4.99 * 4.99).squareRoot()
        #expect(shadow.casters.count == 1)
        #expect(abs(shadow.offset - width / 1019) < 1e-5)
        let caster = shadow.projection * SIMD4<Float>(0, 300, 8, 1)
        #expect(caster.z > -1 && caster.z < 1)
        // It moves with the camera by whole texels.
        func place() throws -> Float { try #require(try frame(renderer).shadows.first).projection.columns.3.x * 1019 / 2 }
        let first = try place()
        for step in 1...7 {
            camera.position.x = Float(step) * 0.0013
            let moved = try place() - first
            #expect(abs(moved - moved.rounded()) < 2e-3)
        }
    }

    private func point(_ radius: Float = 1, at place: SIMD3<Float>, in renderer: RealityRenderer) -> PointLight {
        let light = PointLight()
        light.light.attenuationRadius = radius
        light.position = place
        renderer.entities.append(light)
        return light
    }

    @discardableResult
    private func spot(_ shadow: SpotLightComponent.Shadow? = nil, _ outer: Float = 60, from: SIMD3<Float>, to: SIMD3<Float> = SIMD3(0, 0, 0), in renderer: RealityRenderer) -> SpotLight {
        let light = SpotLight()
        light.light.outerAngleInDegrees = outer
        light.shadow = shadow
        light.look(at: to, from: from, relativeTo: nil)
        renderer.entities.append(light)
        return light
    }

    /// The lights a pixel that shows this place goes through. Nil if none does.
    private func reaching(_ place: SIMD3<Float>, _ frame: RealityFrame) -> [Int]? {
        let at = frame.viewProjection * SIMD4(place, 1), flat = at.xyz / at.w
        guard at.w > 0, abs(flat.x) < 1, abs(flat.y) < 1, abs(flat.z) < 1 else { return nil }
        let column = Int((flat.x + 1) / 2 * Float(frame.viewport.width)) / frame.tile, row = Int((1 - flat.y) / 2 * Float(frame.viewport.height)) / frame.tile
        let run = Int(frame.tiles[row * frame.tilesAcross + column])
        return frame.nearby[(run >> 8)..<((run >> 8) + (run & 255))].map(Int.init)
    }

    @Test func givesEachPartOfThePictureItsLights() throws {
        let renderer = try renderer()
        #expect(try !frame(renderer).hasLocalLights)
        for _ in 0..<6 { _ = point(0.3, at: SIMD3(-0.6, 0.5, 0), in: renderer) }
        _ = point(at: SIMD3(-9, 0, 0), in: renderer)
        let wide = point(.infinity, at: SIMD3(0, 50, 0), in: renderer)
        let lit = try frame(renderer)
        #expect(lit.localLights.count == 7 && lit.hasLocalLights && lit.nearby.count == 8 && lit.tile == 8 && lit.tiles.count == 13 * 13)
        #expect(reaching(SIMD3(-0.6, 0.5, 0), lit) == [0, 1, 2, 3, 4, 5, 6])
        #expect(reaching(SIMD3(-0.6, -0.5, 0), lit) == [6])
        // Out of view they still count for which shaders are used.
        renderer.entities.remove(at: try #require(renderer.entities.firstIndex { $0 === wide }))
        for index in renderer.entities.indices.reversed() where renderer.entities[index] is PointLight && renderer.entities[index].position.x == -0.6 { renderer.entities.remove(at: index) }
        let dark = try frame(renderer)
        #expect(dark.hasLocalLights && dark.localLights.isEmpty && dark.nearby.isEmpty)
    }

    private struct Repeatable: RandomNumberGenerator {
        var state: UInt64 = 1
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            let mixed = (state ^ (state >> 30)) &* 0xBF58_476D_1CE4_E5B9, again = (mixed ^ (mixed >> 27)) &* 0x94D0_49BB_1331_11EB
            return again ^ (again >> 31)
        }
    }

    /// A camera whose scale or angle is less than nothing mirrors the picture.
    @Test func lightsUnderAMirroringCamera() throws {
        let renderer = try renderer(), camera = try #require(renderer.activeCamera)
        _ = point(at: SIMD3(0.4, 0.3, 0), in: renderer)
        for scale in [Float(-2), 0, .infinity, .nan] {
            camera.components[OrthographicCameraComponent.self]?.scale = scale
            let frame = try frame(renderer)
            if scale == -2 { #expect(reaching(SIMD3(0.4, 0.3, 0), frame) == [0]) }
        }
        camera.components.remove(OrthographicCameraComponent.self)
        for degrees in [Float(-60), 0, 180, 200, 1e6, .infinity, .nan] {
            camera.components.set(PerspectiveCameraComponent(near: 0.1, far: 40, fieldOfViewInDegrees: degrees))
            let frame = try frame(renderer)
            if degrees == -60 { #expect(reaching(SIMD3(0.4, 0.3, 0), frame) == [0]) }
        }
    }

    /// Whatever a light reaches is in a part of the picture that has it, and it
    /// isn't in every part.
    @Test(arguments: [false, true]) func missesNoLight(isPerspective: Bool) throws {
        var random = Repeatable(), checked = 0, had = 0, all = 0
        func next(_ range: ClosedRange<Float>) -> Float { .random(in: range, using: &random) }
        func way() -> SIMD3<Float> {
            while true {
                let v = SIMD3(next(-1...1), next(-1...1), next(-1...1))
                if dot(v, v) < 1, dot(v, v) > 0.01 { return v / dot(v, v).squareRoot() }
            }
        }
        for _ in 0..<150 {
            let renderer = try renderer(), camera = try #require(renderer.activeCamera)
            if isPerspective {
                camera.components.remove(OrthographicCameraComponent.self)
                camera.components.set(PerspectiveCameraComponent(near: 0.1, far: 40, fieldOfViewInDegrees: next(20...110)))
            } else { camera.components[OrthographicCameraComponent.self]?.scale = 5 }
            camera.look(at: SIMD3(next(-3...3), 0, 0), from: SIMD3(next(-5...5), next(1...8), next(3...9)), relativeTo: nil)
            for index in 0..<12 {
                let place = SIMD3(next(-8...8), next(-8...8), next(-8...8))
                if index % 2 == 0 { _ = point(next(0.2...4), at: place, in: renderer); continue }
                let light = spot(nil, next(50...200), from: place, to: place + way(), in: renderer)
                light.light.attenuationRadius = next(0.2...6)
                light.light.innerAngleInDegrees = 10
            }
            let frame = try frame(renderer, width: 173)
            for (number, light) in frame.localLights.enumerated() {
                for _ in 0..<60 {
                    let out = way()
                    if light.direction != SIMD3(), -dot(out, light.direction) < light.outer { continue }
                    guard let lights = reaching(light.place + out * light.radius * next(0...1).squareRoot(), frame) else { continue }
                    checked += 1
                    #expect(lights.contains(number))
                }
            }
            for run in frame.tiles { had += Int(run & 255) }
            all += frame.tiles.count * frame.localLights.count
        }
        #expect(checked > 10000 && Float(had) < 0.4 * Float(all))
    }

    /// Too many runs of them make for wider parts, and none is left out.
    @Test func hasRoomForManyLights() throws {
        let renderer = try renderer()
        var random = Repeatable()
        for _ in 0..<250 { _ = point(0.4, at: SIMD3(.random(in: -1...1, using: &random), .random(in: -1...1, using: &random), 0), in: renderer) }
        let frame = try #require(renderer.makeFrame(width: 1280, height: 1280))
        #expect(frame.tile == 80 && frame.nearby.count <= RealityFrame.maximumNearby)
        for (number, light) in frame.localLights.enumerated() where abs(light.place.x) < 1 && abs(light.place.y) < 1 { #expect(try #require(reaching(light.place, frame)).contains(number)) }
    }

    @Test func leavesOutLightsThatGiveNone() throws {
        let renderer = try renderer()
        for change: (inout PointLightComponent) -> Void in [
            { $0.intensity = 0 }, { $0.intensity = -5 }, { $0.intensity = .nan }, { $0.color = .black }, { $0.attenuationRadius = 0 }, { $0.attenuationRadius = .nan }, { $0.attenuationFalloffExponent = .nan },
        ] { change(&point(at: SIMD3(0, 0, 0), in: renderer).light) }
        for outer in [Float(45), 20, 360, 400, .nan] { spot(nil, outer, from: SIMD3(0, 3, 0), in: renderer) }
        #expect(try !frame(renderer).hasSpotShadows)
        spot(.init(), from: SIMD3(0, 3, 0), in: renderer).scale = SIMD3(0, 0, 0)
        #expect(try frame(renderer).hasSpotShadows && frame(renderer).shadows.isEmpty)
        // They still count for which shaders are used: one may come on.
        #expect(try frame(renderer).localLights.isEmpty && frame(renderer).hasLocalLights)
        _ = point(at: SIMD3(0, 0, 0), in: renderer).light.attenuationFalloffExponent = -3
        spot(from: SIMD3(0, 3, 0), in: renderer)
        #expect(try frame(renderer).localLights.map(\.exponent) == [0, 2])
    }

    /// Past as many as there can be, the brightest from here in their order.
    @Test func keepsTheBrightestLights() throws {
        let renderer = try renderer()
        for index in 0..<300 { point(.infinity, at: SIMD3(0, 0, 0), in: renderer).light.intensity = index % 10 == 0 ? 1 : Float(1000 + index) }
        let frame = try frame(renderer), kept = frame.localLights.map(\.color.x)
        #expect(kept.count == 255 && kept == kept.sorted() && kept[0] > 5 * kept[254] / 10)
        #expect(frame.tiles.allSatisfy { $0 == 255 })
    }

    /// Whose box is in view, and which aren't: they take no one's place.
    @Test func leavesOutLightsJustBesideThePicture() throws {
        let renderer = try renderer(), camera = try #require(renderer.activeCamera)
        camera.components.remove(OrthographicCameraComponent.self)
        camera.components.set(PerspectiveCameraComponent(near: 0.1, far: 40, fieldOfViewInDegrees: 60))
        camera.look(at: SIMD3(0, 0, -1), from: SIMD3(0, 0, 0), relativeTo: nil)
        for _ in 0..<255 { point(1, at: SIMD3(4 / Float(3).squareRoot() + 1.25, 0, -4), in: renderer).light.intensity = 90000 }
        point(1, at: SIMD3(0, 0, -6), in: renderer).light.intensity = 9000
        #expect(try frame(renderer).localLights.map(\.place.x) == [0])
    }

    /// Suns come first wherever they are, then spots, those nobody sees too.
    @Test func sharesEightShadowsWithSpots() throws {
        let renderer = try renderer()
        for index in 0..<8 { spot(.init(), from: SIMD3(index == 1 ? 90 : 0, 3, 0), to: SIMD3(index == 1 ? 90 : 0, 0, 0), in: renderer) }
        for _ in 0..<2 { sun(.init(shadowProjection: .fixed(), depthBias: 1), from: SIMD3(0, 5, 1), in: renderer) }
        let frame = try frame(renderer)
        #expect(frame.lights.map(\.shadow) == [0, 1])
        // The one that isn't seen has a map's place and no map.
        #expect(frame.localLights.map(\.shadow) == [2, 3, 4, 5, 6, nil, nil])
        #expect(frame.shadows.map(\.layer) == [0, 1, 2, 2, 2, 2, 3] && frame.shadowLayers == 4)
        #expect(frame.shadows.map(\.isQuarter) == [false, false, true, true, true, true, true])
        #expect(frame.shadows.suffix(5).map(\.corner) == [SIMD2(0, 0), SIMD2(512, 0), SIMD2(0, 512), SIMD2(512, 512), SIMD2(0, 0)])
    }

    @Test func fitsAShadowToASpotsCone() throws {
        let renderer = try renderer(), box = MeshResource.generateBox(size: 0.1)
        let light = spot(.init(), 90, from: SIMD3(0, 4, 0), in: renderer)
        // Under it, at its side, behind it, further than it goes.
        for place in [SIMD3<Float>(0, 0, 0), SIMD3(3.9, 0, 0), SIMD3(5, 0, 0), SIMD3(0, 5, 0), SIMD3(0, -7, 0)] { _ = add(box, SimpleMaterial(), at: place, to: renderer) }
        func shadow(_ change: (inout SpotLightComponent.Shadow) -> Void) throws -> RealityFrame.Shadow? {
            var shadow = SpotLightComponent.Shadow()
            change(&shadow)
            light.shadow = shadow
            return try frame(renderer).shadows.first
        }
        let plain = try #require(try shadow { _ in })
        #expect(plain.casters.count == 2 && abs(plain.offset - 2 * 1.023 / 512) < 1e-6)
        let side = plain.projection * SIMD4<Float>(1.023 * 4, 0, 0, 1)
        #expect(abs(abs(side.x / side.w) - 1) < 1e-4 || abs(abs(side.y / side.w) - 1) < 1e-4)
        #expect(try shadow { $0.zNear = .fixed(4.2) }?.casters.isEmpty == true)
        #expect(try shadow { $0.zFar = .fixed(3.5) }?.casters.isEmpty == true)
        #expect(try shadow { $0.cullModeOverride = .front }?.casters.allSatisfy { $0.culling == .front } == true)
        for change: (inout SpotLightComponent.Shadow) -> Void in [{ $0.zNear = .fixed(0) }, { $0.zNear = .fixed(-1) }, { $0.zNear = .fixed(20) }, { $0.depthBias = .nan }, { $0.zFar = .fixed(.nan) }] {
            #expect(try shadow(change) == nil)
        }
        // One that ends before what is seen begins.
        light.position.y = 60
        #expect(try shadow { _ in } == nil)
        light.light.attenuationRadius = .infinity
        #expect(try shadow { _ in }?.casters.count == 5)
        light.light.attenuationRadius = .greatestFiniteMagnitude
        #expect(try shadow { _ in }?.projection.columns.2.z.isFinite == true)
    }

    @Test func givesARendererBackItsRoots() throws {
        let entity = Entity()
        try {
            let renderer = try RealityRenderer()
            renderer.entities.append(entity)
            #expect(entity.isActive)
        }()
        #expect(!entity.isActive)
    }

    /// As Apple's draws nothing then, not even its background.
    @Test func drawsNothingByNoCamera() throws {
        let renderer = try renderer()
        _ = try frame(renderer)
        let camera = renderer.activeCamera, other = Entity()
        renderer.activeCamera = nil
        #expect(renderer.makeFrame(width: 100, height: 100) == nil)
        renderer.entities.append(other)
        renderer.activeCamera = other
        #expect(renderer.makeFrame(width: 100, height: 100) == nil)
        renderer.activeCamera = camera
        _ = try frame(renderer)
    }

    @Test func cameraMustBeInTheScene() throws {
        let renderer = try renderer()
        _ = add(.generateBox(size: 1), SimpleMaterial(), at: SIMD3(0, 0, 0), to: renderer)
        #expect(try frame(renderer).draws.count == 1)
        renderer.entities.remove(at: 0)
        #expect(renderer.makeFrame(width: 100, height: 100) == nil)
        renderer.entities.append(try #require(renderer.activeCamera))
        renderer.activeCamera?.isEnabled = false
        #expect(renderer.makeFrame(width: 100, height: 100) == nil)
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

extension MeshResource.Part {
    fileprivate func filled() -> MeshResource.Part {
        var part = self
        part.positions = .init([SIMD3(0, 0, 0), SIMD3(0.2, 0, 0), SIMD3(0, 0.2, 0)])
        part.triangleIndices = .init([0, 1, 2])
        return part
    }
}
