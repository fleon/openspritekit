#if SPRITEKIT_SHIM
import CRealityGL
import Foundation
import RealityKitShim
import SpriteKitShim

/// A `RealityRenderer`'s picture behind an `SKView`'s scene, in the shell's own
/// context: set it as the view's `backdrop`.
///
/// Each frame is drawn at the size the render scale asks for, with half-float
/// colour where the GPU draws into that, and stretched over the screen as sRGB
/// or through the game's own `postEffect`.
public final class RealityBackdrop: SKViewBackdrop {
    public let renderer: RealityRenderer
    public var postEffect: RealityPostEffect?
    /// Where `show(behind:)` put it.
    package weak var shownBehind: SKView?
    private let gl: RealityGLRenderer
    private var texture: RuntimeTexture?
    /// Whether what went wrong has been said.
    private var hasFailed = false
    /// The context in which the picture can't be put on the screen at all.
    private var unseenIn: Int?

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
        } catch { say(error) }
    }

    public func present() {
        guard let texture, unseenIn != GLObject.context else { return }
        do {
            try gl.present(texture, through: postEffect)
        } catch {
            unseenIn = GLObject.context
            say(error)
        }
    }

    private func say(_ error: any Error) {
        guard !hasFailed else { return }
        hasFailed = true
        print("RealityKit: \(error)")
    }

    public func wasTakenAway() {
        texture = nil
        gl.rest()
    }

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
