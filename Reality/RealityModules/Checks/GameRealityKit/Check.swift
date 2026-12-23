import Metal
import RealityKit
import simd
import UIKit

/// Never run: it compiles only while the port's names and signatures are
/// Apple's.
@MainActor func drawsAScene(device: any MTLDevice) throws {
    let renderer = try RealityRenderer()
    renderer.cameraSettings.antialiasing = .multisample4X
    renderer.cameraSettings.isToneMappingEnabled = false
    renderer.cameraSettings.colorBackground = .color(UIColor.black.cgColor)

    let camera = Entity()
    camera.components.set(OrthographicCameraComponent())
    camera.look(at: .zero, from: [0, 5, 5], relativeTo: nil)
    renderer.entities.append(camera)
    renderer.activeCamera = camera

    var material = PhysicallyBasedMaterial()
    material.baseColor = .init(tint: .red)
    material.roughness = 0.4
    material.faceCulling = .none
    let model = ModelEntity(mesh: .generateBox(size: 1, cornerRadius: 0.1), materials: [material])
    model.orientation = simd_quatf(angle: .pi / 4, axis: [0, 1, 0])
    renderer.entities.append(model)

    let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba16Float, width: 64, height: 64, mipmapped: false)
    descriptor.usage = [.renderTarget, .shaderRead]
    guard let texture = device.makeTexture(descriptor: descriptor) else { return }
    try renderer.updateAndRender(deltaTime: 1 / 60, cameraOutput: .init(.singleProjection(colorTexture: texture)))
}

/// Textures, and a surface of the game's own.
@MainActor func shadesAModel(_ model: ModelEntity, device: any MTLDevice, queue: any MTLCommandQueue) throws {
    let ramp = try LowLevelTexture(descriptor: .init(pixelFormat: .rgba16Float, width: 64, height: 1, textureUsage: [.shaderRead]))
    let checks = try LowLevelTexture(descriptor: .init(textureType: .type2D, pixelFormat: .rgba8Unorm_srgb, width: 8, height: 8, mipmapLevelCount: 4, textureUsage: .shaderRead))
    guard let library = device.makeDefaultLibrary(), let commands = queue.makeCommandBuffer(), let encoder = commands.makeBlitCommandEncoder(),
          let texels = device.makeBuffer(length: 512, options: .storageModeShared), let event = device.makeEvent() else { return }
    texels.contents().storeBytes(of: 0x3C00, as: UInt16.self)
    encoder.copy(
        from: texels, sourceOffset: 0, sourceBytesPerRow: 512, sourceBytesPerImage: 512, sourceSize: MTLSize(width: 64, height: 1, depth: 1),
        to: ramp.replace(using: commands), destinationSlice: 0, destinationLevel: 0, destinationOrigin: MTLOrigin(x: 0, y: 0, z: 0)
    )
    encoder.generateMipmaps(for: checks.replace(using: commands))
    encoder.endEncoding()
    commands.encodeSignalEvent(event, value: 1)
    commands.commit()

    var own = try CustomMaterial(surfaceShader: CustomMaterial.SurfaceShader(named: "surface", in: library), lightingModel: .lit)
    own.custom = .init(value: [1, 2, 3, 4], texture: .init(try TextureResource(from: ramp)))
    own.baseColor = .init(tint: .white, texture: .init(try TextureResource(from: checks)))
    own.blending = .transparent(opacity: .init(floatLiteral: 0.5))
    own.faceCulling = .none
    if own.blending == .opaque || ramp === checks { own.blending = .transparent(opacity: own.blending == .transparent(opacity: 1.0) ? 0.5 : 1.0) }

    let sampler = MTLSamplerDescriptor()
    sampler.magFilter = .nearest
    sampler.sAddressMode = .clampToEdge
    var plain = PhysicallyBasedMaterial()
    plain.baseColor = .init(tint: .white, texture: .init(try TextureResource(from: checks), sampler: .init(sampler)))
    plain.normal = .init(texture: .init(try TextureResource(from: checks)))
    plain.opacityThreshold = 0.5
    model.model?.materials = [own, plain, UnlitMaterial(texture: try TextureResource(from: checks))]
}
