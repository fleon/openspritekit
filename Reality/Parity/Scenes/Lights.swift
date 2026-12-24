#if SPRITEKIT_SHIM
import RealityKitShim
#else
import AppKit
import RealityKit
import simd
#endif

private typealias Shadow = DirectionalLightComponent.Shadow

extension RealityRenderer {
    @discardableResult
    @MainActor fileprivate func point(
        at position: V3, _ intensity: Float, _ color: SKColor = .white, radius: Float = 10, exponent: Float = 2
    ) -> Entity {
        let light = PointLight()
        light.light = PointLightComponent(color: color, intensity: intensity, attenuationRadius: radius, attenuationFalloffExponent: exponent)
        light.position = position
        entities.append(light)
        return light
    }

    @discardableResult
    @MainActor fileprivate func spot(
        from position: V3, to target: V3, _ intensity: Float, _ color: SKColor = .white, inner: Float = 45, outer: Float = 60, radius: Float = 10, exponent: Float = 2,
        shadow: SpotLightComponent.Shadow? = nil
    ) -> Entity {
        let light = SpotLight()
        light.light = SpotLightComponent(
            color: color, intensity: intensity, innerAngleInDegrees: inner, outerAngleInDegrees: outer, attenuationRadius: radius, attenuationFalloffExponent: exponent)
        light.look(at: target, from: position, relativeTo: nil)
        light.shadow = shadow
        entities.append(light)
        return light
    }
}

private func shadow(bias: Float = 1, near: Float? = nil, far: Float? = nil, _ change: (inout SpotLightComponent.Shadow) -> Void = { _ in }) -> SpotLightComponent.Shadow {
    var shadow = SpotLightComponent.Shadow()
    shadow.depthBias = bias
    if let near { shadow.zNear = .fixed(near) }
    if let far { shadow.zFar = .fixed(far) }
    change(&shadow)
    return shadow
}

extension ParityScene {
    static let lights = [points, spots, spotShadows, spotRims, manyLights, eightMaps, litLooks, lateLights]

    /// Lights near and far, dim and bright, that end soon or never and fall in
    /// other ways, on smooth and rough, metal and clay, with a weak sun.
    static let points = ParityScene(name: "points", width: 288, height: 224) { renderer in
        renderer.cameraSettings.isToneMappingEnabled = false
        renderer.cameraSettings.colorBackground = .color(gray(0.1))
        renderer.perspective(from: V3(1, 7, 8), to: V3(0, 0.3, 0), degrees: 45)
        renderer.sun(from: V3(-4, 7, 3), lux: 150)
        renderer.add(.generatePlane(width: 12, depth: 10), [surface(color(0.8, 0.8, 0.75), roughness: 0.7)])
        let ball = MeshResource.generateSphere(radius: 0.4), box = MeshResource.generateBox(size: 0.6)
        for index in 0..<15 {
            let metal = index % 3 == 0 ? Float(1) : 0, roughness = 0.15 + Float(index % 5) * 0.2
            let at = V3(Float(index % 5) * 2 - 4, 0.4, Float(index / 5) * 2.4 - 2.6)
            renderer.add(index % 2 == 0 ? ball : box, [surface(color(0.85, 0.5, 0.3), roughness: roughness, metallic: metal)], at: at).orientation = Transform(yaw: Float(index)).rotation
        }
        renderer.point(at: V3(-3, 1.2, -1.4), 9000)
        renderer.point(at: V3(0.9, 0.9, -1.2), 9000, color(1, 0.4, 0.2), radius: 1.6)
        renderer.point(at: V3(3, 1, -0.3), 6000, color(0.3, 0.6, 1), radius: .infinity, exponent: 1)
        renderer.point(at: V3(-1.2, 0.8, 1), 4000, color(0.5, 1, 0.4), radius: 3, exponent: 0)
        renderer.point(at: V3(3.2, 0.7, 2.6), 5000, color(1, 0.8, 1), radius: 6, exponent: 4)
        // In what it lights, in the floor, and three that give nothing.
        renderer.point(at: V3(-4, 0.4, 2.2), 2000)
        renderer.point(at: V3(-2.8, 0, 3), 300)
        renderer.point(at: V3(0, 1, 3), 9000, radius: 0)
        renderer.point(at: V3(1, 1, 3), -9000)
        renderer.point(at: V3(1, 1, 3), 9000).isEnabled = false
        // Held by something stretched and turned.
        let holder = Entity(), held = PointLight()
        held.light = PointLightComponent(color: color(1, 1, 0.5), intensity: 4000)
        held.position = V3(0.4, 0.3, 0.2)
        holder.transform = Transform(scale: V3(2, 3, 0.5), rotation: Transform(yaw: 1).rotation, translation: V3(0.6, 0, 3))
        holder.addChild(held)
        renderer.entities.append(holder)
    }

    /// Cones from straight above and aslant: soft, hard, wide, with nothing
    /// between their angles, or the wrong way round.
    static let spots = ParityScene(name: "spots", width: 320, height: 224) { renderer in
        renderer.cameraSettings.colorBackground = .color(gray(0.1))
        renderer.cameraSettings.isToneMappingEnabled = false
        renderer.orthographic(from: V3(1, 9, 5), height: 8)
        renderer.add(.generatePlane(width: 12, depth: 10), [surface(color(0.8, 0.8, 0.75), roughness: 0.6)])
        for index in 0..<8 {
            renderer.add(.generateSphere(radius: 0.4), [surface(color(0.85, 0.5, 0.3), roughness: 0.2 + Float(index) * 0.1)], at: V3(Float(index % 4) * 2.6 - 3.6, 0.4, Float(index / 4) * 3.4 - 1.4))
        }
        let cones: [(inner: Float, outer: Float)] = [(45, 60), (0, 60), (59, 60), (60, 60), (70, 50), (20, 170), (90, 200), (10, 25)]
        for (index, cone) in cones.enumerated() {
            let at = V3(Float(index % 4) * 2.6 - 4, 1.8, Float(index / 4) * 3.4 - 2)
            renderer.spot(
                from: at, to: at + V3(Float(index % 3) * 0.6 - 0.2, -1.8, 0.5), 4500, index % 2 == 0 ? .white : color(0.4, 0.7, 1), inner: cone.inner, outer: cone.outer,
                radius: index % 3 == 2 ? 2.4 : 10, exponent: index == 5 ? 1 : 2)
        }
    }

    /// Shapes under a sun and four spots, each with a map of its own but one:
    /// a wide one, one that ends early, one whose near end is past a caster,
    /// one with a large bias from the other sides.
    static let spotShadows = ParityScene(name: "spot-shadows", width: 288, height: 224) { renderer in
        renderer.cameraSettings.isToneMappingEnabled = false
        renderer.cameraSettings.colorBackground = .color(gray(0.1))
        renderer.orthographic(from: V3(1, 9, 6), height: 7.5)
        renderer.sun(from: V3(-4, 7, 3), lux: 500, shadow: Shadow(shadowProjection: .fixed(zNear: 0.1, zFar: 30, orthographicScale: 14), depthBias: 1))
        renderer.add(.generatePlane(width: 11, depth: 9), [surface(color(0.8, 0.8, 0.75), roughness: 0.9)])
        let clay = surface(color(0.85, 0.5, 0.3), roughness: 0.6)
        for index in 0..<10 {
            let at = V3(Float(index % 5) * 1.8 - 3.6, 0.5 + Float(index % 3) * 0.3, Float(index / 5) * 3 - 1.8)
            renderer.add(index % 2 == 0 ? .generateBox(size: 0.6) : .generateCone(height: 0.9, radius: 0.35), [clay], at: at).orientation = Transform(yaw: Float(index)).rotation
        }
        renderer.add(.generateBox(width: 0.5, height: 0.1, depth: 0.5), [clay], at: V3(2.6, 2.6, 0.9))
        renderer.spot(from: V3(-3, 4, 0), to: V3(-2.4, 0, -0.6), 5000, color(1, 0.8, 0.6), inner: 40, outer: 75, shadow: shadow())
        renderer.spot(from: V3(0, 1.8, 3.4), to: V3(0.4, 0, -1), 2500, color(0.5, 0.7, 1), inner: 50, outer: 120, shadow: shadow())
        renderer.spot(from: V3(2.6, 3.4, 1), to: V3(2.6, 0, 0.8), 4000, color(0.6, 1, 0.6), inner: 40, outer: 70, shadow: shadow(near: 1.4, far: 3))
        renderer.spot(from: V3(4, 3, -3), to: V3(1.6, 0, -1.6), 4000, color(1, 0.5, 0.8), inner: 30, outer: 60, radius: 6, shadow: shadow(bias: 5) { $0.cullModeOverride = .front })
        renderer.spot(from: V3(-4, 2, 3.6), to: V3(-2, 0, 1), 1500)
    }

    /// Slopes and a floor at the hard edges of cones, with a small bias and a large
    /// one, and nothing that casts on them: what is looked up beyond a map's
    /// edge, beside which another light's may be, isn't dark.
    static let spotRims = ParityScene(name: "spot-rims", width: 320, height: 224) { renderer in
        renderer.cameraSettings.isToneMappingEnabled = false
        renderer.cameraSettings.colorBackground = .color(gray(0.1))
        renderer.orthographic(from: V3(0, 10, 4), height: 8)
        let stone = surface(color(0.8, 0.8, 0.75), roughness: 0.9)
        for (index, (bias, inner, outer)) in [(Float(1), Float(55), Float(60)), (5, 55, 60), (3, 45, 60), (1, 159, 160)].enumerated() {
            let middle = V3(Float(index % 2) * 5 - 2.5, 0, Float(index / 2) * 4 - 2), height: Float = index == 3 ? 0.4 : 2.4
            renderer.spot(from: middle + V3(0, height, 0), to: middle, index == 3 ? 400 : 6000, inner: inner, outer: outer, shadow: shadow(bias: bias))
            guard index < 3 else { renderer.add(.generatePlane(width: 4.4, depth: 3.6), [stone], at: middle); continue }
            for side in 0..<4 {
                let turn = simd_quatf(angle: Float(side) * .pi / 2, axis: V3(0, 1, 0)), slope = renderer.add(.generatePlane(width: 1, depth: 1), [stone], at: middle + turn.act(V3(1.2, 0.2, 0)))
                slope.orientation = turn * simd_quatf(angle: side % 2 == 0 ? 0.8 : -0.8, axis: V3(0, 0, 1))
            }
        }
    }

    /// A field of small lights over a floor in many parts.
    static let manyLights = ParityScene(name: "many-lights", width: 288, height: 224) { renderer in
        renderer.cameraSettings.isToneMappingEnabled = false
        renderer.cameraSettings.colorBackground = .color(gray(0.05))
        renderer.perspective(from: V3(0, 8, 10), to: V3(0, 0, 0.6), degrees: 45)
        let tile = MeshResource.generateBox(width: 0.96, height: 0.2, depth: 0.96), stone = surface(color(0.7, 0.7, 0.75), roughness: 0.6)
        for index in 0..<120 {
            renderer.add(tile, [stone], at: V3(Float(index % 12) - 5.5, Float(index * 7 % 5) * 0.06, Float(index / 12) - 4.5))
        }
        for index in 0..<96 {
            let hue = Double(index % 6) / 6
            let at = V3(Float(index % 12) - 5.4, 0.5 + Float(index % 5) * 0.08, Float(index / 12) * 1.2 - 4.2)
            if index % 4 == 3 {
                renderer.spot(from: at + V3(0, 0.6, 0), to: at - V3(0.2, 1, 0.1), 900, color(1, hue, 1 - hue), inner: 20, outer: 70, radius: 2.5)
            } else {
                renderer.point(at: at, 1300, color(1 - hue, 0.5 + hue / 2, hue), radius: 1.6)
            }
        }
    }

    /// Two suns and ten spots with a shadow each, of which eight have one, two
    /// of them where nobody looks.
    static let eightMaps = ParityScene(name: "eight-maps", width: 288, height: 160) { renderer in
        renderer.cameraSettings.isToneMappingEnabled = false
        renderer.cameraSettings.colorBackground = .color(gray(0.1))
        renderer.orthographic(from: V3(0, 10, 4), height: 6)
        renderer.add(.generatePlane(width: 12, depth: 7), [surface(color(0.8, 0.8, 0.8), roughness: 1)])
        for index in 0..<12 {
            let at = V3(Float(index % 5) * 2 - 4, 0, Float(index / 5) * 2.4 - 1.2) + (index == 1 || index == 4 ? V3(40, 0, 0) : V3())
            if index < 10 { renderer.spot(from: at + V3(0.3, 2.4, 0.4), to: at, 2500, inner: 30, outer: 44, shadow: shadow()) }
            renderer.add(.generateCylinder(height: 0.7, radius: 0.15), [surface(color(0.9, 0.4, 0.3), roughness: 0.7)], at: at + V3(0, 0.35, 0))
        }
        for side in [Float(-1), 1] { renderer.sun(from: V3(side * 4, 5, 2), lux: 200, shadow: Shadow(shadowProjection: .fixed(zNear: 0.1, zFar: 30, orthographicScale: 16), depthBias: 1)) }
    }

    /// Everything else a light may fall on: copies, reeds, a game's own
    /// shaders, holes, glass, and what fades.
    static let litLooks = ParityScene(name: "lit-looks", width: 320, height: 256) { renderer in
        renderer.cameraSettings.isToneMappingEnabled = false
        renderer.cameraSettings.colorBackground = .color(gray(0.1))
        renderer.orthographic(from: V3(1, 8, 9), to: V3(0, 0.4, 0), height: 7)
        renderer.sun(from: V3(-4, 7, 3), lux: 300)
        renderer.add(.generatePlane(width: 11, depth: 8), [surface(color(0.8, 0.8, 0.75), roughness: 0.9)])
        let clay = surface(color(0.85, 0.5, 0.3), roughness: 0.4), own = try ShaderPairs.material("passed") { $0.baseColor.tint = color(0.4, 0.8, 0.9); $0.roughness = 0.5 }
        let holes = try ShaderPairs.material("holes", SIMD4(4, 0, 0, 0)) { $0.faceCulling = .none }
        let reed = Reed(), mesh = try reed.mesh(), ball = MeshResource.generateSphere(radius: 0.35)
        for (row, material) in ([clay, own, holes] as [any Material]).enumerated() {
            let z = Float(row) * 2 - 2.4
            let places = (0..<4).map { Transform(scale: V3(1, 1 + Float($0) * 0.2, 1), translation: V3(Float($0) * 0.9 - 4, 0.6, z)) }
            renderer.add(ball, [material]).components.set(try MeshInstancesComponent(mesh: ball, instances: try placed(places)))
            renderer.add(mesh, [material], at: V3(0.2, 0, z)).jointTransforms = reed.bend(0.1, 0.3)
            renderer.add(mesh, [material], at: V3(1.4, 0, z)).jointTransforms = reed.bend(-0.2, -0.1)
            renderer.add(ball, [material], at: V3(2.6, 0.5, z))
            renderer.add(ball, [material], at: V3(3.6, 0.5, z)).components.set(OpacityComponent(opacity: 0.5))
        }
        renderer.add(ball, [SimpleMaterial(color: color(0.3, 0.6, 1, 0.5), roughness: 0.3, isMetallic: false)], at: V3(4.4, 0.5, 0.6))
        renderer.add(ball, [UnlitMaterial(color: color(0.6, 0.8, 0.2))], at: V3(4.4, 0.5, -1.4))
        renderer.point(at: V3(-3, 1.8, 0.6), 7000, color(1, 0.7, 0.5))
        renderer.point(at: V3(2.4, 1.2, -1.2), 3000, color(0.5, 0.7, 1), radius: 3)
        renderer.spot(from: V3(1, 5, 4), to: V3(1, 0, -0.4), 9000, inner: 40, outer: 80, shadow: shadow())
    }

    /// Nothing but a sun; then a point and a spot come, and one of them moves.
    static let lateLights: ParityScene = {
        var scene = ParityScene(name: "late-lights", width: 192, height: 160) { renderer in
            renderer.cameraSettings.isToneMappingEnabled = false
            renderer.cameraSettings.colorBackground = .color(gray(0.1))
            renderer.orthographic(from: V3(1, 8, 6), height: 6)
            renderer.sun(from: V3(-4, 7, 3), lux: 300)
            renderer.add(.generatePlane(width: 9, depth: 8), [surface(color(0.8, 0.8, 0.75), roughness: 0.9)])
            for index in 0..<4 { renderer.add(.generateBox(size: 0.7), [surface(color(0.85, 0.5, 0.3), roughness: 0.5)], at: V3(Float(index) * 1.6 - 2.4, 0.4, Float(index % 2) - 0.5)) }
        }
        scene.change = { renderer in
            renderer.point(at: V3(-9, 1, 0), 5000).position = V3(-1.6, 1.4, 0.4)
            renderer.spot(from: V3(3, 4, 3), to: V3(1, 0, 0), 7000, color(0.5, 0.7, 1), shadow: shadow())
        }
        return scene
    }()
}
