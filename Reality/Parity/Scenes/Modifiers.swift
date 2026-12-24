import Foundation
#if SPRITEKIT_SHIM
import RealityKitShim
#else
import AppKit
import RealityKit
#endif

private typealias Shadow = DirectionalLightComponent.Shadow

/// Geometry modifiers: what one reads and what the surface makes of what it
/// sets, and things it moves, with their shadows.
extension ParityScene {
    static let modifiers = [modifierReadings, modifierSettings, modifierCounts, moved, movedStandard, movedBySun, movedBySpot, movedOut]

    /// All one can ask for, a square each, by way of its custom attribute.
    static let modifierReadings = ParityScene(name: "modifier-readings", width: 256, height: 256) { renderer in
        renderer.cameraSettings.isToneMappingEnabled = false
        renderer.cameraSettings.colorBackground = .color(gray(0))
        renderer.orthographic(from: V3(1, 2, 8), height: 6)
        let square = try sheet(bitangent: V3(0.2, 0.9, 0.1), color: SIMD4(0.1, 0.4, 0.7, 0.8), uv1: SIMD2(0.3, 0.6), uv2: SIMD4(0.2, 0.4, 0.6, 0.8)), bare = MeshResource.generatePlane(width: 2, height: 2)
        let dots = try texture(8, 8) { x, y in SIMD4(Float(x) / 8, Float(y) / 8, 0.3, 1) }
        for index in 0..<36 {
            let material = try ShaderPairs.material("told", modifier: "tells", SIMD4(Float(index), 0, 0, 0.7), lit: false) {
                $0.roughness = 0.3
                $0.metallic = 0.6
                $0.specular = 0.9
                $0.opacityThreshold = 0.2
                $0.baseColor.tint = color(0.9, 0.5, 0.2)
                $0.emissiveColor.color = color(0.2, 0.6, 0.9)
                $0.custom.texture = .init(dots)
            }
            let model = renderer.add(index < 33 ? square : bare, [material], at: V3(Float(index % 6) * 0.95 - 2.4, 2.4 - Float(index / 6) * 0.95, 0))
            model.scale = V3(0.42, 0.36, 0.2)
            model.orientation = Transform(yaw: 0.3, roll: 0.2).rotation
        }
    }

    /// What the surface's shader sees of what a modifier sets, and of what it
    /// leaves alone; and how light falls by the normals it sets.
    static let modifierSettings = ParityScene(name: "modifier-settings", width: 320, height: 256) { renderer in
        renderer.cameraSettings.isToneMappingEnabled = false
        renderer.cameraSettings.colorBackground = .color(gray(0))
        renderer.orthographic(from: V3(1, 2, 8), height: 5)
        renderer.sun(from: V3(-3, 5, 6), lux: 1500)
        let square = try sheet(bitangent: V3(0.2, 0.9, 0.1), color: SIMD4(0.1, 0.4, 0.7, 0.8), uv1: SIMD2(0.3, 0.6), uv2: SIMD4(0.2, 0.4, 0.6, 0.8))
        let looks: [(String, String, SIMD4<Float>, Bool)] = [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10].flatMap { reading in ["leaves", "sets"].map { ("reading", $0, SIMD4(Float(reading), 0, 0, 0), false) } }
            + [("told", "sets", SIMD4(), false), ("told", "leaves", SIMD4(), false), ("waves", "sets", SIMD4(5, 0.5, 0.3, 0.6), true), ("passed", "sets", SIMD4(), true), ("passed", "leaves", SIMD4(), true)]
        for (index, (surface, modifier, value, isLit)) in looks.enumerated() {
            let material = try ShaderPairs.material(surface, modifier: modifier, value, lit: isLit) { $0.roughness = 0.4 }
            let model = renderer.add(square, [material], at: V3(Float(index % 6) * 1.05 - 2.6, 1.9 - Float(index / 6) * 0.95, 0))
            model.scale = V3(0.42, 0.42, 0.42)
            model.orientation = Transform(yaw: 0.3, roll: 0.2).rotation
        }
        // Balls that grow by a texture, and a posed one.
        let bumps = try texture(16, 8) { x, y in SIMD4((x + y) % 2 == 0 ? 1 : 0, 0, 0, 1) }
        for (index, name) in ["passed", "smaller"].enumerated() {
            let material = try ShaderPairs.material(name, modifier: "swells", SIMD4(index == 0 ? 0.15 : 2, 0, 0, 0), lit: index == 0) {
                $0.custom.texture = .init(bumps)
                $0.baseColor.tint = color(0.8, 0.5, 0.4)
            }
            renderer.add(.generateSphere(radius: index == 0 ? 0.4 : 0.15), [material], at: V3(Float(index) * 1.3 - 0.4, -1.9, 0))
        }
        let reed = Reed(height: 1.2), own = try ShaderPairs.material("told", modifier: "tells", SIMD4(0, 0, 0, 0), lit: false), mesh = try reed.mesh()
        renderer.add(mesh, [own], at: V3(2, -2.3, 0)).jointTransforms = reed.bend(0.3)
        renderer.add(mesh, [try ShaderPairs.material("told", modifier: "tells", SIMD4(1, 0, 0, 0), lit: false)], at: V3(2.6, -2.3, 0)).jointTransforms = reed.bend(0.3)
    }

    /// How a modifier counts vertices, instances and copies.
    static let modifierCounts = ParityScene(name: "modifier-counts", width: 256, height: 192) { renderer in
        renderer.cameraSettings.isToneMappingEnabled = false
        renderer.cameraSettings.colorBackground = .color(gray(0))
        renderer.orthographic(from: V3(0, 0, 10), height: 3)
        let counting = try ShaderPairs.material("told", modifier: "tells", SIMD4(12, 0, 0, 0), lit: false)
        @MainActor func strip(_ x: Float, _ material: UInt32) -> MeshDescriptor {
            var strip = MeshDescriptor(name: "strip \(material)")
            strip.positions = .init([V3(x, -0.4, 0), V3(x + 0.25, -0.4, 0), V3(x + 0.25, 0.4, 0), V3(x, 0.4, 0)])
            strip.primitives = .triangles([0, 1, 2, 0, 2, 3])
            strip.materials = .allFaces(material)
            return strip
        }
        let strips = try MeshResource.generate(from: [strip(-0.45, 0), strip(-0.12, 1), strip(0.2, 2)])
        renderer.add(strips, [counting, counting, counting], at: V3(-1.4, 0.9, 0))
        renderer.add(strips, [counting, UnlitMaterial(color: color(0.4, 0.4, 0.4)), counting], at: V3(-0.4, 0.9, 0))
        let square = MeshResource.generatePlane(width: 0.8, height: 0.8)
        // More than a few, for alike ones to be drawn at once.
        for index in 0..<30 { renderer.add(square, [counting], at: V3(Float(index % 10) * 0.35 - 1.6, -0.3 - Float(index / 10) * 0.35, 0)).scale = V3(0.35, 0.35, 1) }
        let copies = renderer.add(square, [counting], at: V3(0.7, 0.9, 0)), data = try LowLevelInstanceData(instanceCount: 3)
        data.withMutableTransforms { places in for i in 0..<3 { places[i] = Transform(scale: V3(0.45, 0.9, 1), translation: V3(Float(i) * 0.5 - 0.1, 0, 0)).matrix } }
        copies.components.set(try MeshInstancesComponent(mesh: square, instances: data))
    }

    @MainActor private static func stage(_ renderer: RealityRenderer, height: Float = 7) {
        renderer.cameraSettings.isToneMappingEnabled = false
        renderer.cameraSettings.colorBackground = .color(gray(0.1))
        renderer.orthographic(from: V3(2, 8, 9), to: V3(0, 0.4, 0), height: height)
        renderer.sun(from: V3(-4, 7, 3), lux: 1500, shadow: Shadow(shadowProjection: .fixed(zNear: 0.1, zFar: 30, orthographicScale: 14), depthBias: 1))
        renderer.add(.generatePlane(width: 11, depth: 8), [surface(color(0.8, 0.8, 0.75), roughness: 0.9)])
    }

    /// Reeds that lean, more than a few alike, as copies and posed, with holes,
    /// seen through, unlit, fading, turned and stretched, and one by an offset
    /// in the world.
    static let moved = ParityScene(name: "moved", width: 320, height: 256) { renderer in
        stage(renderer)
        let reed = Reed(), mesh = try reed.mesh(), plain = MeshResource.generateCylinder(height: 1.4, radius: 0.14)
        @MainActor func leaning(_ surface: String = "passed", _ by: Float = 0.35, lit: Bool = true, _ change: (inout CustomMaterial) -> Void = { _ in }) throws -> CustomMaterial {
            try ShaderPairs.material(surface, modifier: "leans", SIMD4(4, by, 0.5, 0), lit: lit) {
                $0.baseColor.tint = color(0.4, 0.8, 0.5)
                $0.roughness = 0.5
                change(&$0)
            }
        }
        let clay = try leaning()
        for index in 0..<28 { renderer.add(plain, [clay], at: V3(Float(index % 14) * 0.55 - 3.7, 0.6, -2.4 + Float(index / 14) * 0.6)).scale = V3(1, 0.8, 1) }
        let copies = renderer.add(plain, [clay], at: V3(-3.4, 0.7, -0.6)), data = try LowLevelInstanceData(instanceCount: 5)
        data.withMutableTransforms { places in for i in 0..<5 { places[i] = Transform(scale: V3(1, 1 - Float(i) * 0.1, 1), rotation: Transform(yaw: Float(i)).rotation, translation: V3(Float(i) * 0.7, 0, 0)).matrix } }
        copies.components.set(try MeshInstancesComponent(mesh: plain, instances: data))
        renderer.add(mesh, [clay], at: V3(0.6, 0, -0.6)).jointTransforms = reed.bend(0.2)
        renderer.add(mesh, [try leaning("holes") { $0.faceCulling = .none }], at: V3(1.5, 0, -0.6)).jointTransforms = reed.bend(0.1, 0.2)
        let square = MeshResource.generatePlane(width: 0.9, height: 1.2)
        renderer.add(square, [try leaning("holes") { $0.faceCulling = .none }], at: V3(2.6, 0.7, -0.6))
        renderer.add(square, [try leaning { $0.blending = .transparent(opacity: 0.5) }], at: V3(-3.2, 0.7, 1))
        renderer.add(square, [try leaning(lit: false) { $0.emissiveColor.color = color(0.8, 0.5, 0.2) }], at: V3(-2.1, 0.7, 1))
        let fading = renderer.add(plain, [clay], at: V3(-1.1, 0.8, 1))
        fading.components.set(OpacityComponent(opacity: 0.5))
        let turned = renderer.add(plain, [clay], at: V3(0.1, 0.8, 1))
        turned.transform = Transform(scale: V3(1.4, 0.7, 0.8), rotation: Transform(pitch: 0.4, yaw: 0.6, roll: 0.3).rotation, translation: V3(0.1, 0.8, 1))
        let pushed = renderer.add(plain, [try ShaderPairs.material("passed", modifier: "pushes", SIMD4(0.5, 0.2, 0.1, 0)) { $0.roughness = 0.5 }], at: V3(1, 0.8, 1))
        pushed.transform = Transform(scale: V3(1.4, 0.7, 0.8), rotation: Transform(pitch: 0.4, yaw: 0.6, roll: 0.3).rotation, translation: V3(1, 0.8, 1))
    }

    /// Materials of RealityKit's own under a modifier: textured, bumpy, cut out,
    /// seen through, unlit, and values changed once they are there.
    static let movedStandard = ParityScene(name: "moved-standard", width: 320, height: 256) { renderer in
        stage(renderer)
        let square = MeshResource.generatePlane(width: 1.1, height: 1.1), modifier = CustomMaterial.GeometryModifier(named: "leans", in: ShaderPairs.library)
        let checks = try texture(64, 64) { x, y in (x / 16 + y / 16) % 2 == 0 ? SIMD4(1, 0.8, 0.2, 1) : SIMD4(0.2, 0.4, 0.8, 1) }, holed = try texture(64, 64) { x, y in (x / 16 + y / 16) % 2 == 0 ? SIMD4(1, 0.8, 0.2, 1) : SIMD4(0.2, 0.4, 0.8, 0.2) }
        let bumps = try texture(64, 64) { x, y in SIMD4(0.5 + 0.3 * sin(Float(x) * .pi / 16), 0.5 + 0.2 * cos(Float(y) * .pi / 8), 0.9, 1) }
        var index = 0
        @MainActor func put(_ material: any Material, _ change: (inout CustomMaterial) -> Void = { _ in }) throws {
            var moved = try CustomMaterial(from: material, geometryModifier: modifier)
            moved.custom.value = SIMD4(4, 0.3, 0.5, 0)
            change(&moved)
            renderer.add(square, [moved], at: V3(Float(index % 5) * 1.5 - 3.2, 0.8, Float(index / 5) * 1.7 - 2.2))
            index += 1
        }
        var clay = surface(color(0.85, 0.5, 0.3), roughness: 0.4)
        try put(clay)
        clay.baseColor.texture = .init(checks)
        try put(clay)
        clay.normal = .init(texture: .init(bumps))
        try put(clay)
        try put(clay) { $0.baseColor.tint = color(0.3, 0.9, 0.4); $0.roughness = 0.8 }
        var glowing = surface(color(0.2, 0.2, 0.2), roughness: 0.8)
        glowing.emissiveColor = .init(color: color(0.2, 0.5, 0.1), texture: .init(checks))
        glowing.emissiveIntensity = 3
        try put(glowing)
        var cut = surface(color(1, 1, 1), roughness: 0.6)
        cut.baseColor.texture = .init(holed)
        cut.faceCulling = .none
        // It lets the background through, and no more, until it is cut.
        try put(cut)
        cut.opacityThreshold = 0.5
        try put(cut)
        cut.opacityThreshold = nil
        cut.blending = .transparent(opacity: 0.8)
        try put(cut)
        try put(SimpleMaterial(color: color(0.9, 0.4, 0.2), roughness: 0.3, isMetallic: true))
        try put(SimpleMaterial(color: color(0.9, 0.4, 0.2, 0.5), roughness: 0.3, isMetallic: false))
        var unlit = UnlitMaterial(color: .white)
        unlit.color.texture = .init(checks)
        try put(unlit)
        unlit.color.texture = .init(holed)
        unlit.blending = .transparent(opacity: 0.7)
        try put(unlit)
        try put(try ShaderPairs.material("reading", SIMD4(), lit: false)) { $0.custom.value.x = 4 }
        // Given another surface it stays as its mesh has it.
        let still = try CustomMaterial(from: try CustomMaterial(from: clay, geometryModifier: modifier), surfaceShader: .init(named: "passed", in: ShaderPairs.library))
        renderer.add(square, [still], at: V3(2.8, 0.8, 1.2))
    }

    /// In a shadow map the light is who looks: a shader that goes by the view
    /// moves the shadow by the light's, and leaves its holes there by it.
    static let movedBySun = ParityScene(name: "moved-by-sun", width: 256, height: 224) { renderer in
        stage(renderer, height: 6)
        try putByEye(renderer)
    }

    static let movedBySpot = ParityScene(name: "moved-by-spot", width: 256, height: 224) { renderer in
        renderer.cameraSettings.isToneMappingEnabled = false
        renderer.cameraSettings.colorBackground = .color(gray(0.1))
        renderer.orthographic(from: V3(2, 8, 9), to: V3(0, 0.4, 0), height: 6)
        renderer.add(.generatePlane(width: 11, depth: 8), [surface(color(0.8, 0.8, 0.75), roughness: 0.9)])
        let spot = SpotLight()
        spot.light = SpotLightComponent(color: .white, intensity: 300000, innerAngleInDegrees: 60, outerAngleInDegrees: 80, attenuationRadius: 30)
        var shadow = SpotLightComponent.Shadow()
        shadow.zNear = .fixed(0.5)
        shadow.zFar = .fixed(20)
        spot.shadow = shadow
        spot.look(at: V3(0, 0, 0), from: V3(-1.5, 6, 2), relativeTo: nil)
        renderer.entities.append(spot)
        try putByEye(renderer)
    }

    @MainActor private static func putByEye(_ renderer: RealityRenderer) throws {
        let square = MeshResource.generatePlane(width: 0.6, depth: 0.6)
        for index in 0..<4 { renderer.add(square, [try ShaderPairs.material("passed", modifier: "byEye", SIMD4(Float(index), 0, 0, 0))], at: V3(-2.4 + Float(index) * 1.1, 1, -1)) }
        for index in 0..<4 { renderer.add(square, [try ShaderPairs.material("cutsByEye", SIMD4(Float(index), 0, 0, 0))], at: V3(-2.4 + Float(index) * 1.1, 1, 0.6)) }
    }

    /// Out of view until it is moved, which only the margin tells of, for its
    /// shadow too.
    static let movedOut = ParityScene(name: "moved-out") { renderer in
        stage(renderer, height: 5)
        let square = MeshResource.generatePlane(width: 0.8, depth: 0.8)
        for (index, margin) in [Float(0), 12].enumerated() {
            let model = renderer.add(square, [try ShaderPairs.material("passed", modifier: "moves", SIMD4(12, 0, 0, 0))], at: V3(-12.6 + Float(index) * 1.2, 0.8, 0))
            model.model?.boundsMargin = margin
        }
        renderer.add(square, [try ShaderPairs.material("passed", modifier: "moves", SIMD4(12, 0, 0, 0))], at: V3(0, 0.8, 1.2))
    }
}
