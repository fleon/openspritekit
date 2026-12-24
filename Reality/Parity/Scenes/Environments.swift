import Foundation
#if SPRITEKIT_SHIM
import RealityKitShim
import SpriteKitShim
#else
import AppKit
import Metal
import RealityKit
import simd
#endif

/// A picture of all round, by the way each of its places looks: a sky that
/// is brightest low in one place, over darker ground.
@MainActor private func sheet(_ width: Int, warm: Bool = true) throws -> EnvironmentResource {
    let height = width / 2
    var pixels: [UInt8] = []
    for y in 0..<height {
        for x in 0..<width {
            let round = ((Float(x) + 0.5) / Float(width) - 0.5) * 2 * .pi, down = (Float(y) + 0.5) / Float(height) * .pi
            let way = V3(sin(down) * sin(round), cos(down), -sin(down) * cos(round))
            for value in look(way, warm: warm) { pixels.append(UInt8((min(max(value, 0), 1) * 255).rounded())) }
            pixels.append(255)
        }
    }
    #if SPRITEKIT_SHIM
    return try EnvironmentResource(equirectangular: RasterImage(width: width, height: height, pixels: pixels), options: .init(samplingQuality: .veryHigh))
    #else
    guard let space = CGColorSpace(name: CGColorSpace.sRGB), let data = CGDataProvider(data: Data(pixels) as CFData), let image = CGImage(
        width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4, space: space, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
        provider: data, decode: nil, shouldInterpolate: false, intent: .defaultIntent
    ) else { fatalError("no picture") }
    return try EnvironmentResource(equirectangular: image, options: .init(samplingQuality: .veryHigh))
    #endif
}

private func unit(_ way: V3) -> V3 { way / (way * way).sum().squareRoot() }

/// 1 towards `middle`, and ever less away from it.
private func near(_ way: V3, _ middle: V3, _ narrow: Float) -> Float { exp(-narrow * ((way - middle) * (way - middle)).sum()) }

private func look(_ way: V3, warm: Bool) -> [Float] {
    let up = way.y, glow = near(way, unit(V3(0.6, 0.35, 0.7)), 8), band = near(way, unit(V3(-0.8, 0.1, 0.2)), 40)
    let sky = 1 - 1 / (exp(up * 12) + 1), base = (1 - sky) * V3(0.3, 0.25, 0.2) + sky * V3(0.35, 0.5, 0.7) + band * V3(0.1, 0.5, 0.1)
    let all = base + glow * V3(0.6, 0.4, 0.2)
    return warm ? [all.x, all.y, all.z] : [all.z, all.x, all.y * 0.6]
}

/// Which way a texel of a cube's face looks.
private func way(_ face: Int, _ x: Int, _ y: Int, _ size: Int) -> V3 {
    let s = 2 * (Float(x) + 0.5) / Float(size) - 1, t = 2 * (Float(y) + 0.5) / Float(size) - 1
    let way = [V3(1, -t, -s), V3(-1, -t, s), V3(s, 1, t), V3(s, -1, -t), V3(s, -t, 1), V3(-s, -t, -1)][face]
    return unit(way)
}

/// A cube of light that may go past 1.
@MainActor private func cube(_ size: Int, levels: Int = 1, _ light: (_ way: V3, _ level: Int) -> V3) throws -> TextureResource {
    let texture = try LowLevelTexture(descriptor: .init(textureType: .typeCube, pixelFormat: .rgba16Float, width: size, height: size, mipmapLevelCount: levels, textureUsage: [.shaderRead]))
    guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue(), let commands = queue.makeCommandBuffer(), let encoder = commands.makeBlitCommandEncoder() else { fatalError("no device") }
    let target = texture.replace(using: commands)
    for face in 0..<6 {
        for level in 0..<levels {
            let across = max(1, size >> level)
            var values: [UInt16] = []
            for y in 0..<across { for x in 0..<across { let light = light(way(face, x, y, across), level); for value in [light.x, light.y, light.z, 1] { values.append(Float16(value).bitPattern) } } }
            guard let buffer = device.makeBuffer(bytes: values, length: values.count * 2, options: []) else { fatalError("no memory") }
            encoder.copy(
                from: buffer, sourceOffset: 0, sourceBytesPerRow: across * 8, sourceBytesPerImage: values.count * 2, sourceSize: MTLSize(width: across, height: across, depth: 1),
                to: target, destinationSlice: face, destinationLevel: level, destinationOrigin: MTLOrigin(x: 0, y: 0, z: 0)
            )
        }
    }
    encoder.endEncoding()
    commands.commit()
    return try TextureResource(from: texture)
}

extension ParityScene {
    static let environments = [environment, environmentsApart, brightCube, environmentLooks]

    /// From smooth to rough: white metal, copper, clay, something dark, and
    /// something between metal and not.
    static let environment = ParityScene(name: "environment", width: 320, height: 200) { renderer in
        renderer.cameraSettings.isToneMappingEnabled = false
        renderer.cameraSettings.colorBackground = .color(gray(0.1))
        renderer.perspective(from: V3(0, 1, 12), degrees: 28)
        renderer.lighting.resource = try sheet(256)
        let ball = MeshResource.generateSphere(radius: 0.45)
        for column in 0..<9 {
            let roughness = Float(column) / 8, x = Float(column) - 4
            for (row, look) in [
                surface(.white, roughness: roughness, metallic: 1), surface(color(0.9, 0.5, 0.3), roughness: roughness, metallic: 1), surface(color(0.8, 0.4, 0.3), roughness: roughness),
                surface(color(0.02, 0.02, 0.02), roughness: roughness, specular: 1), surface(color(0.4, 0.7, 0.8), roughness: roughness, metallic: 0.5, specular: 0),
            ].enumerated() { renderer.add(ball, [look], at: V3(x, 2 - Float(row), 0)) }
        }
    }

    /// Who is lit by what: the renderer's, a component's, one's own, one that
    /// turns, two at once, none, and those whose light isn't there.
    static let environmentsApart = ParityScene(name: "environments-apart", width: 320, height: 160) { renderer in
        renderer.cameraSettings.isToneMappingEnabled = false
        renderer.cameraSettings.colorBackground = .color(gray(0.1))
        renderer.orthographic(from: V3(0, 1, 10), height: 4)
        let day = try sheet(128), night = try sheet(128, warm: false)
        renderer.lighting.resource = night
        renderer.lighting.intensityExponent = -1
        @MainActor func light(_ source: ImageBasedLightComponent.Source, _ exponent: Float = 0, turn: Float? = nil, isThere: Bool = true) -> Entity {
            let light = Entity()
            var component = ImageBasedLightComponent(source: source, intensityExponent: exponent)
            component.inheritsRotation = turn != nil
            light.components.set(component)
            // It turns nothing unless it says so.
            light.orientation = Transform(pitch: 0.4, yaw: turn ?? 2).rotation
            light.scale = V3(2, 1, 0.5)
            if isThere { renderer.entities.append(light) }
            return light
        }
        let off = light(.single(day)), bare = Entity()
        off.isEnabled = false
        renderer.entities.append(bare)
        let lights: [Entity?] = [
            nil, light(.single(day)), light(.single(day), 1), light(.single(day), turn: 1.5), light(.blend(day, night, 0.3)), light(.blend(day, night, 1.6), -0.5, turn: 3),
            light(.none), off, bare, light(.single(day), isThere: false),
        ]
        let ball = MeshResource.generateSphere(radius: 0.4)
        for (index, light) in lights.enumerated() {
            let holder = Entity()
            holder.position = V3(Float(index % 5) * 1.5 - 3, 0.95 - Float(index / 5) * 1.9, 0)
            if let light { holder.components.set(ImageBasedLightReceiverComponent(imageBasedLight: light)) }
            // All under it too, but for one with another of its own.
            for (place, metallic) in [(V3(-0.35, 0.4, 0), Float(1)), (V3(0.35, 0.4, 0), 0), (V3(0, -0.4, 0), 1)] {
                let model = ModelEntity(mesh: ball, materials: [surface(color(0.9, 0.8, 0.7), roughness: 0.35, metallic: metallic)])
                model.position = place
                if place.y < 0, let own = lights[1], index % 2 == 0 { model.components.set(ImageBasedLightReceiverComponent(imageBasedLight: own)) }
                holder.addChild(model)
            }
            renderer.entities.append(holder)
        }
    }

    /// Light past 1 from a cube, one whose mirror's picture is made small, and
    /// one the scene has filtered itself.
    ///
    /// Apple's blurs a small sun a little otherwise: rough metal that faces it at
    /// a grazing angle is up to 5% darker there.
    static let brightCube = ParityScene(name: "bright-cube", width: 288, height: 192, outliers: 0.2) { renderer in
        renderer.cameraSettings.isToneMappingEnabled = false
        renderer.cameraSettings.colorBackground = .color(gray(0.1))
        renderer.orthographic(from: V3(0, 2, 10), height: 6)
        let sun = unit(V3(0.5, 0.6, 0.7))
        let bright = try cube(64) { way, _ in V3(0.2, 0.3, 0.5) * (1 + way.y) + V3(30, 26, 20) * near(way, sun, 60) }
        let steps = try cube(32, levels: 6) { way, level in V3(Float(level) / 5, 0.5 + 0.5 * way.x, 0.5 + 0.5 * way.y) }, falling = try cube(8) { way, _ in V3(0.5 + 0.5 * way.z, 0.2, 0.5 - 0.5 * way.x) }
        let skies = [
            try EnvironmentResource(cube: bright, options: .init(samplingQuality: .veryHigh)),
            try EnvironmentResource(cube: bright, options: .init(samplingQuality: .veryHigh, specularCubeDimension: 16)),
            try EnvironmentResource(skybox: nil, specular: steps, diffuse: falling),
        ]
        let ball = MeshResource.generateSphere(radius: 0.45)
        for (row, sky) in skies.enumerated() {
            let light = Entity()
            light.components.set(ImageBasedLightComponent(source: .single(sky)))
            light.components.set(ImageBasedLightReceiverComponent(imageBasedLight: light))
            for column in 0..<8 {
                let model = ModelEntity(mesh: ball, materials: [surface(color(0.9, 0.85, 0.8), roughness: Float(column / 2) / 3 * 0.9 + 0.1, metallic: Float(column % 2))])
                model.position = V3(Float(column) * 1.05 - 3.7, 1.8 - Float(row) * 1.8, 0)
                light.addChild(model)
            }
            renderer.entities.append(light)
        }
    }

    /// Everything that may be lit so, with a sun, its shadow and a lamp besides.
    static let environmentLooks = ParityScene(name: "environment-looks", width: 320, height: 224) { renderer in
        renderer.cameraSettings.colorBackground = .color(gray(0.1))
        renderer.orthographic(from: V3(1, 6, 9), to: V3(0, 0.5, 0), height: 6.4)
        renderer.lighting.resource = try sheet(256)
        renderer.sun(from: V3(-4, 7, 3), lux: 700, shadow: .init(shadowProjection: .fixed(zNear: 0.1, zFar: 30, orthographicScale: 14), depthBias: 1))
        let lamp = PointLight()
        lamp.light = PointLightComponent(color: color(1, 0.6, 0.4), intensity: 9000, attenuationRadius: 4)
        lamp.position = V3(3, 1.6, 1.5)
        renderer.entities.append(lamp)
        renderer.add(.generatePlane(width: 11, depth: 8), [surface(color(0.8, 0.8, 0.75), roughness: 0.7)])
        let ball = MeshResource.generateSphere(radius: 0.45), box = MeshResource.generateBox(size: 0.75), clay = surface(color(0.85, 0.5, 0.3), roughness: 0.4)
        let steps = try texture(8, 4) { x, y in SIMD4(Float(x) / 7, 1 - Float(x) / 7, Float(y) / 3, 1) }
        let bumps = try texture(32, 32, levels: 6) { x, y in SIMD4(0.5 + 0.2 * sin(Float(x) * .pi / 8), 0.5 + 0.2 * cos(Float(y) * .pi / 8), 1, 1) }
        var hidden = clay, bumpy = surface(color(0.9, 0.9, 0.9), roughness: 0.3, metallic: 1), glass = SimpleMaterial(color: color(0.3, 0.6, 1, 0.4), roughness: 0.2, isMetallic: false)
        hidden.ambientOcclusion = .init(texture: .init(steps))
        bumpy.normal = .init(texture: .init(bumps))
        glass.faceCulling = .none
        let own = try ShaderPairs.material("occluded", SIMD4(0.35, 0.5, 0, 0)) { $0.baseColor.tint = color(0.5, 0.8, 0.4) }
        for (index, material) in ([clay, hidden, bumpy, glass, own, UnlitMaterial(color: color(0.6, 0.8, 0.2))] as [any Material]).enumerated() {
            let x = Float(index) * 1.5 - 3.8
            renderer.add(ball, [material], at: V3(x, 0.5, -1.6))
            renderer.add(box, [material], at: V3(x, 0.5, 0.2)).orientation = Transform(yaw: 0.6).rotation
            renderer.add(ball, [material], at: V3(x, 0.5, 2)).components.set(OpacityComponent(opacity: 0.6))
        }
        let reed = Reed(), copies = try placed((0..<3).map { Transform(scale: V3(repeating: 0.6), translation: V3(0, Float($0) * 0.7, 0)) })
        renderer.add(try reed.mesh(), [clay], at: V3(-4.7, 0, 1)).jointTransforms = reed.bend(0.2, 0.3)
        renderer.add(ball, [clay], at: V3(5, 0.4, -0.6)).components.set(try MeshInstancesComponent(mesh: ball, instances: copies))
    }
}
