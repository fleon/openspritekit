import Foundation
import PlatformReality
import SpriteKitShim

/// The demo: a little of each thing the port draws, turning slowly under a
/// SpriteKit scene. This file is the same on Apple's platforms, where Apple's
/// RealityKit draws it.
@available(iOS 26.0, macCatalyst 26.0, *)
public enum RealityDemo {
    /// Whether the 3D scene has been seen, and nothing covers it.
    fileprivate(set) static var isShown = false
    private static var shown: (stage: Stage, backdrop: RealityBackdrop)?

    /// The interface, with the 3D scene behind the view it is for.
    public static func makeScene(for view: SKView, size: CGSize, title: String, subtitle: String) -> SKScene {
        do {
            // The scene is made again when the view's size changes, and what is
            // behind it stays.
            let (stage, backdrop) = try shown ?? {
                let stage = try Stage(), backdrop = RealityBackdrop(stage.renderer)
                backdrop.postEffect = stage.grade
                return (stage, backdrop)
            }()
            shown = (stage, backdrop)
            backdrop.show(behind: view)
            let scene = InterfaceScene(size: size, title: title, subtitle: subtitle, stage: stage)
            if !isShown { scene.wait(for: backdrop) }
            return scene
        } catch {
            print("RealityKit: \(error)")
            return SKScene(size: size)
        }
    }
}

/// The demo's shaders aren't where they are looked for.
private struct MissingShaders: Error {}

/// Nothing was drawn.
private struct NoPicture: Error {}

/// What is in 3D.
@available(iOS 26.0, macCatalyst 26.0, *)
final class Stage {
    let renderer: RealityRenderer
    let grade: RealityPostEffect
    private let camera = PerspectiveCamera()
    /// Left where a tap met something, for a moment.
    private let mark = ModelEntity(mesh: .generateCylinder(height: 0.02, radius: 0.16), materials: [UnlitMaterial(color: SKColor(red: 1, green: 0.85, blue: 0.3, alpha: 1))])
    private let middle = Entity()
    private let ring = Entity()
    private let reeds: [ModelEntity]
    /// Lamps that go round among the posts, and one from above that looks for
    /// the ball.
    private let lamps: [Entity]
    private let spot = SpotLight()
    private let lean: AnimationResource
    /// What leans in the wind, by the reed.
    private var leaning: [Int: AnimationPlaybackController] = [:]
    private var isUp = false

    init() throws {
        renderer = try RealityRenderer()
        renderer.cameraSettings.colorBackground = .color(SKColor(red: 0.13, green: 0.16, blue: 0.24, alpha: 1).cgColor)
        renderer.cameraSettings.isToneMappingEnabled = false

        camera.camera = PerspectiveCameraComponent(near: 0.1, far: 60, fieldOfViewInDegrees: 38)
        camera.look(at: SIMD3(0, 0.4, 0), from: SIMD3(0, 4.6, 9), relativeTo: nil)
        renderer.entities.append(camera)
        renderer.activeCamera = camera

        let sun = DirectionalLight()
        sun.light = DirectionalLightComponent(color: SKColor(red: 1, green: 0.94, blue: 0.84, alpha: 1), intensity: 1000)
        sun.look(at: SIMD3(0, 0, 0), from: SIMD3(4, 9, 5), relativeTo: nil)
        sun.shadow = .init(shadowProjection: .automatic(maximumDistance: 24), depthBias: 1)
        renderer.entities.append(sun)
        renderer.lighting.resource = try Self.evening()

        let floor = ModelEntity(mesh: .generatePlane(width: 40, depth: 40), materials: [Self.plain(SKColor(red: 0.42, green: 0.47, blue: 0.55, alpha: 1), roughness: 0.9)])
        floor.generateCollisionShapes(recursive: false)
        renderer.entities.append(floor)

        // One with a shader of the game's own, which moves with the time.
        guard let library = MTLCreateSystemDefaultDevice()?.makeDefaultLibrary() else { throw MissingShaders() }
        grade = try RealityPostEffect(named: "grade", in: library, values: [SIMD4(1.15, 0.45, 0, 0)])
        let bands = ModelEntity(mesh: .generateSphere(radius: 1), materials: [try CustomMaterial(surfaceShader: .init(named: "bands", in: library), lightingModel: .lit)])
        bands.position = SIMD3(0, 1, 0)
        bands.collision = CollisionComponent(shapes: [.generateSphere(radius: 1)])
        middle.addChild(bands)
        renderer.entities.append(middle)

        // The ball is of metal, which shows what is all round.
        let solids: [(MeshResource, PhysicallyBasedMaterial)] = [
            (.generateBox(size: 1, cornerRadius: 0.12), Self.plain(SKColor(red: 0.95, green: 0.36, blue: 0.36, alpha: 1), roughness: 0.35)),
            (.generateCone(height: 1.3, radius: 0.6), Self.plain(SKColor(red: 0.98, green: 0.75, blue: 0.25, alpha: 1), roughness: 0.6)),
            (.generateSphere(radius: 0.55), Self.plain(SKColor(red: 0.95, green: 0.95, blue: 0.95, alpha: 1), roughness: 0.1, metallic: 1)),
            (.generateCylinder(height: 1, radius: 0.5), Self.plain(SKColor(red: 0.35, green: 0.6, blue: 0.95, alpha: 1), roughness: 0.5)),
        ]
        for (index, (mesh, material)) in solids.enumerated() {
            let solid = ModelEntity(mesh: mesh, materials: [material])
            let angle = Float(index) * .pi / 2
            solid.position = SIMD3(cos(angle) * 2.7, 0.65, sin(angle) * 2.7)
            // The mesh's own shape, so that a tap beside the cone's tip is one
            // beside it.
            solid.collision = CollisionComponent(shapes: [.generateConvex(from: mesh)])
            ring.addChild(solid)
            // One after another they fade, nearly away and back.
            solid.playAnimation(try .generate(with: FromToByAnimation<Float>(
                from: 1, to: 0.15, duration: 1.6, timing: .easeInOut, bindTarget: .opacity, repeatMode: .autoReverse, delay: Double(index) * 0.8
            )))
        }
        renderer.entities.append(ring)

        // Some that sway, each on joints of its own: one clip, that each is
        // somewhere else in.
        let mesh = try Self.reed(), green = Self.plain(SKColor(red: 0.55, green: 0.85, blue: 0.4, alpha: 1), roughness: 0.6)
        reeds = (0..<14).map { index in
            let reed = ModelEntity(mesh: mesh, materials: [green]), angle = (Float(index) + 0.5) * .pi / 7
            reed.position = SIMD3(cos(angle) * 3.9, 0, sin(angle) * 3.9)
            return reed
        }
        renderer.entities.append(contentsOf: reeds)
        let sway = try Self.clip((0...24).map { 0.2 * sin(Float($0) * .pi / 12) }, over: 3.9).repeat()
        lean = try Self.clip([0.34, 0.4, 0.34], over: 0.5).repeat()
        for (index, reed) in reeds.enumerated() { reed.playAnimation(sway).time = (Double(index) * 0.55).truncatingRemainder(dividingBy: 3.9) }

        // A field of posts: one entity, sent once. Under a shader of the
        // game's own, for only then does each copy cast a shadow.
        let posts = 140
        let data = try LowLevelInstanceData(instanceCount: posts)
        data.withMutableTransforms { transforms in
            for index in 0..<posts {
                let angle = Float(index) * 2.399963, reach = 4.6 + 0.62 * Float(index).squareRoot()
                transforms[index] = Transform(scale: SIMD3(1, 0.5 + 0.12 * Float(index % 7), 1), translation: SIMD3(cos(angle) * reach, 0, sin(angle) * reach)).matrix
            }
        }
        let post = ModelEntity(mesh: .generateBox(width: 0.22, height: 1.4, depth: 0.22), materials: [try CustomMaterial(surfaceShader: .init(named: "post", in: library), lightingModel: .lit)])
        var copies = MeshInstancesComponent()
        copies[partIndex: 0] = .init(data: data)
        post.components.set(copies)
        renderer.entities.append(Stones.count > 0 ? try Stones.field() : post)

        // Two flags whose vertices a shader of the game's own moves, their
        // surface RealityKit's own.
        let cloth = try Self.cloth(), pole = MeshResource.generateCylinder(height: 3.4, radius: 0.04), wood = Self.plain(SKColor(red: 0.75, green: 0.72, blue: 0.68, alpha: 1), roughness: 0.6)
        for (x, tint) in [(Float(-1.95), SKColor(red: 0.95, green: 0.4, blue: 0.3, alpha: 1)), (0.45, SKColor(red: 0.3, green: 0.6, blue: 0.95, alpha: 1))] {
            var waving = try CustomMaterial(from: Self.plain(tint, roughness: 0.8), geometryModifier: .init(named: "flag", in: library))
            waving.faceCulling = .none
            let flag = ModelEntity(mesh: cloth, materials: [waving]), stand = ModelEntity(mesh: pole, materials: [wood])
            stand.position = SIMD3(x, 1.7, -3.2)
            flag.position = SIMD3(0.04, 0.8, 0)
            // It goes further than its mesh does.
            flag.model?.boundsMargin = 0.3
            stand.addChild(flag)
            renderer.entities.append(stand)
        }

        // Each lamp lights what is round it, and is a small ball that is as
        // bright whatever lights it.
        let bulb = MeshResource.generateSphere(radius: 0.09)
        lamps = [SKColor(red: 1, green: 0.55, blue: 0.2, alpha: 1), SKColor(red: 0.3, green: 0.7, blue: 1, alpha: 1), SKColor(red: 1, green: 0.35, blue: 0.6, alpha: 1), SKColor(red: 0.5, green: 1, blue: 0.4, alpha: 1)].map { tint in
            let lamp = PointLight()
            lamp.light = PointLightComponent(color: tint, intensity: 45000, attenuationRadius: 3.6)
            lamp.addChild(ModelEntity(mesh: bulb, materials: [UnlitMaterial(color: tint)]))
            return lamp
        }
        renderer.entities.append(contentsOf: lamps)
        spot.light = SpotLightComponent(color: SKColor(red: 1, green: 0.95, blue: 0.8, alpha: 1), intensity: 260000, innerAngleInDegrees: 16, outerAngleInDegrees: 26, attenuationRadius: 16)
        spot.shadow = .init()
        renderer.entities.append(spot)
        mark.components.set(OpacityComponent(opacity: 0))
        renderer.entities.append(mark)
    }

    /// A tap at a place in the view, from -1 to 1 each way: what it met jumps,
    /// and is marked there.
    func tap(at place: CGPoint, aspect: CGFloat) {
        // The way from the camera through that place, in the camera's space.
        let reach = tan(camera.camera.fieldOfViewInDegrees * .pi / 360)
        let direction = SIMD3(Float(place.x * aspect) * reach, Float(place.y) * reach, -1)
        guard let hit = camera.scene?.raycast(origin: .zero, direction: direction, query: .nearest, relativeTo: camera).first else { return }
        let normal = camera.convert(normal: hit.normal, to: nil), up = SIMD3<Float>(0, 1, 0)
        mark.position = camera.convert(position: hit.position, to: nil)
        mark.orientation = normal.y > 0.999 ? simd_quatf(ix: 0, iy: 0, iz: 0, r: 1) : simd_quatf(from: up, to: normal)
        do {
            mark.playAnimation(try .generate(with: FromToByAnimation<Float>(from: 1, to: 0, duration: 1.2, timing: .easeIn, bindTarget: .opacity)))
            guard hit.entity.parent === ring else { return }
            let still = hit.entity.transform
            hit.entity.playAnimation(try .generate(with: SampledAnimation<Transform>(
                frames: (0...20).map { step in
                    var place = still
                    place.translation.y = 0.65 + 0.9 * sin(Float(step) * .pi / 20)
                    return place
                },
                frameInterval: 0.03, bindTarget: .transform
            )))
        } catch {
            print("RealityKit: \(error)")
        }
    }

    /// Where everything is, `time` seconds in.
    func move(to time: TimeInterval) {
        ring.orientation = simd_quatf(angle: Float(time) * 0.5, axis: SIMD3(0, 1, 0))
        middle.orientation = simd_quatf(angle: Float(time) * -0.35, axis: SIMD3(0, 1, 0))
        for (index, lamp) in lamps.enumerated() {
            let angle = Float(time) * 0.7 + Float(index) * .pi / 2
            lamp.position = SIMD3(cos(angle) * 4.5, 0.8 + 0.25 * sin(Float(time) * 2 + Float(index)), sin(angle) * 4.5)
        }
        spot.look(at: SIMD3(0, 0.6, 0), from: SIMD3(5 * sin(Float(time) * 0.6), 7, 4), relativeTo: nil)
        // The ball goes up every three seconds, and comes down again.
        let isUp = time.truncatingRemainder(dividingBy: 3) > 1.8
        if isUp != self.isUp, let ball = middle.children.first {
            self.isUp = isUp
            ball.move(to: Transform(translation: SIMD3(0, isUp ? 1.9 : 1, 0)), relativeTo: middle, duration: isUp ? 0.7 : 0.5, timingFunction: isUp ? .easeOut : .easeIn)
        }
        // A gust goes round every five seconds: each reed fades into another
        // clip, over the one it plays, and out of it again.
        for (index, reed) in reeds.enumerated() {
            let since = (time - Double(index) * 0.15).truncatingRemainder(dividingBy: 5), isInGust = since > 3 && since < 3.8
            if isInGust, leaning[index] == nil {
                leaning[index] = reed.playAnimation(lean, transitionDuration: 0.5, blendLayerOffset: 1)
            } else if !isInGust, let gone = leaning.removeValue(forKey: index) {
                gone.stop(blendOutDuration: 0.9)
            }
        }
    }

    /// Every joint turned by as much, frame by frame.
    private static func clip(_ turns: [Float], over duration: Float) throws -> AnimationResource {
        try .generate(with: SampledAnimation<JointTransforms>(
            jointNames: (0..<joints).map { "joint \($0)" },
            frames: turns.map { turn in JointTransforms((0..<joints).map { Transform(rotation: simd_quatf(angle: turn, axis: SIMD3(0, 0, 1)), translation: SIMD3(0, $0 == 0 ? 0 : step, 0)) }) },
            frameInterval: duration / Float(turns.count - 1), bindTarget: .jointTransforms
        ))
    }

    private static let joints = 5, step: Float = 0.32

    /// A stalk that hangs on a chain of joints, each vertex on the two nearest.
    private static func reed() throws -> MeshResource {
        let sides = 10, rings = 20, height = step * Float(joints)
        var positions: [SIMD3<Float>] = [], normals: [SIMD3<Float>] = [], indices: [UInt32] = [], influences: [MeshJointInfluence] = []
        for ring in 0...rings {
            let up = Float(ring) / Float(rings), at = max(0, min(up * Float(joints) - 0.5, Float(joints - 1))), low = min(Int(at), joints - 2)
            for side in 0..<sides {
                let angle = Float(side) / Float(sides) * 2 * .pi, out = SIMD3(cos(angle), 0, sin(angle))
                positions.append(out * (0.11 * (1 - up * up) + 0.005) + SIMD3(0, up * height, 0))
                normals.append(out)
                influences += [.init(jointIndex: low, weight: Float(low + 1) - at), .init(jointIndex: low + 1, weight: at - Float(low))]
                guard ring < rings else { continue }
                let a = UInt32(ring * sides + side), b = UInt32(ring * sides + (side + 1) % sides), over = UInt32(sides)
                indices += [a, a + over, b, b, a + over, b + over]
            }
        }
        var part = MeshResource.Part(id: "reed", materialIndex: 0)
        part.positions = .init(positions)
        part.normals = .init(normals)
        part.triangleIndices = .init(indices)
        part.skeletonID = "reed"
        part.jointInfluences = .init(influences: .init(influences), influencesPerVertex: 2)
        var contents = MeshResource.Contents()
        contents.models = [.init(id: "reed", parts: [part])]
        contents.skeletons = [.init(id: "reed", joints: (0..<joints).map { index in
            .init(
                name: "joint \(index)", parentIndex: index == 0 ? nil : index - 1, inverseBindPoseMatrix: Transform(translation: SIMD3(0, -step * Float(index), 0)).matrix,
                restPoseTransform: Transform(translation: SIMD3(0, index == 0 ? 0 : step, 0))
            )
        })]
        return try .generate(from: contents)
    }

    /// Of squares small enough to wave, from x = 0 on.
    private static func cloth() throws -> MeshResource {
        let across = 30, up = 12
        var descriptor = MeshDescriptor(name: "cloth"), indices: [UInt32] = []
        descriptor.positions = .init((0...up).flatMap { y in (0...across).map { x in SIMD3(Float(x) / Float(across) * 1.5, Float(y) / Float(up) * 0.8, 0) } })
        descriptor.normals = .init([SIMD3<Float>](repeating: SIMD3(0, 0, 1), count: (across + 1) * (up + 1)))
        for y in 0..<up {
            for x in 0..<across {
                let a = UInt32(y * (across + 1) + x), over = a + UInt32(across) + 1
                indices += [a, a + 1, over + 1, a, over + 1, over]
            }
        }
        descriptor.primitives = .triangles(indices)
        return try .generate(from: [descriptor])
    }

    /// What is all round: a sky that glows where the sun is, over dark ground.
    private static func evening() throws -> EnvironmentResource {
        let size = CGSize(width: 256, height: 128), format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let picture = UIGraphicsImageRenderer(size: size, format: format).image { context in
            for row in 0..<128 {
                let down = CGFloat(row) / 64
                (down < 1 ? SKColor(red: 0.25 + 0.6 * down * down, green: 0.42 + 0.25 * down, blue: 0.75 - 0.15 * down, alpha: 1) : SKColor(red: 0.16, green: 0.17, blue: 0.2, alpha: 1)).setFill()
                context.fill(CGRect(x: 0, y: CGFloat(row), width: size.width, height: 1))
            }
            // Its middle is towards -z, and what is towards +x a quarter further:
            // where the sun shines from.
            for (radius, alpha) in [(CGFloat(18), 0.25), (12, 0.4), (7, 1)] {
                SKColor(red: 1, green: 0.95, blue: 0.8, alpha: alpha).setFill()
                context.cgContext.fillEllipse(in: CGRect(x: 228 - radius, y: 25 - radius, width: 2 * radius, height: 2 * radius))
            }
        }
        guard let sheet = picture.cgImage else { throw NoPicture() }
        return try EnvironmentResource(equirectangular: sheet)
    }

    static func plain(_ tint: SKColor, roughness: Float, metallic: Float = 0) -> PhysicallyBasedMaterial {
        var material = PhysicallyBasedMaterial()
        material.baseColor = .init(tint: tint)
        material.roughness = .init(scale: roughness)
        material.metallic = .init(scale: metallic)
        return material
    }
}

/// What is in 2D, over it.
@available(iOS 26.0, macCatalyst 26.0, *)
final class InterfaceScene: SKScene {
    private let stage: Stage
    private var start: TimeInterval?
    /// `-HoldAt <seconds>`: when everything stops, for a picture of one moment.
    private let hold = argument("-HoldAt").flatMap(TimeInterval.init)
    /// Over what is behind the view until there is a picture of it, and when it
    /// began to fade.
    private var cover: SKSpriteNode?
    private var hasPicture = false
    private var uncovering: TimeInterval?

    init(size: CGSize, title heading: String, subtitle line: String, stage: Stage) {
        self.stage = stage
        super.init(size: size)
        backgroundColor = .clear
        anchorPoint = CGPoint(x: 0.5, y: 0.5)
        let scale = min(size.width / 800, 1)

        let title = SKLabelNode(fontNamed: "Montserrat-Bold")
        title.text = heading
        title.fontSize = 48 * scale
        title.position = CGPoint(x: 0, y: size.height * 0.36)
        addChild(title)
        let subtitle = SKLabelNode(fontNamed: "Montserrat-Medium")
        subtitle.text = line
        subtitle.fontSize = 20 * scale
        subtitle.fontColor = SKColor(white: 1, alpha: 0.75)
        subtitle.position = CGPoint(x: 0, y: size.height * 0.36 - 34 * scale)
        addChild(subtitle)

        // Half see-through, so that what is behind it shows.
        let bar = SKShapeNode(rectOf: CGSize(width: 420 * scale, height: 72 * scale), cornerRadius: 36 * scale)
        bar.fillColor = SKColor(red: 0.05, green: 0.07, blue: 0.12, alpha: 0.6)
        bar.strokeColor = SKColor(white: 1, alpha: 0.5)
        bar.lineWidth = 2
        bar.position = CGPoint(x: 0, y: -size.height * 0.38)
        addChild(bar)
        for index in 0..<5 {
            let dot = SKShapeNode(circleOfRadius: 14 * scale)
            dot.fillColor = SKColor(red: 1, green: 0.85, blue: 0.3, alpha: 1)
            dot.strokeColor = .clear
            dot.position = CGPoint(x: CGFloat(index - 2) * 64 * scale, y: 0)
            dot.run(.repeatForever(.sequence([.wait(forDuration: Double(index) * 0.12), .scale(to: 0.5, duration: 0.5), .scale(to: 1, duration: 0.5), .wait(forDuration: 0.6 - Double(index) * 0.12)])))
            bar.addChild(dot)
        }
    }

    required init?(coder: NSCoder) { nil }

    /// Dark until there is something behind it. The dots go on meanwhile.
    func wait(for backdrop: RealityBackdrop) {
        let cover = SKSpriteNode(color: SKColor(red: 0.05, green: 0.06, blue: 0.1, alpha: 1), size: size)
        cover.zPosition = -1
        addChild(cover)
        self.cover = cover
        Task { [weak self] in
            await backdrop.shown()
            self?.hasPicture = true
        }
    }

    /// By the clock: an action doesn't count the time of a frame longer than a
    /// second, so where every frame is one its fade would never end.
    private func uncover(at time: TimeInterval) {
        guard hasPicture, let cover else { return }
        let begun = uncovering ?? time
        uncovering = begun
        cover.alpha = 1 - min((time - begun) / 0.4, 1)
        guard cover.alpha <= 0 else { return }
        cover.removeFromParent()
        self.cover = nil
        RealityDemo.isShown = true
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        for touch in touches {
            let place = touch.location(in: self)
            stage.tap(at: CGPoint(x: place.x / size.width * 2, y: place.y / size.height * 2), aspect: size.width / size.height)
        }
    }

    override func update(_ currentTime: TimeInterval) {
        let begun = start ?? currentTime
        start = begun
        let time = currentTime - begun
        stage.move(to: min(time, hold ?? .infinity))
        uncover(at: currentTime)
        if let hold, time >= hold, RealityDemo.isShown { view?.isPaused = true }
    }
}
