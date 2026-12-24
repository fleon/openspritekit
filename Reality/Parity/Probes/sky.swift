// Measures how Apple's lights a surface by an environment (Docs/RealityKit.md,
// "Light from an environment"):
//
//   xcrun swiftc -O -parse-as-library sky.swift -o sky && ./sky > sky.txt
//
// writes a line for each angle to the eye and look, of 210 roughnesses from 0
// to 1, under one that is white all round for mirrors only or for what falls on
// a surface only. sky.py makes Sources/RealityGLES/LightTables.swift's numbers
// from them.
import AppKit
import Metal
import RealityKit

@main struct Probe {
    static let device = MTLCreateSystemDefaultDevice()!
    static let queue = device.makeCommandQueue()!
    static let side = 210

    /// One normal, leaning as far as `look.x` says, and every roughness.
    static let shader = """
    #include <metal_stdlib>
    #include <RealityKit/RealityKit.h>
    using namespace metal;
    [[visible]] void table(realitykit::surface_parameters params) {
        float4 look = params.uniforms().custom_parameter();
        auto surface = params.surface();
        surface.set_normal(float3(sqrt(1 - look.x * look.x), 0, look.x));
        surface.set_base_color(half3(look.w));
        surface.set_roughness(params.geometry().uv0().x);
        surface.set_metallic(look.y);
        surface.set_specular(look.z);
    }
    """

    @MainActor static func main() throws {
        let library = try device.makeLibrary(source: whole(shader), options: nil), renderer = try RealityRenderer()
        renderer.cameraSettings.isToneMappingEnabled = false
        renderer.cameraSettings.antialiasing = .none
        // Far off, so that the direction to the eye is one and the same.
        let camera = Entity(), plane = ModelEntity(mesh: .generatePlane(width: 2, depth: 2))
        var lens = OrthographicCameraComponent()
        lens.near = 1
        lens.far = 3000
        camera.components.set(lens)
        camera.look(at: .zero, from: [0, 2000, 0], upVector: [0, 0, -1], relativeTo: nil)
        renderer.entities.append(contentsOf: [camera, plane])
        renderer.activeCamera = camera

        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba16Float, width: side, height: side, mipmapped: false)
        descriptor.usage = [.renderTarget, .shaderRead]
        descriptor.storageMode = .shared
        let texture = device.makeTexture(descriptor: descriptor)!, event = device.makeEvent()!
        let output = try RealityRenderer.CameraOutput(.singleProjection(colorTexture: texture))
        var frame: UInt64 = 0
        let black = try cube(0), white = try cube(1)
        let mirrored = try EnvironmentResource(skybox: nil, specular: white, diffuse: black), fallen = try EnvironmentResource(skybox: nil, specular: black, diffuse: white)
        let looks: [(EnvironmentResource, base: Float, metallic: Float, specular: Float)] = [(mirrored, 1, 1, 0.5), (mirrored, 0, 0, 0.5), (fallen, 1, 1, 0.5), (fallen, 1, 0, 0), (fallen, 0.5, 0, 0)]
        for column in 0..<32 {
            for (index, look) in looks.enumerated() {
                let cosine = (Float(column) + 0.5) / 32
                renderer.lighting.resource = look.0
                var material = try CustomMaterial(surfaceShader: .init(named: "table", in: library), lightingModel: .lit)
                material.custom.value = [cosine, look.metallic, look.specular, look.base]
                plane.model?.materials = [material]
                // A material's shader is built beside the first frames.
                for _ in 0..<(frame == 0 ? 40 : 4) {
                    frame += 1
                    try renderer.updateAndRender(deltaTime: 1 / 60, cameraOutput: output, actionsAfterRender: [.signal(event, value: frame)])
                    let buffer = queue.makeCommandBuffer()!
                    buffer.encodeWaitForEvent(event, value: frame)
                    buffer.commit()
                    buffer.waitUntilCompleted()
                }
                var values = [Float16](repeating: 0, count: side * 4)
                texture.getBytes(&values, bytesPerRow: side * 8, from: MTLRegionMake2D(0, side / 2, side, 1), mipmapLevel: 0)
                print(column, index, stride(from: 0, to: values.count, by: 4).map { "\(values[$0])" }.joined(separator: " "))
            }
        }
    }

    /// A shader with RealityKit's headers written into it: they are in the
    /// SDK only, where a source compiled as the program runs doesn't look.
    static func whole(_ source: String) throws -> String {
        let xcrun = Process(), pipe = Pipe()
        xcrun.executableURL = URL(fileURLWithPath: "/usr/bin/xcrun")
        xcrun.arguments = ["--sdk", "macosx", "--show-sdk-path"]
        xcrun.standardOutput = pipe
        try xcrun.run()
        let sdk = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        let headers = URL(fileURLWithPath: sdk + "/System/Library/Frameworks/RealityKit.framework/Headers")
        var seen: Set<Substring> = []
        func lines(of source: String) throws -> [Substring] {
            try source.split(separator: "\n", omittingEmptySubsequences: false).flatMap { line in
                guard let name = line.firstMatch(of: #/^\s*#\s*(?:include|import)\s*<RealityKit/(.+?)>/#)?.1 else { return [line] }
                return seen.insert(name).inserted ? try lines(of: String(contentsOf: headers.appendingPathComponent(String(name)), encoding: .utf8)) : []
            }
        }
        return try lines(of: source).joined(separator: "\n")
    }

    /// One value all round.
    @MainActor static func cube(_ value: Float16) throws -> TextureResource {
        var descriptor = LowLevelTexture.Descriptor(pixelFormat: .rgba16Float, width: 1, height: 1, textureUsage: .shaderRead)
        descriptor.textureType = .typeCube
        let texture = try LowLevelTexture(descriptor: descriptor)
        let buffer = queue.makeCommandBuffer()!, bytes = device.makeBuffer(length: 8, options: .storageModeShared)!
        bytes.contents().storeBytes(of: SIMD4(value, value, value, 1), as: SIMD4<Float16>.self)
        let copy = buffer.makeBlitCommandEncoder()!, target = texture.replace(using: buffer)
        for face in 0..<6 {
            copy.copy(from: bytes, sourceOffset: 0, sourceBytesPerRow: 8, sourceBytesPerImage: 8, sourceSize: .init(width: 1, height: 1, depth: 1), to: target, destinationSlice: face, destinationLevel: 0, destinationOrigin: .init())
        }
        copy.endEncoding()
        buffer.commit()
        return try TextureResource(from: texture)
    }
}
