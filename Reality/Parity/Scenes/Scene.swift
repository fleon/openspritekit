// Neutral scenes, built by one source for both sides: Apple's RealityKit
// (`Parity/Apple`) and the port (`Parity/Port`).
#if SPRITEKIT_SHIM
import RealityKitShim
#else
import AppKit
import RealityKit
import simd

typealias SKColor = NSColor
#endif

typealias V3 = SIMD3<Float>

/// One picture both sides draw.
@MainActor struct ParityScene {
    let name: String
    var width = 192
    var height = 192
    /// The part of the picture drawn in, as fractions of it.
    var viewport = RealityRenderer.CameraOutput.RelativeViewport(originX: 0, originY: 0, width: 1, height: 1)
    /// The most a pixel may be off, as a share of Apple's value.
    var tolerance: Float = 0.02
    /// How many pixels in a hundred may be off by more, away from edges.
    var outliers: Float = 0.1
    let build: (RealityRenderer) throws -> Void
    /// What happens once it has been drawn, before the picture that counts.
    var change: ((RealityRenderer) throws -> Void)?

    static let all = [spheres, shapes, sides, toned, lowLevel, glass, bent, window, plainWindow, shadows, shadowLimits, fittedShadows, flatFittedShadows, manyShadows] + materials + instancing + skeletons + lights + modifiers + environments
}

/// In sRGB, as every colour here is.
@MainActor func gray(_ value: Double) -> CGColor {
    #if canImport(Darwin)
    CGColor(srgbRed: value, green: value, blue: value, alpha: 1)
    #else
    color(value, value, value).cgColor
    #endif
}

@MainActor func color(_ red: Double, _ green: Double, _ blue: Double, _ alpha: Double = 1) -> SKColor { SKColor(red: red, green: green, blue: blue, alpha: alpha) }

extension RealityRenderer {
    /// Seen from `eye`, `height` metres of the middle.
    @MainActor func orthographic(from eye: V3, to target: V3 = V3(0, 0, 0), height: Float, near: Float = 0.1) {
        let camera = Entity()
        var lens = OrthographicCameraComponent()
        lens.near = near
        lens.far = 100
        lens.scale = height / 2
        camera.components.set(lens)
        camera.look(at: target, from: eye, relativeTo: nil)
        entities.append(camera)
        activeCamera = camera
    }

    @MainActor func perspective(from eye: V3, to target: V3 = V3(0, 0, 0), degrees: Float) {
        let camera = PerspectiveCamera()
        camera.camera = PerspectiveCameraComponent(near: 0.1, far: 200, fieldOfViewInDegrees: degrees)
        camera.look(at: target, from: eye, relativeTo: nil)
        entities.append(camera)
        activeCamera = camera
    }

    @MainActor func sun(from: V3, lux: Float, color: SKColor = .white, shadow: DirectionalLightComponent.Shadow? = nil) {
        let sun = DirectionalLight()
        sun.light = DirectionalLightComponent(color: color, intensity: lux)
        sun.look(at: V3(0, 0, 0), from: from, relativeTo: nil)
        sun.shadow = shadow
        entities.append(sun)
    }

    @discardableResult
    @MainActor func add(_ mesh: MeshResource, _ materials: [any Material], at position: V3 = V3(0, 0, 0)) -> ModelEntity {
        let model = ModelEntity(mesh: mesh, materials: materials)
        model.position = position
        entities.append(model)
        return model
    }
}

func surface(_ tint: SKColor, roughness: Float, metallic: Float = 0, specular: Float = 0.5) -> PhysicallyBasedMaterial {
    var material = PhysicallyBasedMaterial()
    material.baseColor = .init(tint: tint)
    material.roughness = .init(scale: roughness)
    material.metallic = .init(scale: metallic)
    material.specular = .init(scale: specular)
    return material
}
