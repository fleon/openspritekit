#if SPRITEKIT_SHIM
import RealityKitShim
#else
import AppKit
import RealityKit
import simd
#endif

private typealias Shadow = DirectionalLightComponent.Shadow

extension ParityScene {
    /// Shapes on a floor and on one another under two suns, each with a map of
    /// its own, whose texels are large enough to see; and what casts nothing.
    static let shadows = ParityScene(name: "shadows", width: 256, height: 192) { renderer in
        renderer.cameraSettings.isToneMappingEnabled = false
        renderer.cameraSettings.colorBackground = .color(gray(0.1))
        renderer.orthographic(from: V3(2, 7, 6), height: 6)
        renderer.sun(from: V3(-4, 7, 3), lux: 1400, shadow: Shadow(shadowProjection: .fixed(zNear: 0.1, zFar: 30, orthographicScale: 40), depthBias: 1))
        renderer.sun(from: V3(6, 5, 1), lux: 500, color: color(0.5, 0.7, 1), shadow: Shadow(shadowProjection: .fixed(zNear: 0.1, zFar: 20, orthographicScale: 12), depthBias: 1))
        renderer.add(.generatePlane(width: 9, depth: 8), [surface(color(0.8, 0.8, 0.75), roughness: 0.9)])
        let clay = surface(color(0.85, 0.5, 0.3), roughness: 0.6)
        renderer.add(.generateBox(size: 1), [clay], at: V3(-2.2, 0.5, -1)).orientation = Transform(yaw: 0.4).rotation
        renderer.add(.generateSphere(radius: 0.5), [clay], at: V3(0, 0.8, -1.2))
        renderer.add(.generateCone(height: 1.6, radius: 0.5), [clay], at: V3(2, 0.8, -1))
        renderer.add(.generateCylinder(height: 0.15, radius: 0.7), [clay], at: V3(0.2, 1.8, 0.4)).orientation = Transform(pitch: 0.3).rotation
        // In the air: one seen through, one unlit, one that says it casts none
        // and one that ignores depth, which does cast.
        let tile = MeshResource.generateBox(width: 0.7, height: 0.1, depth: 0.7)
        renderer.add(tile, [SimpleMaterial(color: color(0.3, 0.6, 1, 0.6), roughness: 0.8, isMetallic: false)], at: V3(-2.4, 0.8, 1.6))
        renderer.add(tile, [UnlitMaterial(color: color(0.6, 0.8, 0.2))], at: V3(-1.2, 0.8, 1.6))
        renderer.add(tile, [clay], at: V3(0.6, 0.8, 2)).components.set(DynamicLightShadowComponent(castsShadow: false))
        var ghost = clay
        ghost.readsDepth = false
        renderer.add(tile, [ghost], at: V3(2, 0.8, 1.6))
        // Out of view, and its shadow in it.
        renderer.add(.generateBox(size: 0.8), [clay], at: V3(-3, 5, 2.5))
    }

    /// The map's edge, its near and far ends, a caster behind the light, a
    /// large bias, and sides that cast by the light's word or the material's.
    static let shadowLimits = ParityScene(name: "shadow-limits", width: 256, height: 192) { renderer in
        renderer.cameraSettings.isToneMappingEnabled = false
        renderer.cameraSettings.colorBackground = .color(gray(0.1))
        renderer.orthographic(from: V3(0, 10, 3), height: 6)
        renderer.sun(from: V3(-1, 4, 0.5), lux: 800, shadow: Shadow(shadowProjection: .fixed(zNear: 2, zFar: 4, orthographicScale: 5), depthBias: 1))
        renderer.sun(from: V3(1, 6, 2), lux: 800, color: color(1, 0.6, 0.4), shadow: Shadow(shadowProjection: .fixed(zNear: 0.1, zFar: 20, orthographicScale: 30), depthBias: 6, cullMode: .front))
        let floor = surface(color(0.8, 0.8, 0.75), roughness: 0.9)
        renderer.add(.generatePlane(width: 9, depth: 8), [floor])
        let slope = renderer.add(.generatePlane(width: 1.5, depth: 5), [floor], at: V3(-3, 0.6, 0))
        slope.orientation = Transform(roll: -0.9).rotation
        let clay = surface(color(0.85, 0.5, 0.3), roughness: 0.6), tile = MeshResource.generateBox(width: 0.8, height: 0.1, depth: 0.8)
        for (column, height) in [Float(0.1), 0.6, 1.4, 2.6, 5].enumerated() {
            renderer.add(tile, [clay], at: V3(Float(column) * 1.2 - 1.6, height, -1.5))
        }
        // One side only, up and then down, then both.
        for (column, culling) in [MaterialParameterTypes.FaceCulling.back, .back, .front, .none].enumerated() {
            var sheet = clay
            sheet.faceCulling = culling
            renderer.add(.generatePlane(width: 0.8, depth: 0.8), [sheet], at: V3(Float(column) * 1.2 - 1.6, 0.6, 1)).orientation = Transform(roll: column == 1 ? .pi : 0.2).rotation
        }
    }

    /// A map fitted to a perspective camera's view up to six metres, and
    /// casters above and beyond it.
    static let fittedShadows = ParityScene(name: "fitted-shadows", width: 256, height: 160) { renderer in
        renderer.cameraSettings.colorBackground = .color(gray(0.5))
        renderer.perspective(from: V3(1, 1.6, 6), to: V3(0, 0.6, 0), degrees: 45)
        renderer.sun(from: V3(-3, 5, 2), lux: 2500, shadow: Shadow(shadowProjection: .automatic(maximumDistance: 6), depthBias: 1))
        renderer.add(.generatePlane(width: 40, depth: 60), [surface(color(0.7, 0.75, 0.65), roughness: 0.9)])
        let clay = surface(color(0.85, 0.5, 0.3), roughness: 0.6)
        for row in 0..<9 {
            for column in 0..<3 {
                let box = renderer.add(.generateBox(size: 0.6), [clay], at: V3(Float(column) * 1.8 - 1.8, 0.4, 4 - Float(row) * 2.2))
                box.orientation = Transform(yaw: Float(row * 3 + column)).rotation
            }
        }
        renderer.add(.generateSphere(radius: 1.5), [clay], at: V3(-20, 32, 14))
    }

    /// The same under an orthographic camera, whose near plane sets how wide
    /// the map is; and the sun held by something stretched, which turns it.
    static let flatFittedShadows = ParityScene(name: "flat-fitted-shadows", width: 192, height: 160) { renderer in
        renderer.cameraSettings.colorBackground = .color(gray(0.1))
        renderer.orthographic(from: V3(2, 8, 6), height: 6, near: 4)
        let sun = Entity(), stretched = Entity()
        sun.components.set(DirectionalLightComponent(intensity: 2500))
        sun.components.set(Shadow(shadowProjection: .automatic(maximumDistance: 14), depthBias: 1))
        sun.look(at: V3(0, 0, 0), from: V3(-3, 5, 2), relativeTo: nil)
        stretched.scale = V3(1, 1.8, 1)
        stretched.addChild(sun)
        renderer.entities.append(stretched)
        renderer.add(.generatePlane(width: 9, depth: 9), [surface(color(0.7, 0.75, 0.65), roughness: 0.9)])
        for column in 0..<4 {
            renderer.add(.generateBox(size: 0.7), [surface(color(0.85, 0.5, 0.3), roughness: 0.6)], at: V3(Float(column) * 1.4 - 2, 0.4 + Float(column) * 0.4, 0)).orientation = Transform(yaw: Float(column)).rotation
        }
    }

    /// Ten suns with a shadow each, of which eight have one.
    static let manyShadows = ParityScene(name: "many-shadows", width: 192, height: 192) { renderer in
        renderer.cameraSettings.colorBackground = .color(gray(0.1))
        renderer.orthographic(from: V3(0, 10, 2), height: 8)
        for index in 0..<10 {
            let angle = Float(index) * .pi / 5
            renderer.sun(from: V3(cos(angle) * 6, 5, sin(angle) * 6), lux: 300, shadow: Shadow(shadowProjection: .fixed(zNear: 0.1, zFar: 30, orthographicScale: 16), depthBias: 1))
        }
        renderer.add(.generatePlane(width: 10, depth: 10), [surface(color(0.8, 0.8, 0.8), roughness: 1)])
        renderer.add(.generateCylinder(height: 2.4, radius: 0.25), [surface(color(0.9, 0.4, 0.3), roughness: 0.7)], at: V3(0, 1.2, 0))
    }
}
