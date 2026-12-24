@testable import RealityKitShim
import SpriteKitShim
import Testing

/// Which environments light what, and what they are made of.
@MainActor struct EnvironmentTests {
    private let renderer: RealityRenderer
    private let box = MeshResource.generateBox(size: 0.1)

    init() throws {
        renderer = try RealityRenderer()
        let camera = Entity(components: OrthographicCameraComponent())
        camera.look(at: SIMD3(0, 0, 0), from: SIMD3(0, 0, 10), relativeTo: nil)
        renderer.entities.append(camera)
        renderer.activeCamera = camera
    }

    private func sheet() throws -> EnvironmentResource { try EnvironmentResource(equirectangular: RasterImage(width: 4, height: 2, pixels: [UInt8](repeating: 128, count: 32))) }

    /// A lit box that receives the light of `source`, or of nothing.
    @discardableResult private func add(_ source: Entity? = nil, _ material: any Material = SimpleMaterial(), to parent: Entity? = nil) -> ModelEntity {
        let model = ModelEntity(mesh: box, materials: [material])
        if let source { model.components.set(ImageBasedLightReceiverComponent(imageBasedLight: source)) }
        if let parent { parent.addChild(model) } else { renderer.entities.append(model) }
        return model
    }

    private func light(_ source: ImageBasedLightComponent.Source, exponent: Float = 0) -> Entity {
        let entity = Entity(components: ImageBasedLightComponent(source: source, intensityExponent: exponent))
        renderer.entities.append(entity)
        return entity
    }

    /// The frame, and what lights each box in the order they were added.
    private func skies() throws -> (frame: RealityFrame, skies: [RealityFrame.Sky?]) {
        let frame = try #require(renderer.makeFrame(width: 100, height: 100))
        return (frame, frame.draws.map { $0.sky < 0 ? nil : frame.skies[$0.sky] })
    }

    // MARK: Which one

    @Test func withoutOneNothingIsLitByAny() throws {
        add()
        let (frame, skies) = try skies()
        #expect(frame.skies.isEmpty)
        #expect(skies.map { $0 == nil } == [true])
        #expect(frame.countSkies(of: frame.draws[0]) == 0)
    }

    @Test func theRenderersLightsAllThatIsLit() throws {
        let sky = try sheet()
        renderer.lighting.resource = sky
        renderer.lighting.intensityExponent = 2
        add()
        add(nil, UnlitMaterial())
        let (frame, skies) = try skies()
        #expect(frame.skies.count == 1)
        #expect(skies[0]?.first === sky)
        #expect(skies[0]?.strengths == SIMD2(4, 0))
        #expect(frame.countSkies(of: frame.draws[0]) == 1)
        #expect(skies[1] == nil)
    }

    @Test func aReceiverIsLitByItsOwnAndSoIsAllUnderIt() throws {
        let own = try sheet(), other = try sheet()
        renderer.lighting.resource = try sheet()
        let first = add(light(.single(own), exponent: -1))
        add(nil, to: first)
        // The nearest one says.
        add(light(.single(other)), to: first)
        let (frame, skies) = try skies()
        #expect(frame.skies.count == 3)
        #expect(skies.map { $0?.first }.elementsEqual([own, own, other]) { $0 === $1 })
        #expect(skies.map { $0?.strengths.x } == [0.5, 0.5, 1])
    }

    @Test func noneIsNone() throws {
        renderer.lighting.resource = try sheet()
        add(light(.none))
        #expect(try skies().skies.map { $0 == nil } == [true])
    }

    /// As on Apple, not dark.
    @Test func aSourceThatIsNotThereLeavesItToTheRenderers() throws {
        let sky = try sheet(), disabled = light(.single(try sheet())), outside = Entity(components: ImageBasedLightComponent(source: .single(try sheet()))), bare = Entity()
        renderer.lighting.resource = sky
        disabled.isEnabled = false
        renderer.entities.append(bare)
        for source in [disabled, outside, bare] { add(source) }
        // One that has gone.
        add(Entity())
        #expect(try skies().skies.allSatisfy { $0?.first === sky })
        renderer.lighting.resource = nil
        #expect(try skies().skies.allSatisfy { $0 == nil })
    }

    @Test func anEntityLightsItself() throws {
        let sky = try sheet()
        weak var gone: ModelEntity?
        do {
            let model = add()
            model.components.set(ImageBasedLightComponent(source: .single(sky)))
            model.components.set(ImageBasedLightReceiverComponent(imageBasedLight: model))
            #expect(try skies().skies[0]?.first === sky)
            gone = model
            renderer.entities.removeAll { $0 === model }
        }
        #expect(gone == nil)
    }

    // MARK: How much of it

    @Test(arguments: [(Float(0.25), SIMD2<Float>(1.5, 0.5)), (0, SIMD2(2, 0)), (1.5, SIMD2(-1, 3))]) func goesBetweenTwo(part: Float, strengths: SIMD2<Float>) throws {
        let first = try sheet(), second = try sheet()
        add(light(.blend(first, second, part), exponent: 1))
        let (frame, skies) = try skies()
        #expect(skies[0]?.first === first)
        #expect(skies[0]?.second === second)
        #expect(skies[0]?.strengths == strengths)
        #expect(frame.countSkies(of: frame.draws[0]) == 2)
    }

    @Test func strengthStaysANumber() throws {
        renderer.lighting.resource = try sheet()
        add()
        for (exponent, strength) in [(Float.infinity, Float(65504)), (-.infinity, 0), (.nan, 0), (200, 65504)] {
            renderer.lighting.intensityExponent = exponent
            #expect(try skies().skies[0]?.strengths.x == strength)
        }
    }

    @Test func turnsWithItsEntityIfAsked() throws {
        let source = light(.single(try sheet()))
        source.transform = Transform(scale: SIMD3(3, 1, 2), rotation: simd_quatf(angle: .pi / 2, axis: SIMD3(0, 1, 0)), translation: SIMD3(5, 0, 0))
        add(source)
        #expect(try skies().skies[0]?.turn == simd_float3x3(diagonal: SIMD3(1, 1, 1)))
        source.components[ImageBasedLightComponent.self]?.inheritsRotation = true
        // What was towards +z of it lies towards +x now.
        let turned = try #require(try skies().skies[0]?.turn) * SIMD3(1, 0, 0)
        #expect(abs(turned.x) < 1e-6 && abs(turned.y) < 1e-6 && abs(turned.z - 1) < 1e-6)
    }

    @Test func onlyWhatIsLitAlikeIsDrawnAtOnce() throws {
        let first = light(.single(try sheet())), second = light(.single(try sheet())), material = SimpleMaterial()
        for index in 0..<60 { add(index % 2 == 0 ? first : second, material) }
        let (frame, skies) = try skies()
        #expect(frame.batches.count == 2)
        #expect(frame.batches.allSatisfy { batch in batch.count == 30 && batch.allSatisfy { skies[$0]?.first === skies[batch.lowerBound]?.first } })
    }

    // MARK: What it is made of

    private func cube(_ size: Int = 2, levels: Int = 1) throws -> LowLevelTexture {
        var descriptor = LowLevelTexture.Descriptor(pixelFormat: .rgba8Unorm, width: size, height: size, mipmapLevelCount: levels, textureUsage: .shaderRead)
        descriptor.textureType = .typeCube
        return try LowLevelTexture(descriptor: descriptor)
    }

    private func fill(_ texture: LowLevelTexture, face: Int, level: Int = 0, with value: UInt8) {
        let size = max(1, texture.descriptor.width >> level), bytes = [UInt8](repeating: value, count: size * size * 4)
        texture.storage.write(bytes, bytesPerRow: size * 4, MTLSize(width: size, height: size, depth: 1), at: MTLOrigin(), face: face, level: level)
    }

    @Test func aCubeHasSixFacesOfLevels() throws {
        let texture = try cube(levels: 2), resource = try TextureResource(from: texture)
        fill(texture, face: 3, with: 7)
        fill(texture, face: 5, level: 1, with: 9)
        #expect(resource.storage.faces == 6)
        #expect(!resource.isFlat)
        #expect(resource.storage.levels.map(\.width) == [2, 1, 2, 1, 2, 1, 2, 1, 2, 1, 2, 1])
        #expect(resource.storage.levels.map { $0.bytes[0] } == [0, 0, 0, 0, 0, 0, 7, 0, 0, 0, 0, 9])
    }

    @Test func aCubesFacesAreSquare() throws {
        var descriptor = LowLevelTexture.Descriptor(pixelFormat: .rgba8Unorm, width: 4, height: 2, textureUsage: .shaderRead)
        descriptor.textureType = .typeCube
        #expect(throws: (any Error).self) { try LowLevelTexture(descriptor: descriptor) }
    }

    /// As on Apple: one made from a cube is what the cube was, and one that a
    /// game has filtered itself reads its textures as they are.
    @Test func keepsWhatItWasMadeOf() throws {
        let texture = try cube(levels: 2), resource = try TextureResource(from: texture)
        fill(texture, face: 1, with: 5)
        let made = try EnvironmentResource(cube: resource, options: .init(samplingQuality: .high, specularCubeDimension: 1)), own = try EnvironmentResource(skybox: nil, specular: resource, diffuse: resource)
        fill(texture, face: 1, with: 6)
        guard case let .cube(storage) = made.source, case let .filtered(specular, _) = own.source else { Issue.record("made of something else"); return }
        #expect(storage.levels.map { $0.bytes[0] } == [0, 5, 0, 0, 0, 0])
        #expect(made.dimension == 1)
        #expect(specular === resource)
    }

    @Test func isMadeOfNothingElse() throws {
        let flat = try TextureResource(from: LowLevelTexture(descriptor: .init(pixelFormat: .rgba8Unorm, width: 2, height: 2, textureUsage: .shaderRead))), cube = try TextureResource(from: cube())
        #expect(throws: (any Error).self) { try EnvironmentResource(cube: flat, options: .init()) }
        #expect(throws: (any Error).self) { try EnvironmentResource(skybox: nil, specular: cube, diffuse: flat) }
        #expect(throws: (any Error).self) { try EnvironmentResource(equirectangular: RasterImage(width: 0, height: 0, pixels: [])) }
    }
}
