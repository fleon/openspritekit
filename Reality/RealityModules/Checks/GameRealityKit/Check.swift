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
