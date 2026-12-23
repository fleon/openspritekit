#if SPRITEKIT_SHIM
import CRealityGL
import Foundation
import RealityKitShim
import SpriteKitShim

/// A `RealityRenderer`'s picture behind an `SKView`'s scene, in the shell's own
/// context: set it as the view's `backdrop`.
///
/// Each frame is drawn at the size the render scale asks for, with half-float
/// colour where the GPU draws into that, and stretched over the screen as sRGB.
public final class RealityBackdrop: SKViewBackdrop {
    public let renderer: RealityRenderer
    private let gl: RealityGLRenderer
    private var texture: RuntimeTexture?
    /// Whether what went wrong has been said.
    private var hasFailed = false

    /// `gl` draws every `RealityRenderer`, this one or another.
    public init(_ renderer: RealityRenderer, gl: RealityGLRenderer) {
        self.renderer = renderer
        self.gl = gl
        gl.register()
    }

    public func render(width: Int, height: Int, elapsed: TimeInterval) {
        do {
            let output = try output(width: width, height: height)
            try renderer.updateAndRender(deltaTime: elapsed, cameraOutput: .init(.singleProjection(colorTexture: output)))
        } catch {
            guard !hasFailed else { return }
            hasFailed = true
            print("RealityKit: \(error)")
        }
    }

    public func present() {
        guard let texture else { return }
        gl.present(texture)
    }

    public func contextWillGo() { gl.contextLost() }

    private func output(width: Int, height: Int) throws -> RuntimeTexture {
        if let texture, texture.width == width, texture.height == height { return texture }
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba16Float, width: width, height: height, mipmapped: false)
        descriptor.usage = [.renderTarget, .shaderRead]
        guard let made = MTLCreateSystemDefaultDevice()?.makeTexture(descriptor: descriptor) as? RuntimeTexture else { throw RealityRendererError("no texture to draw into") }
        texture = made
        return made
    }
}
#endif
