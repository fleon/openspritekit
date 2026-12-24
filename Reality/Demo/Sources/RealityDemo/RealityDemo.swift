import Foundation
import RealityGLES
import RealityKitShim
import ShellDemo
import SpriteKitShim

/// The demo: a little of each thing the port draws, turning slowly under a
/// SpriteKit scene.
public enum RealityDemo {
    /// Draws every `RealityRenderer`: one for the shell's one context.
    private static let gl = RealityGLRenderer()
    private static var stage: Stage?

    /// Has the shells' demo controller show it. Before a shell starts.
    public static func install(subtitle: String, quit: @escaping @MainActor () -> Void) {
        DemoController.title = "3D under SpriteKit"
        DemoController.subtitle = subtitle
        DemoController.quit = quit
        DemoController.makeScene = { view, size in
            do {
                // The scene is made again when the view's size changes, and
                // what is behind it stays.
                let stage = try stage ?? Stage()
                Self.stage = stage
                if view.backdrop == nil { view.backdrop = RealityBackdrop(stage.renderer, gl: gl) }
                view.allowsTransparency = true
                return InterfaceScene(size: size, stage: stage)
            } catch {
                print("RealityKit: \(error)")
                return SKScene(size: size)
            }
        }
    }
}

/// What is in 3D.
final class Stage {
    let renderer: RealityRenderer
    private let middle = Entity()
    private let ring = Entity()

    init() throws {
        renderer = try RealityRenderer()
        renderer.cameraSettings.colorBackground = .color(SKColor(red: 0.13, green: 0.16, blue: 0.24, alpha: 1).cgColor)
        renderer.cameraSettings.isToneMappingEnabled = false

        let camera = PerspectiveCamera()
        camera.camera = PerspectiveCameraComponent(near: 0.1, far: 60, fieldOfViewInDegrees: 38)
        camera.look(at: SIMD3(0, 0.4, 0), from: SIMD3(0, 4.6, 9), relativeTo: nil)
        renderer.entities.append(camera)
        renderer.activeCamera = camera

        let sun = DirectionalLight()
        sun.light = DirectionalLightComponent(color: SKColor(red: 1, green: 0.94, blue: 0.84, alpha: 1), intensity: 2600)
        sun.look(at: SIMD3(0, 0, 0), from: SIMD3(4, 9, 5), relativeTo: nil)
        sun.shadow = .init(shadowProjection: .automatic(maximumDistance: 24), depthBias: 1)
        renderer.entities.append(sun)
        let sky = DirectionalLight()
        sky.light = DirectionalLightComponent(color: SKColor(red: 0.6, green: 0.75, blue: 1, alpha: 1), intensity: 700)
        sky.look(at: SIMD3(0, 0, 0), from: SIMD3(-5, 6, 3), relativeTo: nil)
        renderer.entities.append(sky)

        let floor = ModelEntity(mesh: .generatePlane(width: 40, depth: 40), materials: [Self.plain(SKColor(red: 0.42, green: 0.47, blue: 0.55, alpha: 1), roughness: 0.9)])
        renderer.entities.append(floor)

        // One with a shader of the game's own, which moves with the time.
        guard let library = try MTLCreateSystemDefaultDevice()?.makeLibrary(source: Self.shaders, options: nil) else { return }
        let bands = ModelEntity(mesh: .generateSphere(radius: 1), materials: [try CustomMaterial(surfaceShader: .init(named: "bands", in: library), lightingModel: .lit)])
        bands.position = SIMD3(0, 1, 0)
        middle.addChild(bands)
        renderer.entities.append(middle)

        let solids: [(MeshResource, SKColor, Float)] = [
            (.generateBox(size: 1, cornerRadius: 0.12), SKColor(red: 0.95, green: 0.36, blue: 0.36, alpha: 1), 0.35),
            (.generateCone(height: 1.3, radius: 0.6), SKColor(red: 0.98, green: 0.75, blue: 0.25, alpha: 1), 0.6),
            (.generateSphere(radius: 0.55), SKColor(red: 0.35, green: 0.8, blue: 0.5, alpha: 1), 0.15),
            (.generateCylinder(height: 1, radius: 0.5), SKColor(red: 0.35, green: 0.6, blue: 0.95, alpha: 1), 0.5),
        ]
        for (index, (mesh, tint, roughness)) in solids.enumerated() {
            let solid = ModelEntity(mesh: mesh, materials: [Self.plain(tint, roughness: roughness)])
            let angle = Float(index) * .pi / 2
            solid.position = SIMD3(cos(angle) * 2.7, 0.65, sin(angle) * 2.7)
            ring.addChild(solid)
        }
        renderer.entities.append(ring)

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
        renderer.entities.append(post)
    }

    /// Where everything is, `time` seconds in.
    func move(to time: TimeInterval) {
        ring.orientation = simd_quatf(angle: Float(time) * 0.5, axis: SIMD3(0, 1, 0))
        middle.orientation = simd_quatf(angle: Float(time) * -0.35, axis: SIMD3(0, 1, 0))
    }

    private static func plain(_ tint: SKColor, roughness: Float) -> PhysicallyBasedMaterial {
        var material = PhysicallyBasedMaterial()
        material.baseColor = .init(tint: tint)
        material.roughness = .init(scale: roughness)
        material.metallic = .init(scale: 0)
        return material
    }

    private static let shaders = """
    void bands() {
        vec3 place = geometry_model_position();
        float band = smoothstep(-0.08, 0.08, sin(place.y * 9.0 + sin(place.x * 4.0 + uniforms_time()) * 1.4));
        surface_set_base_color(mix(vec3(0.05, 0.12, 0.3), vec3(0.95, 0.8, 0.55), band));
        surface_set_roughness(mix(0.18, 0.7, band));
    }

    void post() {
        surface_set_base_color(vec3(0.6, 0.64, 0.79));
        surface_set_roughness(0.7);
    }
    """
}

/// What is in 2D, over it.
final class InterfaceScene: SKScene {
    private let stage: Stage
    private var start: TimeInterval?

    init(size: CGSize, stage: Stage) {
        self.stage = stage
        super.init(size: size)
        backgroundColor = .clear
        anchorPoint = CGPoint(x: 0.5, y: 0.5)
        let scale = min(size.width / 800, 1)

        let title = SKLabelNode(fontNamed: "Montserrat-Bold")
        title.text = DemoController.title
        title.fontSize = 48 * scale
        title.position = CGPoint(x: 0, y: size.height * 0.36)
        addChild(title)
        let subtitle = SKLabelNode(fontNamed: "Montserrat-Medium")
        subtitle.text = DemoController.subtitle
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

    override func update(_ currentTime: TimeInterval) {
        let begun = start ?? currentTime
        start = begun
        stage.move(to: currentTime - begun)
    }
}
