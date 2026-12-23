import CRealityGL
import Foundation
import RealityGLES
import RealityKitShim

/// The port's side: draws the scenes, on a Mac through ANGLE.
@MainActor struct Port {
    let renderer = RealityGLRenderer()

    #if os(macOS)
    /// The folder of an ANGLE for a Mac: the caller's, the one
    /// `Reality/Scripts/angle.sh` fetches, or the Android emulator's.
    static var angle: String? {
        if let named = ProcessInfo.processInfo.environment["ANGLE_DIR"] { return named }
        let fetched = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../../Vendor/angle").standardized.path
        let emulator = FileManager.default.homeDirectoryForCurrentUser.path + "/Library/Android/sdk/emulator/lib64/gles_angle"
        return [fetched, emulator].first { FileManager.default.fileExists(atPath: $0 + "/libGLESv2.dylib") }
    }

    /// Nil on a machine with no ANGLE.
    init?() {
        guard let folder = Self.angle else { return nil }
        if let problem = reality_gl_open(folder) {
            print("ANGLE: \(String(cString: problem))")
            return nil
        }
        start()
    }
    #else
    init?() {
        #if os(Android)
        if let problem = reality_gl_open_headless() {
            print("GLES: \(String(cString: problem))")
            return nil
        }
        start()
        #else
        return nil
        #endif
    }
    #endif

    private func start() {
        renderer.register()
        MetalExecution.executor = Device.shared
    }

    /// There is a device while something draws for it.
    private final class Device: MetalCommandExecutor {
        nonisolated(unsafe) static let shared = Device()
        func enqueue(_ commandBuffer: RuntimeCommandBuffer) { commandBuffer.complete() }
    }

    func texture(width: Int, height: Int) throws -> RuntimeTexture {
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba16Float, width: width, height: height, mipmapped: false)
        descriptor.usage = [.renderTarget, .shaderRead]
        guard let texture = MTLCreateSystemDefaultDevice()?.makeTexture(descriptor: descriptor) as? RuntimeTexture else { throw RealityRendererError("no texture") }
        return texture
    }

    func draw(_ scene: ParityScene) throws -> Picture {
        let texture = try texture(width: scene.width, height: scene.height)
        let reality = try RealityRenderer()
        try scene.build(reality)
        var target = RealityRenderer.CameraOutput.Descriptor.singleProjection(colorTexture: texture)
        target.viewports = [scene.viewport]
        try reality.updateAndRender(deltaTime: 1 / 60, cameraOutput: .init(target))
        if let change = scene.change {
            try change(reality)
            try reality.updateAndRender(deltaTime: 1 / 60, cameraOutput: .init(target))
        }
        return Picture(width: scene.width, height: scene.height, values: try renderer.read(texture))
    }
}
