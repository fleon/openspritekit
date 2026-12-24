// Draws every scene with Apple's RealityKit into the folder given. Built by
// `Scripts/parity.sh`, outside the package: here `RealityKit` is Apple's.
import AppKit
import Metal
import RealityKit

@MainActor func run(picked: [String: [Float]]) throws {
    let folder = URL(fileURLWithPath: CommandLine.arguments[1])
    func write(_ value: some Encodable, _ name: String) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        try encoder.encode(value).write(to: folder.appendingPathComponent(name))
    }
    if CommandLine.arguments.count < 3 {
        try write(try Behaviour.measure(), "behaviour.json")
        try write(generatedMeshes(), "meshes.json")
        // To the thousandth: no more are asked for, and they come to a lot.
        try write(try Clips.measure().mapValues { $0.map { ($0 * 1000).rounded() / 1000 } }, "clips.json")
        try write(picked.mapValues { $0.map { ($0 * 10000).rounded() / 10000 } }, "picking.json")
    }
    guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue(), let event = device.makeEvent() else { fatalError("no Metal device") }
    var frame: UInt64 = 0
    for scene in ParityScene.all where CommandLine.arguments.count < 3 || CommandLine.arguments[2...].contains(scene.name) {
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba16Float, width: scene.width, height: scene.height, mipmapped: false)
        descriptor.usage = [.renderTarget, .shaderRead]
        descriptor.storageMode = .shared
        guard let texture = device.makeTexture(descriptor: descriptor) else { fatalError("no texture") }
        let renderer = try RealityRenderer()
        try scene.build(renderer)
        var target = RealityRenderer.CameraOutput.Descriptor.singleProjection(colorTexture: texture)
        target.viewports = [scene.viewport]
        let output = try RealityRenderer.CameraOutput(target)
        var last: [Float16] = []
        // A material's pipeline is built beside the first frames, which are
        // drawn without it: until nothing has changed for a while.
        var still = 0, change = scene.change
        while still < 40 || change != nil {
            if still >= 40, let now = change {
                try now(renderer)
                change = nil
                still = 0
            }
            frame += 1
            try renderer.updateAndRender(deltaTime: 1 / 60, cameraOutput: output, actionsAfterRender: [.signal(event, value: frame)])
            guard let buffer = queue.makeCommandBuffer() else { fatalError("no command buffer") }
            buffer.encodeWaitForEvent(event, value: frame)
            buffer.commit()
            buffer.waitUntilCompleted()
            var values = [Float16](repeating: 0, count: scene.width * scene.height * 4)
            texture.getBytes(&values, bytesPerRow: scene.width * 8, from: MTLRegionMake2D(0, 0, scene.width, scene.height), mipmapLevel: 0)
            still = values == last ? still + 1 : 0
            last = values
        }
        try Picture(width: scene.width, height: scene.height, values: last.map { Float($0) }).write(to: folder.appendingPathComponent("\(scene.name).picture"))
        print("drew \(scene.name)")
    }
}

// Some shapes are only made without blocking.
let picked = CommandLine.arguments.count < 3 ? try await Picking.measure() : [:]
try run(picked: picked)
