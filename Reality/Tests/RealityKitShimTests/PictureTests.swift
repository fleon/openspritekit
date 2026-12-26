import Foundation
import PlatformReality
import PlatformServices
import RealityKitShim
@testable import RealityParity
import SpriteKitShim
import Testing

/// Every parity scene drawn through ANGLE, against Apple's picture of it.
/// Needs a Mac with an ANGLE (`Port.angle`).
@Suite(.serialized, .enabled(if: Port.angle != nil)) struct PictureTests {
    @Test func scenesLookAlike() throws {
        let port = try #require(Port())
        for scene in ParityScene.all {
            let apple = try Picture(contentsOf: AppleNumbers.folder.appendingPathComponent("\(scene.name).picture"))
            let result = Comparison(apple: apple, port: try port.draw(scene), tolerance: scene.tolerance)
            #expect(result.outliers <= scene.outliers, "\(scene.name): \(result)")
        }
    }

    /// What is behind an `SKView` reaches the screen as sRGB, the right way up.
    /// One is drawn straight into the texture, the other over a background.
    @Test(arguments: ["shapes", "toned"]) func aBackdropKeepsColoursAndPlaces(name: String) throws {
        #expect(try #require(Port()).misplaced(#require(ParityScene.all.first { $0.name == name })) == 0)
    }

    /// Specks are let through, and nothing in one piece, however small.
    @Test func onlySpecksAreAlike() {
        let width = 64, whole = [Float](repeating: 100, count: width * 64 * 4)
        func isAlike(_ pixels: [(x: Int, y: Int)], by change: Float = 50) -> Bool {
            var other = whole
            for (x, y) in pixels { other[(y * width + x) * 4 + 1] += change }
            return Port.isAlike(whole, other, width: width, within: 2) && Port.isAlike(other, whole, width: width, within: 2)
        }
        #expect(isAlike([]))
        #expect(isAlike((0..<10).map { ($0 * 6, $0 * 5) }))
        #expect(!isAlike((0..<11).map { ($0 * 5, $0 * 5) }))
        #expect(!isAlike([(9, 9), (10, 9), (9, 10), (10, 10)]))
        #expect(!isAlike([(62, 62), (63, 62), (62, 63), (63, 63)]))
        // Not beside each other, but at the two ends of a row.
        #expect(isAlike([(63, 9), (0, 10), (63, 10), (0, 11)]))
        #expect(isAlike((0..<4096).map { ($0 % 64, $0 / 64) }, by: 2))
        #expect(!isAlike((0..<4096).map { ($0 % 64, $0 / 64) }, by: .nan))
    }

    /// With shadows, lamps, environments and shaders of the game's own.
    @Test(arguments: ["shapes", "environments-apart", "moved-by-sun", "faded", "own-shaders"]) func aPictureStaysUntilTheNextIsReady(name: String) throws {
        let port = try #require(Port()), scene = try #require(ParityScene.all.first { $0.name == name })
        #expect(try port.buildsBeside(scene).isRight)
        // The same by a thread of the shell's, though here it is this one.
        let shell = Programs()
        SKView.backdropPrograms = { shell }
        defer { SKView.backdropPrograms = nil }
        #expect(try port.buildsBeside(scene).isRight)
        #expect(shell.asked.values.count { $0 == nil } > 2)
    }

    /// Builds one each time it is asked about any.
    private final class Programs: SKViewBackdropPrograms {
        /// By name, until they are taken.
        var asked: [String: (vertex: String, fragment: String)?] = [:]
        private var isBuilt: Set<String> = []

        func submit(key: String, vertex: String, fragment: String) { asked[key] = (vertex, fragment) }
        func isUnderWay(_ key: String) -> Bool { !isBuilt.insert(key).inserted ? false : true }
        func take(_ key: String) -> UInt32? {
            guard case let (vertex, fragment)?? = asked.updateValue(nil, forKey: key) else { return nil }
            return Port.program(vertex: vertex, fragment: fragment)
        }
    }

    /// Drawn with one more like it, a model takes another program, which has
    /// been built by then.
    @Test func oneMoreAlikeIsThereAtOnce() throws {
        let port = try #require(Port()), reality = try RealityRenderer(), backdrop = RealityBackdrop(reality, gl: port.renderer), ball = MeshResource.generateSphere(radius: 0.5)
        reality.orthographic(from: SIMD3(0, 0, 10), height: 4)
        backdrop.buildsBeside = true
        func isHeld() -> Bool {
            backdrop.render(width: 32, height: 32, elapsed: 0)
            return backdrop.isHeld
        }
        reality.add(ball, [surface(.white, roughness: 0.5)])
        #expect(isHeld())
        #expect((0..<100_000).contains { _ in !isHeld() })
        // The other one is on its way.
        let end = Date(timeIntervalSinceNow: 20)
        while port.renderer.isBuildingAhead, Date() < end { #expect(!isHeld()) }
        #expect(!port.renderer.isBuildingAhead)
        reality.add(ball, [surface(.white, roughness: 0.5)], at: SIMD3(1, 0, 0))
        #expect(!isHeld())
        reality.add(ball, [surface(.white, roughness: 0.5, metallic: 1)], at: SIMD3(-1, 0, 0))
        #expect(!isHeld())
        reality.add(ball, [UnlitMaterial(color: .white)], at: SIMD3(-1, 1, 0))
        #expect(isHeld())
    }

    /// What no frame waits for is begun one at a time, so that what one comes
    /// to want has no more than that before it.
    @Test func buildsOneAheadAtATime() throws {
        let port = try #require(Port()), reality = try RealityRenderer(), backdrop = RealityBackdrop(reality, gl: port.renderer), shell = Programs()
        SKView.backdropPrograms = { shell }
        defer {
            SKView.backdropPrograms = nil
            port.renderer.contextWillGo()
        }
        port.renderer.contextWillGo()
        backdrop.buildsBeside = true
        try ParityScene.shapes.build(reality)
        reality.add(.generateSphere(radius: 0.5), [UnlitMaterial(color: .white)])
        func draw() { backdrop.render(width: 32, height: 32, elapsed: 0) }
        draw()
        let wanted = shell.asked.count
        for _ in 0..<1000 where backdrop.isHeld { draw() }
        #expect(!backdrop.isHeld && shell.asked.count <= wanted + 1)
        #expect(port.renderer.isBuildingAhead)
        for _ in 0..<1000 where port.renderer.isBuildingAhead {
            let before = shell.asked.count
            draw()
            #expect(!backdrop.isHeld && shell.asked.count <= before + 1)
        }
        #expect(!port.renderer.isBuildingAhead && shell.asked.count > wanted + 1)
    }

    /// The time that went by without a picture, and once.
    @Test func timeIsMadeUpFor() throws {
        let port = try #require(Port()), reality = try RealityRenderer(), backdrop = RealityBackdrop(reality, gl: port.renderer)
        reality.orthographic(from: SIMD3(0, 0, 10), height: 4)
        port.renderer.contextWillGo()
        backdrop.buildsBeside = true
        let ball = reality.add(.generateSphere(radius: 0.5), [surface(.white, roughness: 0.5)])
        ball.move(to: Transform(translation: SIMD3(100, 0, 0)), relativeTo: nil, duration: 100, timingFunction: .linear)
        backdrop.render(width: 32, height: 32, elapsed: 0)
        #expect(backdrop.isHeld)
        for _ in 0..<4 { backdrop.render(width: 32, height: 32, elapsed: 0) }
        var time = 0.0
        while backdrop.isHeld || time < 1, time < 50 {
            time += 1 / 1024
            backdrop.render(width: 32, height: 32, elapsed: 1 / 1024)
        }
        #expect(!backdrop.isHeld)
        #expect(abs(Double(ball.position.x) - time) < 0.01)
        // None of it while there is nothing behind the view.
        let shell = Programs()
        SKView.backdropPrograms = { shell }
        defer { SKView.backdropPrograms = nil }
        port.renderer.contextWillGo()
        backdrop.render(width: 32, height: 32, elapsed: 0)
        backdrop.render(width: 32, height: 32, elapsed: 10)
        #expect(backdrop.isHeld)
        backdrop.wasTakenAway()
        backdrop.render(width: 32, height: 32, elapsed: 0)
        while backdrop.isHeld { backdrop.render(width: 32, height: 32, elapsed: 0) }
        #expect(abs(Double(ball.position.x) - time) < 0.01)
    }

    /// Nothing of the next picture shows while only its effect isn't there.
    @Test func aPictureStaysForItsEffect() throws {
        #expect(try #require(Port()).staysForEffect(.shapes))
    }

    /// What the game draws meanwhile, as when a clip ends, is all there.
    @Test func whatTheGameDrawsMeanwhileIsWhole() throws {
        let port = try #require(Port()), reality = try RealityRenderer(), backdrop = RealityBackdrop(reality, gl: port.renderer)
        port.renderer.contextWillGo()
        backdrop.buildsBeside = true
        try ParityScene.shapes.build(reality)
        let ball = reality.add(.generateSphere(radius: 0.1), [surface(.white, roughness: 0.5)])
        var inside: Picture?
        let end = reality.subscribe(to: AnimationEvents.PlaybackCompleted.self) { _ in inside = try? port.draw(.shapes) }
        ball.move(to: Transform(translation: SIMD3(1, 0, 0)), relativeTo: nil, duration: 0.5)
        backdrop.render(width: 32, height: 32, elapsed: 0.25)
        port.renderer.contextWillGo()
        backdrop.render(width: 32, height: 32, elapsed: 1)
        while backdrop.isHeld { backdrop.render(width: 32, height: 32, elapsed: 0) }
        end.cancel()
        let after = try port.draw(.shapes)
        let picture = try #require(inside)
        #expect(zip(picture.values, after.values).allSatisfy { abs($0 - $1) < 0.01 })
    }

    /// Where nothing can be drawn there is nothing to wait for.
    @Test(.timeLimit(.minutes(1))) func nobodyWaitsForWhatCannotBe() async throws {
        let port = try #require(Port()), view = SKView(bounds: .zero), backdrop = RealityBackdrop(try RealityRenderer(), gl: port.renderer), other = RealityBackdrop(try RealityRenderer(), gl: port.renderer)
        backdrop.buildsBeside = true
        backdrop.show(behind: view)
        let waiting = Task { await backdrop.shown() }
        await Task.yield()
        // No texture is of that size.
        backdrop.render(width: 0, height: 0, elapsed: 0)
        await waiting.value
        // Another has taken its place.
        let late = Task { await backdrop.shown() }
        await Task.yield()
        other.show(behind: view)
        await late.value
        await backdrop.shown()
        other.hide()
    }

    @Test func whoWaitsForAPictureIsTold() async throws {
        let port = try #require(Port()), view = SKView(bounds: .zero), reality = try RealityRenderer()
        try ParityScene.shapes.build(reality)
        let backdrop = RealityBackdrop(reality, gl: port.renderer)
        backdrop.buildsBeside = true
        // There is nothing to wait for.
        await backdrop.shown()
        backdrop.show(behind: view)
        var isShown = false, left = 100_000
        let waiting = Task { await backdrop.shown(); isShown = true }
        while !isShown, left > 0 {
            await Task.yield()
            backdrop.render(width: 64, height: 64, elapsed: 0)
            #expect(!isShown || !backdrop.isHeld)
            backdrop.present()
            left -= 1
        }
        #expect(isShown)
        await waiting.value
        // One that waits for no picture any more goes on.
        let other = Task { await backdrop.shown() }
        await Task.yield()
        backdrop.hide()
        await other.value
    }

    @Test func aBackdropIsBehindOneViewAtATime() throws {
        let port = try #require(Port()), first = SKView(bounds: .zero), second = SKView(bounds: .zero)
        let backdrop = RealityBackdrop(try RealityRenderer(), gl: port.renderer), other = RealityBackdrop(try RealityRenderer(), gl: port.renderer)
        backdrop.show(behind: first)
        backdrop.show(behind: second)
        #expect(first.backdrop == nil && !first.allowsTransparency)
        #expect(second.backdrop === backdrop && second.allowsTransparency)
        // What another has taken the place of has nothing to take away.
        other.show(behind: second)
        backdrop.hide()
        #expect(second.backdrop === other && second.allowsTransparency)
        other.hide()
        #expect(second.backdrop == nil && !second.allowsTransparency)
    }

    @Test(arguments: ["instances", "environments-apart", "bright-cube"]) func aSceneThatHasGoneLeavesNothing(name: String) throws {
        #expect(try #require(Port()).leftBehind(#require(ParityScene.all.first { $0.name == name })) == 0)
    }

    @Test(arguments: ["instances", "environments-apart", "bright-cube"]) func aSceneOutlivesItsContext(name: String) throws {
        #expect(try #require(Port()).outlivesContext(#require(ParityScene.all.first { $0.name == name })))
    }

    /// The same all round, whatever the size of the picture it is made from.
    @Test(arguments: [(1, 1), (3, 2), (5, 3), (127, 60), (512, 256)]) func anEnvironmentIsMadeOfAnySize(width: Int, height: Int) throws {
        let port = try #require(Port())
        for dimension in [nil, 1, 3, 5000] {
            let sheet = RasterImage(width: width, height: height, pixels: [UInt8](repeating: 188, count: width * height * 4))
            let sky = try EnvironmentResource(equirectangular: sheet, options: .init(specularCubeDimension: dimension))
            let scene = ParityScene(name: "even", width: 32, height: 32) { renderer in
                renderer.cameraSettings.isToneMappingEnabled = false
                renderer.orthographic(from: SIMD3(0, 0, 10), height: 1)
                renderer.lighting.resource = sky
                renderer.add(.generateSphere(radius: 2), [surface(.white, roughness: 0.5, metallic: 1)])
            }
            // 188 is half as bright as white.
            let middle = try port.draw(scene)[16, 16]
            #expect(abs(middle.x - 0.503) < 0.003, "\(middle) at \(dimension ?? 0)")
        }
    }

    /// As on Apple, a texture may be another by the time it is read.
    @Test func aFilteredEnvironmentMayGoFlat() throws {
        func texture(_ type: MTLTextureType) throws -> LowLevelTexture {
            var descriptor = LowLevelTexture.Descriptor(pixelFormat: .rgba16Float, width: 4, height: 4, textureUsage: .shaderRead)
            descriptor.textureType = type
            return try LowLevelTexture(descriptor: descriptor)
        }
        let port = try #require(Port()), resource = try TextureResource(from: texture(.typeCube)), sky = try EnvironmentResource(skybox: nil, specular: resource, diffuse: resource)
        try resource.replace(with: texture(.type2D))
        func middle(_ sky: EnvironmentResource) throws -> Float {
            try port.draw(ParityScene(name: "flat", width: 8, height: 8) { renderer in
                renderer.orthographic(from: SIMD3(0, 0, 10), height: 1)
                renderer.lighting.resource = sky
                renderer.add(.generateSphere(radius: 2), [surface(.white, roughness: 0.5)])
            })[4, 4].x
        }
        // The light of the one before it isn't its own.
        #expect(try middle(EnvironmentResource(equirectangular: RasterImage(width: 4, height: 2, pixels: [UInt8](repeating: 255, count: 32)))) > 0.5)
        #expect(try middle(sky) == 0)
    }

    /// Not what a Mac's GPU gets wrong: `Scripts/on-device.sh` has a phone's.
    @Test func aHeavyPassKeepsItsEdges() throws {
        #expect(try #require(Port()).strained() == 0)
    }

    @Test func depthFirstChangesNothing() throws {
        let port = try #require(Port())
        for scene in ParityScene.all { #expect(try port.depthFirstDiffers(scene) == 0, "\(scene.name)") }
    }

    @Test func keptShadowsAreAsWholeOnes() throws {
        let (pixels, frames) = try #require(Port()).keptShadowsDiffer()
        #expect(pixels == 0)
        #expect(frames > 20)
    }

    /// A game's shader that doesn't compile stands out, and takes nothing else
    /// with it.
    @Test func aBrokenShaderIsMagenta() throws {
        let port = try #require(Port())
        let library = try #require(MTLCreateSystemDefaultDevice()).makeLibrary(source: "void broken() { surface_set_base_color(1); }", options: nil)
        let scene = ParityScene(name: "broken", width: 64, height: 32) { renderer in
            renderer.cameraSettings.isToneMappingEnabled = false
            renderer.cameraSettings.colorBackground = .color(gray(0))
            renderer.orthographic(from: V3(0, 5, 0.01), height: 2)
            renderer.sun(from: V3(0, 5, 1), lux: 1000, shadow: .init(shadowProjection: .fixed(zNear: 0.1, zFar: 30, orthographicScale: 6), depthBias: 1))
            renderer.add(.generatePlane(width: 1.5, depth: 1.5), [try CustomMaterial(surfaceShader: .init(named: "broken", in: library), lightingModel: .lit)], at: V3(-1, 0, 0))
            renderer.add(.generatePlane(width: 1.5, depth: 1.5), [UnlitMaterial(color: .white)], at: V3(1, 0, 0))
        }
        let picture = try port.draw(scene)
        func pixel(_ x: Int) -> [Float] { Array(picture.values[(16 * 64 + x) * 4..<(16 * 64 + x) * 4 + 4]) }
        #expect(pixel(16) == [1, 0, 1, 1])
        #expect(pixel(48).allSatisfy { abs($0 - 1) < 0.01 })
    }

    /// Metal's names are the port's macros, but for what the game defines
    /// itself, where an `#if` keeps that.
    @Test func aNameOfMetalsIsTheGamesWhereItDefinesIt() throws {
        let port = try #require(Port())
        let given = "float saturate(float x) { return x * 0.5; }"
        for (source, value) in [("", 1), (given, 0.5), ("#ifdef NEVER\n\(given)\n#endif", 1), ("#ifndef NEVER\n\(given)\n#endif", 0.5),
                                ("#ifndef NEVER\n#define saturate(x) ((x) * 0.25)\n#endif", 0.25), ("#if 0\n#define saturate(x) x\n#endif", 1)] as [(String, Float)] {
            let library = try #require(MTLCreateSystemDefaultDevice()).makeLibrary(source: source + "\nvoid named() { surface_set_emissive_color(vec3(saturate(1.0))); }", options: nil)
            let picture = try port.draw(ParityScene(name: "named", width: 16, height: 16) { renderer in
                renderer.cameraSettings.isToneMappingEnabled = false
                renderer.orthographic(from: V3(0, 5, 0.01), height: 1)
                renderer.add(.generatePlane(width: 4, depth: 4), [try CustomMaterial(surfaceShader: .init(named: "named", in: library), lightingModel: .unlit)], at: V3())
            })
            #expect(abs(picture.values[(8 * 16 + 8) * 4] - value) < 0.01, "\(source)")
        }
    }

    /// As on Apple.
    @Test func tellsNobodyOfAFrameByNoCamera() throws {
        let port = try #require(Port())
        defer { withExtendedLifetime(port) {} }
        let renderer = try RealityRenderer(), camera = PerspectiveCamera(), told = Locked(0)
        renderer.entities.append(camera)
        let texture = try #require(MTLCreateSystemDefaultDevice()?.makeTexture(descriptor: .texture2DDescriptor(pixelFormat: .rgba16Float, width: 8, height: 8, mipmapped: false)))
        let output = try RealityRenderer.CameraOutput(.singleProjection(colorTexture: texture)), tell: @Sendable (RealityRenderer) -> Void = { _ in told.withLock { $0 += 1 } }
        for (seenBy, count) in [(camera, 2), (nil, 2), (camera, 4)] as [(Entity?, Int)] {
            renderer.activeCamera = seenBy
            try renderer.updateAndRender(deltaTime: 0, cameraOutput: output, whenScheduled: tell, onComplete: tell)
            #expect(told.withLock { $0 } == count)
        }
    }
}
