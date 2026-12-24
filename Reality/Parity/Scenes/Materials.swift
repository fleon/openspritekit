import Foundation
#if SPRITEKIT_SHIM
import RealityKitShim
#else
import AppKit
import Metal
import RealityKit
import simd
#endif

private typealias PBR = PhysicallyBasedMaterial
private typealias Shadow = DirectionalLightComponent.Shadow

/// Fills a texture as a game does: bytes into a buffer, a copy, and the
/// smaller levels made of the first.
@MainActor private func fill(_ texture: LowLevelTexture, _ texel: (_ x: Int, _ y: Int) -> SIMD4<Float>) throws {
    let format = texture.descriptor.pixelFormat, width = texture.descriptor.width, height = texture.descriptor.height
    var bytes: [UInt8] = []
    for y in 0..<height {
        for x in 0..<width {
            let t = texel(x, y)
            let channels: [Float] = switch format {
            case .r8Unorm, .r16Float: [t.x]
            case .rg8Unorm, .rg16Float: [t.x, t.y]
            case .bgra8Unorm, .bgra8Unorm_srgb: [t.z, t.y, t.x, t.w]
            default: [t.x, t.y, t.z, t.w]
            }
            for value in channels {
                switch format {
                case .r16Float, .rg16Float, .rgba16Float: withUnsafeBytes(of: Float16(value).bitPattern.littleEndian) { bytes += $0 }
                default: bytes.append(UInt8((min(max(value, 0), 1) * 255).rounded()))
                }
            }
        }
    }
    guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue(), let commands = queue.makeCommandBuffer(),
          let buffer = device.makeBuffer(bytes: bytes, length: bytes.count, options: []), let encoder = commands.makeBlitCommandEncoder() else { fatalError("no device") }
    let target = texture.replace(using: commands)
    encoder.copy(
        from: buffer, sourceOffset: 0, sourceBytesPerRow: bytes.count / height, sourceBytesPerImage: bytes.count, sourceSize: MTLSize(width: width, height: height, depth: 1),
        to: target, destinationSlice: 0, destinationLevel: 0, destinationOrigin: MTLOrigin(x: 0, y: 0, z: 0)
    )
    if texture.descriptor.mipmapLevelCount > 1 { encoder.generateMipmaps(for: target) }
    encoder.endEncoding()
    commands.commit()
}

@MainActor private func texture(_ width: Int, _ height: Int, _ format: MTLPixelFormat = .rgba8Unorm, levels: Int = 1, _ texel: (_ x: Int, _ y: Int) -> SIMD4<Float>) throws -> TextureResource {
    let texture = try LowLevelTexture(descriptor: .init(pixelFormat: format, width: width, height: height, mipmapLevelCount: levels, textureUsage: [.shaderRead]))
    try fill(texture, texel)
    return try TextureResource(from: texture)
}

/// Different in every corner, so that none can be taken for another.
private func corners(_ x: Int, _ y: Int, _ width: Int, _ height: Int) -> SIMD4<Float> {
    let u = Float(x) / Float(width - 1), v = Float(y) / Float(height - 1)
    return SIMD4((x + y) % 2 == 0 ? 0.9 : 0.35, 0.15 + 0.8 * u, 0.15 + 0.8 * v, 1)
}

extension ParityScene {
    static let materials = [textures, slots, formats, samplers, smallerLevels, cutOuts, seenThrough, ownShaders, readings, frames, tonedShaders, refilled, opacities, swizzles, partReadings, frameOfBumps, kindsInOrder, sheetsInOrder, faded, fadedHoles, fadedShadows]

    /// Each of a plain material's textures, on a ball and a square.
    static let textures = ParityScene(name: "textures", width: 320, height: 160) { renderer in
        renderer.cameraSettings.isToneMappingEnabled = false
        renderer.cameraSettings.colorBackground = .color(gray(0.1))
        renderer.orthographic(from: V3(0, 0, 10), height: 4)
        renderer.sun(from: V3(-3, 5, 6), lux: 1000)
        let checks = try texture(8, 8, levels: 4) { corners($0, $1, 8, 8) }
        // Different in each channel: only one of them counts.
        let steps = try texture(8, 4) { x, y in SIMD4(Float(x) / 7, 1 - Float(x) / 7, Float(y) / 3, Float(y % 2)) }
        let bumps = try texture(32, 32, levels: 6) { x, y in
            let slope = SIMD2(sin(Float(x) * .pi / 8), cos(Float(y) * .pi / 8)) * 0.4
            return SIMD4(slope.x * 0.5 + 0.5, slope.y * 0.5 + 0.5, 0.2, 1)
        }
        let looks: [(inout PBR) -> Void] = [
            { $0.baseColor = .init(tint: color(1, 0.8, 0.6), texture: .init(checks)) },
            { $0.roughness = .init(scale: 1, texture: .init(steps)) },
            { $0.metallic = .init(scale: 0.8, texture: .init(steps)); $0.roughness = 0.4 },
            { $0.specular = .init(scale: 1, texture: .init(steps)); $0.roughness = 0.3 },
            { $0.normal = .init(texture: .init(bumps)); $0.roughness = 0.5 },
            { $0.emissiveColor = .init(color: color(0.2, 0.5, 0.2), texture: .init(checks)); $0.emissiveIntensity = 0.7 },
            { $0.ambientOcclusion = .init(texture: .init(steps)); $0.baseColor = .init(tint: color(0.4, 0.8, 0.5)) },
        ]
        for (column, change) in looks.enumerated() {
            var material = surface(color(0.8, 0.7, 0.6), roughness: 0.8)
            change(&material)
            let x = Float(column) - 3
            renderer.add(.generateSphere(radius: 0.45), [material], at: V3(x, 1.3, 0))
            renderer.add(.generatePlane(width: 0.9, height: 0.9), [material], at: V3(x, 0.2, 0)).orientation = Transform(pitch: -0.3, yaw: 0.2).rotation
            renderer.add(.generateBox(size: 0.6), [material], at: V3(x, -1.1, 0)).orientation = Transform(pitch: 0.5, yaw: 0.5).rotation
        }
        renderer.add(.generatePlane(width: 0.6, height: 0.6), [UnlitMaterial(texture: checks)], at: V3(3.6, 1.6, 0))
        renderer.add(.generatePlane(width: 0.6, height: 0.6), [{ var m = SimpleMaterial(); m.color = .init(tint: color(0.5, 1, 0.8), texture: .init(checks)); m.roughness = 0.6; return m }()], at: V3(3.6, 0.8, 0))
    }

    /// What a shader finds in each slot: with nothing in it, and with bytes
    /// some slots take for sRGB.
    static let slots = ParityScene(name: "slots", width: 256, height: 96) { renderer in
        renderer.cameraSettings.isToneMappingEnabled = false
        renderer.cameraSettings.colorBackground = .color(gray(0))
        renderer.orthographic(from: V3(0, 0, 10), height: 3)
        let steps = CustomMaterial.Texture(try texture(4, 4) { x, y in SIMD4(Float(x) / 3, Float(y) / 3, 0.5, x == 3 ? 0.5 : 1) })
        for column in 0..<8 {
            for row in 0..<2 {
                let material = try ShaderPairs.material("slot", SIMD4(Float(column), 0, 0, 0), lit: false) {
                    guard row == 1 else { return }
                    $0.baseColor.texture = steps
                    $0.emissiveColor.texture = steps
                    $0.roughness.texture = steps
                    $0.metallic.texture = steps
                    $0.specular.texture = steps
                    $0.normal.texture = steps
                    $0.ambientOcclusion.texture = steps
                    $0.blending = .transparent(opacity: .init(scale: 1, texture: steps))
                }
                renderer.add(.generatePlane(width: 0.8, height: 0.8), [material], at: V3(Float(column) - 3.5, 0.6 - Float(row) * 1.2, 0))
            }
        }
    }

    /// Every format, in a slot of colours and in one of numbers.
    static let formats = ParityScene(name: "formats", width: 270, height: 96) { renderer in
        renderer.cameraSettings.isToneMappingEnabled = false
        renderer.cameraSettings.colorBackground = .color(gray(0))
        renderer.orthographic(from: V3(0, 0, 10), height: 3)
        let formats: [MTLPixelFormat] = [.r8Unorm, .rg8Unorm, .rgba8Unorm, .rgba8Unorm_srgb, .bgra8Unorm, .bgra8Unorm_srgb, .r16Float, .rg16Float, .rgba16Float]
        for (column, format) in formats.enumerated() {
            // Five by three: rows of bytes that end anywhere.
            let texture = try texture(5, 3, format) { x, y in SIMD4(Float(x) / 4, 0.2 + Float(y) * 0.3, 0.9 - Float(x) * 0.2, 1) }
            for row in 0..<2 {
                let material = try ShaderPairs.material("slot", SIMD4(row == 0 ? 0 : 2, 0, 0, 0), lit: false) {
                    $0.baseColor.texture = .init(texture)
                    $0.roughness.texture = .init(texture)
                }
                renderer.add(.generatePlane(width: 0.8, height: 0.8), [material], at: V3((Float(column) - 4) * 0.92, 0.6 - Float(row) * 1.2, 0))
            }
        }
    }

    /// How a texture is read between its texels and past its edges: by a
    /// shader's word, and by a material's.
    static let samplers = ParityScene(name: "samplers", width: 256, height: 160) { renderer in
        renderer.cameraSettings.isToneMappingEnabled = false
        renderer.cameraSettings.colorBackground = .color(gray(0))
        renderer.orthographic(from: V3(0, 0, 10), height: 2.5)
        let checks = try texture(8, 4) { corners($0, $1, 8, 4) }
        for (column, name) in ["nearest", "clamped", "mirrored"].enumerated() {
            let material = try ShaderPairs.material(name, SIMD4(2.5, 0, 0, 0), lit: false) { $0.custom.texture = .init(checks) }
            renderer.add(.generatePlane(width: 0.9, height: 0.9), [material], at: V3(Float(column) - 1.5, 0.6, 0))
        }
        for (column, mode) in [MTLSamplerAddressMode.repeat, .clampToEdge, .mirrorRepeat].enumerated() {
            let sampler = MTLSamplerDescriptor()
            sampler.magFilter = column == 1 ? .nearest : .linear
            sampler.minFilter = sampler.magFilter
            sampler.sAddressMode = mode
            sampler.tAddressMode = column == 0 ? .clampToEdge : .repeat
            var material = UnlitMaterial()
            material.color = .init(texture: .init(checks, sampler: .init(sampler)))
            renderer.add(try wide(), [material], at: V3(Float(column) - 1.5, -0.6, 0)).scale = V3(0.45, 0.45, 0.45)
        }
        renderer.add(try wide(), [UnlitMaterial(texture: checks)], at: V3(1.5, -0.6, 0)).scale = V3(0.45, 0.45, 0.45)
    }

    /// Textures too fine for the picture, flat and at a slant, and each level
    /// by itself.
    static let smallerLevels = ParityScene(name: "smaller-levels", width: 256, height: 192, outliers: 0.3) { renderer in
        renderer.cameraSettings.isToneMappingEnabled = false
        renderer.cameraSettings.colorBackground = .color(gray(0))
        renderer.orthographic(from: V3(0, 0, 10), height: 3)
        // Neither side halves evenly all the way down.
        let uneven = try texture(44, 20, levels: 6) { x, y in SIMD4(Float(x * 7 % 11) / 10, Float(y * 3 % 5) / 4, Float((x / 4 + y / 4) % 2), 1) }
        for column in 0..<6 {
            let material = try ShaderPairs.material("level", SIMD4(Float(column), 0, 0, 0), lit: false) { $0.custom.texture = .init(uneven) }
            renderer.add(.generatePlane(width: 0.6, height: 0.6), [material], at: V3(Float(column) * 0.65 - 1.63, 1.1, 0))
        }
        let soft = try texture(64, 64, levels: 7) { x, y in SIMD4(0.5 + 0.5 * sin(Float(x) * .pi / 16), 0.5 + 0.5 * cos(Float(y) * .pi / 16), 0.5, 1) }
        for (column, name) in ["smaller", "smallerSharply"].enumerated() {
            for (row, repeats) in [Float(1.7), 6].enumerated() {
                let material = try ShaderPairs.material(name, SIMD4(repeats, 0, 0, 0), lit: false) { $0.custom.texture = .init(soft) }
                renderer.add(.generatePlane(width: 0.8, height: 0.8), [material], at: V3(Float(column) * 0.9 - 1.4, 0.2 - Float(row), 0))
            }
        }
        var slanted = UnlitMaterial()
        slanted.color = .init(texture: .init(soft))
        renderer.add(.generatePlane(width: 1.4, height: 1.8), [slanted], at: V3(1.1, -0.3, 0)).orientation = Transform(yaw: 0.6).rotation
    }

    /// Textures with holes in them, by each kind of material, and what shadow
    /// they cast.
    static let cutOuts = ParityScene(name: "cut-outs", width: 288, height: 192) { renderer in
        renderer.cameraSettings.isToneMappingEnabled = false
        renderer.cameraSettings.colorBackground = .color(gray(0.1))
        renderer.orthographic(from: V3(1, 7, 6), height: 5)
        renderer.sun(from: V3(-2, 7, 2), lux: 1500, shadow: Shadow(shadowProjection: .fixed(zNear: 0.1, zFar: 30, orthographicScale: 12), depthBias: 1))
        renderer.add(.generatePlane(width: 9, depth: 8), [surface(color(0.8, 0.8, 0.75), roughness: 0.9)])
        let leaf = try texture(16, 16) { x, y in
            let d = SIMD2(Float(x) - 7.5, Float(y) - 6)
            return SIMD4(0.3, 0.7, 0.2, max(0, 1 - (d.x * d.x + d.y * d.y).squareRoot() / 8))
        }
        let sheet = MeshResource.generatePlane(width: 1, depth: 1)
        @MainActor func put(_ index: Int, _ material: any Material) {
            renderer.add(sheet, [material], at: V3(Float(index % 5) * 1.35 - 2.7, 0.7, Float(index / 5) * 1.6 - 1.4)).orientation = Transform(pitch: 0.3).rotation
        }
        for (index, threshold) in [Float?.none, 0.0, 0.3, 0.3, 0.6].enumerated() {
            var material = PBR()
            material.baseColor = .init(tint: color(1, 1, 1, index == 3 ? 0.6 : 1), texture: .init(leaf))
            material.roughness = 0.7
            material.opacityThreshold = threshold
            if index == 4 { material.blending = .transparent(opacity: .init(scale: 1)) }
            put(index, material)
        }
        for index in 5..<8 {
            var material = PBR()
            material.baseColor = .init(tint: color(0.9, 0.5, 0.3), texture: index == 5 ? nil : .init(leaf))
            material.blending = .transparent(opacity: .init(scale: index == 7 ? 0.5 : 1, texture: index == 6 ? nil : .init(leaf)))
            put(index, material)
        }
        var unlit = UnlitMaterial()
        unlit.color = .init(tint: .white, texture: .init(leaf))
        unlit.opacityThreshold = 0.3
        put(8, unlit)
        unlit.opacityThreshold = nil
        unlit.blending = .transparent(opacity: .init(scale: 0.8))
        put(9, unlit)
        put(10, try ShaderPairs.material("holes", SIMD4(3, 0, 0, 0)))
        put(11, try ShaderPairs.material("holes", SIMD4(2, 0, 0, 0)) { $0.blending = .transparent(opacity: 1.0) })
        put(12, try ShaderPairs.material("fading") { $0.blending = .transparent(opacity: 1.0); $0.baseColor.tint = color(0.3, 0.4, 0.9) })
        var simple = SimpleMaterial()
        simple.color = .init(tint: color(1, 1, 1, 0.9), texture: .init(leaf))
        put(13, simple)
        simple.color.tint = .white
        put(14, simple)
    }

    /// A shader's opacity, over something, lit and not.
    static let seenThrough = ParityScene(name: "seen-through", width: 256, height: 128) { renderer in
        renderer.cameraSettings.isToneMappingEnabled = false
        renderer.cameraSettings.colorBackground = .color(gray(0.6))
        renderer.orthographic(from: V3(0, 0, 10), height: 2.4)
        renderer.sun(from: V3(2, 3, 5), lux: 1500)
        renderer.add(.generatePlane(width: 5, height: 0.3), [UnlitMaterial(color: color(0.1, 0.1, 0.4))], at: V3(0, 0, -1))
        for column in 0..<5 {
            for (row, lit) in [true, false].enumerated() {
                let material = try ShaderPairs.material(column < 3 ? "passed" : "fading", lit: lit) {
                    $0.baseColor.tint = color(0.9, 0.4, 0.2)
                    $0.emissiveColor.color = color(0.1, 0.3, 0.2)
                    $0.roughness = 0.4
                    if column != 0 && column != 3 { $0.blending = .transparent(opacity: .init(scale: column == 1 ? 0.4 : 0.8)) }
                }
                renderer.add(.generatePlane(width: 0.8, height: 0.9), [material], at: V3(Float(column) * 0.95 - 1.9, 0.55 - Float(row) * 1.1, 0)).orientation = Transform(yaw: 0.3).rotation
            }
        }
    }

    /// Shaders that set nothing, everything, too much, and bumps from slight
    /// to finer than a pixel, where each GPU's rounding picks another; and one
    /// with a shadow on it.
    static let ownShaders = ParityScene(name: "own-shaders", width: 320, height: 192, outliers: 0.4) { renderer in
        renderer.cameraSettings.isToneMappingEnabled = false
        renderer.cameraSettings.colorBackground = .color(gray(0.1))
        renderer.orthographic(from: V3(0, 0, 10), height: 3.6)
        renderer.sun(from: V3(-3, 5, 6), lux: 1000, shadow: Shadow(shadowProjection: .fixed(zNear: 0.1, zFar: 30, orthographicScale: 14), depthBias: 1))
        renderer.sun(from: V3(4, 1, 3), lux: 300, color: color(0.5, 0.7, 1))
        let ball = MeshResource.generateSphere(radius: 0.4), square = MeshResource.generatePlane(width: 0.8, height: 0.8)
        var row: [CustomMaterial] = [try ShaderPairs.material("nothing")]
        for index in 0..<2 {
            row.append(try ShaderPairs.material("passed") {
                $0.baseColor.tint = color(0.9, 0.6, 0.3)
                $0.roughness = .init(scale: index == 0 ? 0.3 : 0.8)
                $0.metallic = .init(scale: index == 0 ? 1 : 0.2)
                $0.specular = 0.9
                $0.emissiveColor.color = index == 0 ? .black : color(0.1, 0.2, 0.5)
            })
        }
        row.append(try ShaderPairs.material("beyond", SIMD4(1.5, -1, -2, 3)))
        row.append(try ShaderPairs.material("beyond", SIMD4(0.6, 2, 1.5, 0.5)))
        row.append(try CustomMaterial(from: surface(color(0.3, 0.8, 0.5), roughness: 0.35, metallic: 0.6), surfaceShader: .init(named: "passed", in: ShaderPairs.library)))
        for (column, material) in row.enumerated() { renderer.add(ball, [material], at: V3(Float(column) - 2.5, 1.2, 0)) }
        for (column, wave) in [SIMD4<Float>(6, 0.3, 0, 0.3), SIMD4(20, 0.3, 0.3, 0.3), SIMD4(90, 0.2, 0.2, 0.2), SIMD4(6, 0, 1.5, 0.6), SIMD4(400, 0.4, 0, 0.1), SIMD4(0, 0, 0, 0.5)].enumerated() {
            let material = try ShaderPairs.material("waves", wave)
            renderer.add(ball, [material], at: V3(Float(column) - 2.5, 0.2, 0))
            renderer.add(square, [material], at: V3(Float(column) - 2.5, -0.9, 0)).orientation = Transform(pitch: -0.4, yaw: 0.2).rotation
        }
        // Its shadow falls over the squares.
        renderer.add(.generateBox(width: 5, height: 0.15, depth: 0.15), [surface(color(1, 1, 1), roughness: 1)], at: V3(-1, 0.4, 2.2))
    }

    /// All a shader can ask for, a square each.
    static let readings = ParityScene(name: "readings", width: 256, height: 256) { renderer in
        renderer.cameraSettings.isToneMappingEnabled = false
        renderer.cameraSettings.colorBackground = .color(gray(0))
        renderer.orthographic(from: V3(1, 2, 8), height: 5)
        let square = try sheet(bitangent: V3(0.2, 0.9, 0.1), color: SIMD4(0.1, 0.4, 0.7, 0.8), uv1: SIMD2(0.3, 0.6), uv2: SIMD4(0.2, 0.4, 0.6, 0.8))
        for index in 0..<24 {
            let material = try ShaderPairs.material("reading", SIMD4(Float(index), 0, 0, 0), lit: false) { $0.roughness = 0.3; $0.opacityThreshold = 0.2 }
            let model = renderer.add(square, [material], at: V3(Float(index % 5) * 0.95 - 1.9, 1.9 - Float(index / 5) * 0.95, 0))
            model.scale = V3(0.42, 0.42, 0.42)
            model.orientation = Transform(yaw: 0.3, roll: 0.2).rotation
        }
        let behind = try ShaderPairs.material("reading", SIMD4(0, 0, 0, 0), lit: false) { $0.faceCulling = .none }
        let model = renderer.add(square, [behind], at: V3(1.9, -1.9, 0))
        model.scale = V3(-0.42, 0.42, 0.42)
    }

    /// Meshes with odd frames, or without one, seen from both sides and away
    /// from the middle, each showing its tangent, its bitangent and how a bump
    /// on it is lit.
    static let frames = ParityScene(name: "frames", width: 288, height: 192) { renderer in
        renderer.cameraSettings.isToneMappingEnabled = false
        renderer.cameraSettings.colorBackground = .color(gray(0.1))
        renderer.orthographic(from: V3(0, 0, 10), height: 4.4)
        renderer.sun(from: V3(-3, 5, 6), lux: 1000)
        let meshes = [
            try sheet(bitangent: V3(0, 1, 0)), try sheet(bitangent: V3(0.8, 0.6, 0.3)), try sheet(bitangent: V3(0, -3, 0)),
            try sheet(tangent: V3(0, 1, 0)), try sheet(), MeshResource.generatePlane(width: 2, height: 2),
        ]
        for (column, mesh) in meshes.enumerated() {
            for row in 0..<4 {
                let name = row < 2 ? "reading" : "waves", value = row < 2 ? SIMD4<Float>(Float(row) + 1, 0, 0, 0) : SIMD4(5, 0.5, 0.3, 0.6)
                let material = try ShaderPairs.material(name, value, lit: row >= 2) { $0.faceCulling = .none }
                let model = renderer.add(mesh, [material], at: V3(Float(column) * 1.05 - 2.6, 1.65 - Float(row) * 1.1, 0))
                model.scale = V3(0.45, 0.45, 0.45)
                model.orientation = Transform(yaw: row == 3 ? .pi - 0.4 : 0.4, roll: 0.2).rotation
            }
        }
    }

    /// What a shader's opacity begins with: the tint's alpha times the
    /// blending's, blended or not, and in its shadow; and what is left of
    /// another material's.
    static let opacities = ParityScene(name: "opacities", width: 384, height: 224) { renderer in
        renderer.cameraSettings.isToneMappingEnabled = false
        renderer.cameraSettings.colorBackground = .color(gray(0.5))
        renderer.orthographic(from: V3(0, 7, 5), height: 5)
        renderer.sun(from: V3(-2, 7, 2), lux: 1200, shadow: Shadow(shadowProjection: .fixed(zNear: 0.1, zFar: 30, orthographicScale: 14), depthBias: 1))
        renderer.add(.generatePlane(width: 10, depth: 1.4), [surface(color(0.8, 0.8, 0.75), roughness: 0.9)], at: V3(0, 0, -1.6))
        let square = MeshResource.generatePlane(width: 0.8, depth: 0.8)
        var column = 0, row = 0
        @MainActor func put(_ material: CustomMaterial) {
            renderer.add(square, [material], at: V3(Float(column) * 1.05 - 3.7, 0.5, Float(row) * 1.3 - 1.7))
            column += 1
        }
        let blendings: [CustomMaterial.Blending] = [.opaque, .transparent(opacity: 0.5)]
        for name in ["passed", "hiding"] {
            for alpha in [1, 0.4] {
                for blending in blendings {
                    put(try ShaderPairs.material(name) { $0.baseColor.tint = color(0.3, 0.8, 0.5, alpha); $0.roughness = 0.4; $0.blending = blending })
                }
            }
        }
        (column, row) = (0, 1)
        for reading in [Float(19), 20] {
            for alpha in [1, 0.4] {
                for blending in blendings {
                    put(try ShaderPairs.material("reading", SIMD4(reading, 0, 0, 0), lit: false) { $0.baseColor.tint = color(1, 1, 1, alpha); $0.blending = blending })
                }
            }
        }
        (column, row) = (0, 2)
        var others: [any Material] = [SimpleMaterial(color: color(0.9, 0.4, 0.2, 0.5), roughness: 0.4, isMetallic: false), SimpleMaterial(color: color(0.9, 0.4, 0.2), roughness: 0.3, isMetallic: true)]
        for (alpha, opacity, threshold) in [(1, 0.4, nil), (0.5, 0.4, nil), (0.5, nil, nil), (0.6, 0.4, 0.2)] as [(Double, Float?, Float?)] {
            var material = surface(color(0.3, 0.8, 0.5, alpha), roughness: 0.4)
            material.emissiveColor = .init(color: color(0.2, 0.1, 0.4))
            material.emissiveIntensity = 3
            if let opacity { material.blending = .transparent(opacity: .init(scale: opacity)) }
            material.opacityThreshold = threshold
            others.append(material)
        }
        var unlit = UnlitMaterial(color: color(0.8, 0.3, 0.2, 0.7))
        unlit.blending = .transparent(opacity: 0.5)
        others.append(unlit)
        for other in others { put(try CustomMaterial(from: other, surfaceShader: .init(named: "passed", in: ShaderPairs.library))) }
    }

    /// Channels that change places, colours with alpha too, of each kind of
    /// format, in a slot that decodes them and one that doesn't.
    static let swizzles = ParityScene(name: "swizzles", width: 256, height: 96) { renderer in
        renderer.cameraSettings.isToneMappingEnabled = false
        renderer.cameraSettings.colorBackground = .color(gray(0))
        renderer.orthographic(from: V3(0, 0, 10), height: 3)
        let ways: [MTLTextureSwizzleChannels] = [
            .init(red: .alpha, green: .alpha, blue: .alpha, alpha: .one), .init(red: .red, green: .red, blue: .red, alpha: .green),
            .init(red: .one, green: .zero, blue: .red, alpha: .red), .init(red: .blue, green: .red, blue: .green, alpha: .alpha),
        ]
        for (index, way) in ways.enumerated() {
            for (each, format) in [MTLPixelFormat.rgba8Unorm_srgb, .bgra8Unorm_srgb, .rgba8Unorm, .r8Unorm].enumerated() {
                let texture = try LowLevelTexture(descriptor: .init(pixelFormat: format, width: 4, height: 4, textureUsage: [.shaderRead], swizzle: way))
                try fill(texture) { _, _ in SIMD4(0.5, 0.25, 0.75, 0.4) }
                let resource = try TextureResource(from: texture)
                for row in 0..<2 {
                    let material = try ShaderPairs.material("slot", SIMD4(row == 0 ? 0 : 2, 0, 0, 0), lit: false) { $0.baseColor.texture = .init(resource); $0.roughness.texture = .init(resource) }
                    renderer.add(.generatePlane(width: 0.45, height: 1), [material], at: V3(Float(index * 4 + each) * 0.5 - 3.75, 0.7 - Float(row) * 1.4, 0))
                }
            }
        }
    }

    /// What a plain material's normal map is turned by, and one of the game's
    /// own shaders': the mesh's tangents, mirrored, missing or neither upright
    /// nor of length 1, on sheets that are mirrored and stretched.
    static let frameOfBumps = ParityScene(name: "frame-of-bumps", width: 384, height: 320) { renderer in
        renderer.cameraSettings.isToneMappingEnabled = false
        renderer.cameraSettings.colorBackground = .color(gray(0))
        renderer.orthographic(from: V3(0, 0, 10), height: 5)
        renderer.sun(from: V3(3, 2, 4), lux: 1500)
        renderer.sun(from: V3(-2, 3, -4), lux: 1500)
        let slope = try texture(2, 2) { x, y in SIMD4(0.8, x == 0 ? 0.7 : 0.3, 0.8, 1) }
        var plain = surface(color(0.8, 0.8, 0.8), roughness: 0.4, metallic: 1)
        plain.normal = .init(texture: .init(slope))
        plain.faceCulling = .none
        let own = try ShaderPairs.material("waves", SIMD4(0, 0, 0.5, 0.7)) { $0.faceCulling = .none }
        let x = V3(1, 0, 0), y = V3(0, 1, 0)
        let frames: [(V3?, V3?)] = [(x, y), (-x, y), (x, -y), (V3(2, 1.5, 0), y), (V3(1, 0, 0.8), V3(0.3, 0.2, 0)), (x, nil), (nil, y), (nil, nil)]
        for (column, frame) in frames.enumerated() {
            let mesh = try sheet(tangent: frame.0, bitangent: frame.1)
            for (row, scale) in [V3(1, 1, 1), V3(-1, 1, 1), V3(1, 0.4, 1), V3(1, 1, -1)].enumerated() {
                for (each, material) in ([plain, own] as [any Material]).enumerated() {
                    let one = renderer.add(mesh, [material], at: V3((Float(column) - 3.5) * 0.7 + Float(each) * 0.28 - 0.14, 1.8 - Float(row) * 1.2, 0))
                    one.transform = Transform(scale: scale * V3(0.13, 0.5, 0.5), rotation: simd_quatf(angle: 0.5, axis: V3(0.6, 0.8, 0)), translation: one.position)
                }
            }
        }
    }

    /// Which of two shows where depth doesn't say: each kind of material over
    /// each, added in both orders, nearer but leaving no depth, and in one
    /// place. Among one kind Apple's order is anyone's guess in a scene of
    /// more than some twenty parts, so none is over its own.
    static let kindsInOrder = ParityScene(name: "kinds-in-order", width: 384, height: 256) { renderer in
        renderer.cameraSettings.isToneMappingEnabled = false
        renderer.cameraSettings.colorBackground = .color(gray(0))
        renderer.orthographic(from: V3(0, 0, 10), height: 8)
        renderer.sun(from: V3(1, 1, 3), lux: 2000)
        @MainActor func kind(_ index: Int, _ tint: SKColor, leavesDepth: Bool) throws -> any Material {
            switch index {
            case 0, 4:
                var own = try ShaderPairs.material("passed", lit: index == 0) { $0.baseColor.tint = tint; $0.emissiveColor.color = index == 0 ? .black : tint }
                own.writesDepth = leavesDepth
                return own
            case 1, 3:
                var plain = surface(tint, roughness: 0.8)
                plain.opacityThreshold = index == 1 ? nil : 0.1
                plain.writesDepth = leavesDepth
                return plain
            default:
                var unlit = UnlitMaterial(color: tint)
                unlit.opacityThreshold = index == 2 ? nil : 0.1
                unlit.writesDepth = leavesDepth
                return unlit
            }
        }
        let square = MeshResource.generatePlane(width: 0.4, height: 0.4), wide = MeshResource.generatePlane(width: 0.6, height: 0.3)
        let orange = color(0.9, 0.5, 0.2), blue = color(0.2, 0.4, 0.9)
        for above in 0..<6 {
            for below in 0..<6 where below != above {
                for (each, place) in [V3(-5.6, -3.4, 0.5), V3(-1.8, -3.4, 0.5), V3(2, -3.4, 0), V3(-1.8, 0.2, 0)].enumerated() {
                    let at = place + V3(Float(above) * 0.62, Float(below) * 0.55, 0), under = V3(at.x, at.y, 0)
                    if each % 2 == 0 { renderer.add(square, [try kind(above, orange, leavesDepth: each >= 2)], at: at) }
                    renderer.add(wide, [try kind(below, blue, leavesDepth: true)], at: under)
                    if each % 2 == 1 { renderer.add(square, [try kind(above, orange, leavesDepth: each >= 2)], at: at) }
                }
            }
        }
    }

    /// Sheets of one kind that overlap in one place: the later one shows.
    static let sheetsInOrder = ParityScene(name: "sheets-in-order") { renderer in
        renderer.cameraSettings.isToneMappingEnabled = false
        renderer.cameraSettings.colorBackground = .color(gray(0))
        renderer.orthographic(from: V3(0, 0, 10), height: 3)
        renderer.sun(from: V3(1, 1, 3), lux: 2000)
        let square = MeshResource.generatePlane(width: 0.5, height: 0.5)
        let tints = [color(0.9, 0.2, 0.2), color(0.2, 0.9, 0.2), color(0.2, 0.2, 0.9)]
        for (column, order) in [[0, 1, 2], [0, 2, 1], [1, 0, 2], [1, 2, 0], [2, 0, 1], [2, 1, 0]].enumerated() {
            for (step, tint) in order.enumerated() {
                renderer.add(square, [surface(tints[tint], roughness: 0.8)], at: V3(Float(column % 3) - 1.1 + Float(step) * 0.12, Float(column / 3) * 1.2 - 0.7 + Float(step) * 0.12, 0))
            }
        }
    }

    /// Where on the output a shader is, drawn in a part of it.
    static let partReadings = ParityScene(
        name: "part-readings", width: 192, height: 192, viewport: .init(originX: 0.25, originY: 0.125, width: 0.5, height: 0.75)
    ) { renderer in
        renderer.cameraSettings.isToneMappingEnabled = false
        renderer.cameraSettings.colorBackground = .color(gray(0))
        renderer.orthographic(from: V3(0, 0, 10), height: 2)
        renderer.add(.generatePlane(width: 1.2, height: 1.2), [try ShaderPairs.material("reading", SIMD4(11, 0, 0, 0), lit: false)])
    }

    /// The tone curve over a shader's light.
    static let tonedShaders = ParityScene(name: "toned-shaders", width: 192, height: 96) { renderer in
        renderer.cameraSettings.colorBackground = .color(gray(0.3))
        renderer.orthographic(from: V3(0, 0, 10), height: 2)
        renderer.sun(from: V3(1, 2, 4), lux: 3000)
        let checks = try texture(4, 4) { corners($0, $1, 4, 4) }
        for (column, lit) in [true, false].enumerated() {
            let material = try ShaderPairs.material("passed", lit: lit) { $0.emissiveColor.color = color(0.8, 0.5, 0.2) }
            renderer.add(.generateSphere(radius: 0.4), [material], at: V3(Float(column) - 1.5, 0, 0))
        }
        renderer.add(.generatePlane(width: 0.8, height: 0.8), [UnlitMaterial(texture: checks)], at: V3(0.5, 0, 0))
        var plain = UnlitMaterial(applyPostProcessToneMap: false)
        plain.color = .init(texture: .init(checks))
        renderer.add(.generatePlane(width: 0.8, height: 0.8), [plain], at: V3(1.5, 0, 0))
    }

    /// Textures written again after they were first drawn: the same one, and
    /// another in its place, whose holes change the shadow too.
    static let refilled: ParityScene = {
        let row = try? LowLevelTexture(descriptor: .init(pixelFormat: .rgba16Float, width: 64, height: 1, textureUsage: [.shaderRead]))
        let small = try? LowLevelTexture(descriptor: .init(pixelFormat: .rgba8Unorm, width: 8, height: 8, mipmapLevelCount: 4, textureUsage: [.shaderRead]))
        var swapped: TextureResource?, holed: TextureResource?
        var scene = ParityScene(name: "refilled", width: 192, height: 128) { renderer in
            guard let row, let small else { return }
            renderer.cameraSettings.isToneMappingEnabled = false
            renderer.cameraSettings.colorBackground = .color(gray(0.1))
            renderer.orthographic(from: V3(0, 0, 10), height: 2)
            try fill(row) { _, _ in SIMD4(1, 0, 1, 1) }
            try fill(small) { _, _ in SIMD4(1, 0, 1, 1) }
            let ramp = try TextureResource(from: row)
            renderer.add(.generateSphere(radius: 0.45), [try ShaderPairs.material("ramp", SIMD4(1, 1, 1, 0), lit: false) { $0.custom.texture = .init(ramp) }], at: V3(-0.9, 0, 0))
            renderer.add(.generatePlane(width: 0.8, height: 0.8), [UnlitMaterial(texture: try TextureResource(from: small))], at: V3(0.1, 0, 0))
            let other = try texture(2, 2) { _, _ in SIMD4(1, 0, 1, 1) }
            swapped = other
            renderer.add(.generatePlane(width: 0.8, height: 0.8), [UnlitMaterial(texture: other)], at: V3(1, 0, 0))
            renderer.sun(from: V3(0, 5, 5), lux: 1500, shadow: Shadow(shadowProjection: .fixed(zNear: 0.1, zFar: 30, orthographicScale: 6), depthBias: 1))
            renderer.add(.generatePlane(width: 3, height: 0.5), [surface(color(0.8, 0.8, 0.75), roughness: 0.9)], at: V3(0, -0.7, 0))
            let whole = try texture(4, 4, .rgba8Unorm_srgb) { _, _ in SIMD4(1, 1, 1, 1) }
            holed = whole
            var cut = surface(color(1, 1, 1), roughness: 0.6)
            cut.baseColor.texture = .init(whole)
            cut.opacityThreshold = 0.3
            renderer.add(.generatePlane(width: 1.93, height: 0.3), [cut], at: V3(0, 0.6, 1.3))
        }
        scene.change = { _ in
            guard let row, let small else { return }
            try fill(row) { x, _ in SIMD4(Float(x) / 63 * 2, x % 16 < 8 ? 0.6 : 0.3, 1 - Float(x) / 63, 1) }
            try fill(small) { corners($0, $1, 8, 8) }
            let other = try LowLevelTexture(descriptor: .init(pixelFormat: .rgba8Unorm, width: 3, height: 3, textureUsage: [.shaderRead]))
            try fill(other) { corners($0, $1, 3, 3) }
            swapped?.replace(with: other)
            let holes = try LowLevelTexture(descriptor: .init(pixelFormat: .rgba8Unorm_srgb, width: 8, height: 4, textureUsage: [.shaderRead]))
            try fill(holes) { x, _ in SIMD4(0.8, 0.5, 0.3, x % 4 < 2 ? 0 : 1) }
            holed?.replace(with: holes)
        }
        return scene
    }()
}

/// Two metres across, facing +z, with only what is given besides a normal and
/// uvs.
@MainActor private func sheet(tangent: V3? = nil, bitangent: V3? = nil, color: SIMD4<Float>? = nil, uv1: SIMD2<Float>? = nil, uv2: SIMD4<Float>? = nil, uvs: ClosedRange<Float> = 0...1) throws -> MeshResource {
    var attributes: [LowLevelMesh.Attribute] = [
        .init(semantic: .position, format: .float3, offset: 0), .init(semantic: .normal, format: .float3, offset: 12), .init(semantic: .uv0, format: .float2, offset: 24),
    ]
    if tangent != nil { attributes.append(.init(semantic: .tangent, format: .float3, offset: 32)) }
    if bitangent != nil { attributes.append(.init(semantic: .bitangent, format: .float3, offset: 44)) }
    if color != nil { attributes.append(.init(semantic: .color, format: .float4, offset: 56)) }
    if uv1 != nil { attributes.append(.init(semantic: .uv1, format: .float2, offset: 72)) }
    if uv2 != nil { attributes.append(.init(semantic: .uv2, format: .float4, offset: 80)) }
    let mesh = try LowLevelMesh(descriptor: .init(vertexCapacity: 4, vertexAttributes: attributes, vertexLayouts: [.init(bufferIndex: 0, bufferStride: 96)], indexCapacity: 6, indexType: .uint16))
    mesh.withUnsafeMutableBytes(bufferIndex: 0) { bytes in
        for i in 0..<4 {
            let x = Float(i % 2 * 2 - 1), y = Float(i / 2 * 2 - 1), t = tangent ?? V3(), b = bitangent ?? V3(), c = color ?? SIMD4(), u1 = uv1 ?? SIMD2(), u2 = uv2 ?? SIMD4()
            func uv(_ v: Float) -> Float { uvs.lowerBound + (v + 1) / 2 * (uvs.upperBound - uvs.lowerBound) }
            let values = [x, y, 0, 0, 0, 1, uv(x), uv(y), t.x, t.y, t.z, b.x, b.y, b.z, c.x, c.y, c.z, c.w, u1.x + x * 0.1, u1.y, u2.x, u2.y, u2.z, u2.w]
            for (k, value) in values.enumerated() { bytes.storeBytes(of: value, toByteOffset: i * 96 + k * 4, as: Float.self) }
        }
    }
    mesh.withUnsafeMutableIndices { bytes in
        for (k, index) in [UInt16(0), 1, 3, 0, 3, 2].enumerated() { bytes.storeBytes(of: index, toByteOffset: k * 2, as: UInt16.self) }
    }
    mesh.parts.append(.init(indexCount: 6, bounds: BoundingBox(min: V3(-1, -1, 0), max: V3(1, 1, 0))))
    return try MeshResource(from: mesh)
}

/// Its uvs go past the texture on every side.
@MainActor private func wide() throws -> MeshResource {
    try sheet(uvs: -0.8...1.7)
}

extension ParityScene {
    /// What an `OpacityComponent` makes see-through: things of every kind, some
    /// as one, over a pattern.
    static let faded = ParityScene(name: "faded", width: 384, height: 256, outliers: 0.2) { renderer in
        renderer.cameraSettings.colorBackground = .color(gray(0.5))
        renderer.orthographic(from: V3(0, 0, 10), height: 5)
        renderer.sun(from: V3(-3, 5, 6), lux: 1200)
        for index in 0..<6 {
            renderer.add(.generatePlane(width: 7.4, height: 0.2), [UnlitMaterial(color: index % 2 == 0 ? color(0.1, 0.1, 0.4) : color(0.9, 0.8, 0.4))], at: V3(0, 2.1 - Float(index) * 0.84, -3))
        }
        let ball = MeshResource.generateSphere(radius: 0.4), square = MeshResource.generatePlane(width: 0.7, height: 0.7), box = MeshResource.generateBox(size: 0.55)
        let clay = surface(color(0.85, 0.5, 0.3), roughness: 0.4), leaf = surface(color(0.3, 0.7, 0.3), roughness: 0.7)
        var glass = surface(color(0.3, 0.6, 1), roughness: 0.3)
        glass.blending = .transparent(opacity: 0.6)
        func place(_ column: Int, _ row: Int, _ z: Float = 0) -> V3 { V3(Float(column) * 0.95 - 3.3, 2 - Float(row) * 0.95, z) }
        /// Under one, whose opacity this is.
        @MainActor func one(_ opacity: Float, at position: V3, _ parts: [Entity]) {
            let one = Entity(components: OpacityComponent(opacity: opacity))
            one.position = position
            for part in parts { one.addChild(part) }
            renderer.entities.append(one)
        }
        @MainActor func part(_ mesh: MeshResource, _ material: any Material, _ position: V3 = V3(0, 0, 0), yaw: Float = 0, opacity: Float? = nil) -> Entity {
            let model = ModelEntity(mesh: mesh, materials: [material])
            model.position = position
            model.orientation = Transform(yaw: yaw).rotation
            if let opacity { model.components.set(OpacityComponent(opacity: opacity)) }
            return model
        }
        // Little to all of it, and beyond.
        for (column, opacity) in [Float(0), 0.1, 0.35, 0.65, 0.9, 1, 7].enumerated() { one(opacity, at: place(column, 0), [part(ball, clay)]) }
        // Metal, blended itself, unlit, one that shines, seen from both sides.
        var shining = clay, both = clay
        shining.emissiveColor = .init(color: color(0.2, 0.4, 0.8))
        both.faceCulling = .none
        let kinds: [any Material] = [surface(color(1, 0.8, 0.4), roughness: 0.4, metallic: 1), glass, UnlitMaterial(color: color(0.9, 0.3, 0.5)), shining, both]
        for (column, material) in kinds.enumerated() {
            one(0.5, at: place(column, 1), [part(column == 4 ? box : ball, material, yaw: 0.6)])
        }
        // As one, over each other, crossing, with what is blended in front and
        // behind, and each by itself.
        one(0.5, at: place(5, 1), [part(ball, clay, V3(-0.1, 0, 0)), part(ball, leaf, V3(0.15, 0.1, 0.2))])
        one(0.5, at: place(6, 1), [part(square, both, yaw: 0.6), part(square, leaf, yaw: -0.6)])
        one(0.6, at: place(0, 2), [part(ball, clay), part(square, glass, V3(0.1, 0.1, 1)), part(square, glass, V3(-0.1, 0.1, 1.2))])
        one(0.6, at: place(1, 2), [part(square, glass, V3(0.1, 0.1, 0)), part(ball, clay, V3(0, 0, 1))])
        one(0.5, at: place(2, 2), [part(ball, clay, V3(-0.1, 0, 0)), part(ball, leaf, V3(0.15, 0.1, 0.2), opacity: 0.6)])
        one(0.5, at: place(3, 2), [part(ball, leaf, V3(0.15, 0.1, 0.2), opacity: 1), part(ball, clay, V3(-0.1, 0, 0), opacity: 1)])
        one(1, at: place(4, 2), [part(ball, clay, V3(-0.1, 0, 0)), part(ball, leaf, V3(0.15, 0.1, 0.2), opacity: 0.6)])
        // Among what is blended: nearer than the middle of the two, and
        // further.
        for column in 5..<7 {
            one(0.6, at: place(column, 2), [part(ball, clay, V3(-0.1, 0, -0.8)), part(ball, leaf, V3(0.15, 0.1, 1.2))])
            renderer.add(square, [glass], at: place(column, 2, column == 5 ? 0 : 0.4))
        }
        // Textures, holes, and shaders of the game's own.
        @MainActor func put(_ column: Int, _ material: any Material) { one(0.6, at: place(column, 3), [part(square, material, yaw: 0.3), part(ball, clay, V3(0.2, -0.2, -0.6))]) }
        let soft = try texture(16, 16) { x, y in
            let d = SIMD2(Float(x) - 7.5, Float(y) - 7.5)
            return SIMD4(0.4 + Float(x) / 30, 0.7, 0.2 + Float(y) / 30, max(0, 1 - (d.x * d.x + d.y * d.y).squareRoot() / 9))
        }
        var painted = PBR()
        painted.baseColor = .init(texture: .init(soft))
        painted.roughness = 0.6
        put(0, painted)
        painted.opacityThreshold = 0.3
        put(1, painted)
        painted.opacityThreshold = nil
        painted.blending = .transparent(opacity: .init(scale: 0.9, texture: .init(soft)))
        put(2, painted)
        put(3, try ShaderPairs.material("holes", SIMD4(3, 0, 0, 0)))
        put(4, try ShaderPairs.material("fading") { $0.blending = .transparent(opacity: 1.0); $0.baseColor.tint = color(0.3, 0.4, 0.9) })
        put(5, try ShaderPairs.material("passed", lit: false) { $0.emissiveColor.color = color(0.6, 0.3, 0.2) })
        // Copies, and one that ignores depth.
        let copies = part(.generateSphere(radius: 0.2), clay)
        let places = [V3(-0.15, 0, 0), V3(0.1, 0.1, 0.1), V3(0.1, -0.15, -0.1)].map { Transform(translation: $0) }
        copies.components.set(try MeshInstancesComponent(mesh: .generateSphere(radius: 0.2), instances: try placed(places)))
        one(0.5, at: place(6, 3), [copies])
        var ghost = leaf
        ghost.readsDepth = false
        one(0.5, at: place(0, 4), [part(square, ghost)])
        renderer.add(ball, [clay], at: place(0, 4, 1))
        // The nearer middle is drawn last, wherever that is across the view.
        for (index, way) in [Float(1), -1].enumerated() {
            for (material, z, x) in [(glass, Float(0.6), Float(2.4)), (leaf, 0.4, 0)] as [(PBR, Float, Float)] {
                var material = material
                (material.blending, material.writesDepth) = (.transparent(opacity: 0.6), false)
                renderer.add(.generatePlane(width: x == 0 ? 0.6 : 5.6, height: x == 0 ? 0.3 : 0.12), [material], at: V3(1 + way * x, -1.7 - Float(index) * 0.35, z))
            }
        }
    }

    /// Cut-outs whose samples their alpha picks, one after another, fading or
    /// not; and an opaque shader of the game's own that says how much there is.
    static let fadedHoles = ParityScene(name: "faded-holes", width: 320, height: 128) { renderer in
        renderer.cameraSettings.colorBackground = .color(gray(0.5))
        renderer.orthographic(from: V3(0, 0, 10), height: 2)
        renderer.sun(from: V3(-3, 5, 6), lux: 1200)
        renderer.add(.generatePlane(width: 4.8, height: 0.3), [UnlitMaterial(color: color(0.1, 0.1, 0.4))], at: V3(0, 0, -3))
        let soft = try texture(16, 16) { x, y in
            let d = SIMD2(Float(x) - 7.5, Float(y) - 7.5)
            return SIMD4(0.4 + Float(x) / 30, 0.7, 0.2 + Float(y) / 30, max(0, 1 - (d.x * d.x + d.y * d.y).squareRoot() / 9))
        }
        var leaf = PBR()
        leaf.baseColor = .init(texture: .init(soft))
        leaf.roughness = 0.6
        leaf.opacityThreshold = 0.3
        let square = MeshResource.generatePlane(width: 0.7, height: 0.7), clay = surface(color(0.85, 0.5, 0.3), roughness: 0.4)
        let own = try ShaderPairs.material("fading") { $0.baseColor.tint = color(0.3, 0.4, 0.9) }
        for (index, (material, opacity)) in ([(leaf, 1), (leaf, 0.6), (leaf, 0.8), (clay, 0.6), (leaf, 0.4), (own, 1), (own, 0.6), (clay, 0.8), (own, 0.3), (leaf, 0.6)] as [(any Material, Float)]).enumerated() {
            let model = renderer.add(square, [material], at: V3(Float(index % 5) * 0.95 - 1.9, index < 5 ? 0.45 : -0.45, Float(index) * 0.1))
            if opacity < 1 { model.components.set(OpacityComponent(opacity: opacity)) }
        }
    }

    /// Something of which there is only a part casts as if it was all there,
    /// and one of which there is none doesn't; and shadows on what fades.
    static let fadedShadows = ParityScene(name: "faded-shadows", width: 256, height: 128) { renderer in
        renderer.cameraSettings.isToneMappingEnabled = false
        renderer.cameraSettings.colorBackground = .color(gray(0.5))
        renderer.orthographic(from: V3(0, 7, 5), height: 3.4)
        renderer.sun(from: V3(-2, 7, 2), lux: 1200, shadow: Shadow(shadowProjection: .fixed(zNear: 0.1, zFar: 30, orthographicScale: 14), depthBias: 1))
        let floor = surface(color(0.8, 0.8, 0.75), roughness: 0.9), clay = surface(color(0.85, 0.5, 0.3), roughness: 0.6), tile = MeshResource.generateBox(width: 0.7, height: 0.1, depth: 0.7)
        renderer.add(.generatePlane(width: 5, depth: 1.5), [floor], at: V3(0, 0, -0.9))
        renderer.add(.generatePlane(width: 5, depth: 1.5), [floor], at: V3(0, 0, 0.9)).components.set(OpacityComponent(opacity: 0.5))
        for (column, opacity) in [Float(0), 0.02, 0.5, 1].enumerated() {
            for z in [Float(-0.8), 1] { renderer.add(tile, [clay], at: V3(Float(column) * 1.2 - 1.8, 0.6, z)).components.set(OpacityComponent(opacity: opacity)) }
        }
    }
}
