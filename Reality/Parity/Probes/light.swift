// Measures Apple's light and its tone curve (Docs/RealityKit.md, "Light"):
//
//   xcrun swiftc -O -parse-as-library light.swift -o light && ./light <folder>
//
// writes a picture of 256 × 256 floats for each look (`<n>.bin`, listed with
// their settings in `index.txt`) and the tone curve (`tone.txt`), which
// tables.py makes Sources/RealityGLES/LightTables.swift's numbers from.
import AppKit
import Metal
import RealityKit

@main struct Probe {
    static let device = MTLCreateSystemDefaultDevice()!
    static let queue = device.makeCommandQueue()!
    static let side = 256

    @MainActor static func main() throws {
        let folder = URL(fileURLWithPath: CommandLine.arguments[1])
        let shaders = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("light.metal")
        let library = try device.makeLibrary(source: whole(shaders), options: nil)
        let renderer = try RealityRenderer()
        renderer.cameraSettings.isToneMappingEnabled = false
        renderer.cameraSettings.antialiasing = .none
        // Far off, so that the direction to the eye is one and the same.
        let camera = Entity(), sun = Entity()
        var lens = OrthographicCameraComponent()
        lens.near = 1
        lens.far = 3000
        camera.components.set(lens)
        camera.look(at: .zero, from: [0, 2000, 0], upVector: [0, 0, -1], relativeTo: nil)
        let plane = ModelEntity(mesh: .generatePlane(width: 2, depth: 2))
        renderer.entities.append(contentsOf: [camera, sun, plane])
        renderer.activeCamera = camera

        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba16Float, width: side, height: side, mipmapped: false)
        descriptor.usage = [.renderTarget, .shaderRead]
        descriptor.storageMode = .shared
        let texture = device.makeTexture(descriptor: descriptor)!, event = device.makeEvent()!
        let output = try RealityRenderer.CameraOutput(.singleProjection(colorTexture: texture))
        var frame: UInt64 = 0
        func draw() throws -> [Float16] {
            // A material's shader is built beside the first frames.
            for _ in 0..<(frame == 0 ? 40 : 3) {
                frame += 1
                try renderer.updateAndRender(deltaTime: 1 / 60, cameraOutput: output, actionsAfterRender: [.signal(event, value: frame)])
                let buffer = queue.makeCommandBuffer()!
                buffer.encodeWaitForEvent(event, value: frame)
                buffer.commit()
                buffer.waitUntilCompleted()
            }
            var values = [Float16](repeating: 0, count: side * side * 4)
            texture.getBytes(&values, bytesPerRow: side * 8, from: MTLRegionMake2D(0, 0, side, side), mipmapLevel: 0)
            return values
        }

        var index = ""
        func look(base: Float, tilt: Float, roughness: Float, metallic: Float, specular: Float) throws {
            var material = try CustomMaterial(surfaceShader: .init(named: "sweep", in: library), lightingModel: .lit)
            material.custom.value = [roughness, metallic, specular, 0]
            material.custom.texture = .init(try flat(base))
            plane.model?.materials = [material]
            // 683 lux, which Apple's renderer makes 1 of.
            sun.components.set(DirectionalLightComponent(color: .white, intensity: 683))
            let angle = tilt * .pi / 180
            sun.look(at: .zero, from: [sin(angle), cos(angle), 0], upVector: [0, 0, -1], relativeTo: nil)
            let picture = try draw()
            let red = stride(from: 0, to: picture.count, by: 4).map { Float(picture[$0]) }
            try red.withUnsafeBytes { try Data($0).write(to: folder.appendingPathComponent("\(index.split(separator: "\n").count).bin")) }
            index += "\(base) \(tilt) \(roughness) \(metallic) \(specular)\n"
        }
        for tilt in [Float(0), 45, 75] {
            for step in 1...20 { try look(base: 1, tilt: tilt, roughness: Float(step) / 20, metallic: 1, specular: 0.5) }
            for roughness in [Float(0.1), 0.3, 0.5, 0.7, 0.85, 1] {
                for base in [Float(0), 0.5, 1] {
                    for specular in [Float(0), 0.5, 1] { try look(base: base, tilt: tilt, roughness: roughness, metallic: 0, specular: specular) }
                    for metallic in [Float(0.25), 0.5, 0.75] { try look(base: base, tilt: tilt, roughness: roughness, metallic: metallic, specular: 0.5) }
                }
                for base in [Float(0.04), 0.2, 0.5, 0.8] { try look(base: base, tilt: tilt, roughness: roughness, metallic: 1, specular: 0.5) }
            }
        }
        try index.write(to: folder.appendingPathComponent("index.txt"), atomically: true, encoding: .utf8)

        renderer.cameraSettings.isToneMappingEnabled = true
        var tone = "", glow = try CustomMaterial(surfaceShader: .init(named: "glow", in: library), lightingModel: .lit)
        frame = 0
        for step in 0...160 {
            // From 2⁻¹¹ to 2⁷.
            let light = exp2(-11 + Float(step) / 160 * 18)
            glow.custom.value = [light, light, light, 0]
            plane.model?.materials = [glow]
            tone += "\(light) \(try draw()[(side / 2 * side + side / 2) * 4])\n"
        }
        try tone.write(to: folder.appendingPathComponent("tone.txt"), atomically: true, encoding: .utf8)
    }

    /// A shader with RealityKit's headers written into it: they are in the
    /// SDK only, where a source compiled as the program runs doesn't look.
    static func whole(_ file: URL) throws -> String {
        let xcrun = Process(), pipe = Pipe()
        xcrun.executableURL = URL(fileURLWithPath: "/usr/bin/xcrun")
        xcrun.arguments = ["--sdk", "macosx", "--show-sdk-path"]
        xcrun.standardOutput = pipe
        try xcrun.run()
        let sdk = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        let headers = URL(fileURLWithPath: sdk + "/System/Library/Frameworks/RealityKit.framework/Headers")
        var seen: Set<Substring> = []
        func lines(of file: URL) throws -> [Substring] {
            try String(contentsOf: file, encoding: .utf8).split(separator: "\n", omittingEmptySubsequences: false).flatMap { line in
                guard let name = line.firstMatch(of: #/^\s*#\s*(?:include|import)\s*<RealityKit/(.+?)>/#)?.1 else { return [line] }
                return seen.insert(name).inserted ? try lines(of: headers.appendingPathComponent(String(name))) : []
            }
        }
        return try lines(of: file).joined(separator: "\n")
    }

    /// One texel of a value.
    @MainActor static func flat(_ value: Float) throws -> TextureResource {
        let texture = try LowLevelTexture(descriptor: .init(pixelFormat: .rgba32Float, width: 1, height: 1, textureUsage: .shaderRead))
        let buffer = queue.makeCommandBuffer()!, bytes = device.makeBuffer(length: 16, options: .storageModeShared)!
        bytes.contents().storeBytes(of: SIMD4(repeating: value), as: SIMD4<Float>.self)
        let copy = buffer.makeBlitCommandEncoder()!
        copy.copy(from: bytes, sourceOffset: 0, sourceBytesPerRow: 16, sourceBytesPerImage: 16, sourceSize: .init(width: 1, height: 1, depth: 1), to: texture.replace(using: buffer), destinationSlice: 0, destinationLevel: 0, destinationOrigin: .init())
        copy.endEncoding()
        buffer.commit()
        return try TextureResource(from: texture)
    }
}
