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
    /// The picture on the screen.
    private var texture: RuntimeTexture?
    /// What a picture of another size is to be drawn into.
    private var next: RuntimeTexture?
    /// What that picture was made for.
    private var shownEffect: RealityPostEffect?
    /// Whether the last picture stays while the programs of the next one are
    /// built beside the frames, as Apple's does: what is in front goes on. If
    /// not, a frame takes as long as they do.
    package var buildsBeside = false
    package private(set) var isHeld = false
    /// The time the renderer hasn't been told of yet.
    private var owed: TimeInterval = 0
    /// Who waits for a picture, and for the one that is drawn to be seen.
    private var waiting: [CheckedContinuation<Void, Never>] = []
    private var coming: [CheckedContinuation<Void, Never>] = []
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
        owed += elapsed
        // The time a frame that fails has still to tell the renderer of.
        var untold: TimeInterval?
        do {
            guard try !isHeld || gl.isReady() else { return }
            let output = try output(width: width, height: height)
            let effect = postEffect, time = owed
            (owed, untold) = (0, time)
            func draw() throws {
                untold = nil
                try renderer.updateAndRender(deltaTime: time, cameraOutput: .init(.singleProjection(colorTexture: output)))
            }
            // Frame by frame, as a film is made, each has its picture.
            if buildsBeside, MediaTime.fixedStep == nil {
                isHeld = try !gl.drawIfReady(into: output, through: effect, draw)
                guard !isHeld else { return }
                gl.buildAhead()
            } else {
                try draw()
            }
            (texture, next, shownEffect) = (output, nil, effect)
            (coming, waiting) = (coming + waiting, [])
        } catch {
            isHeld = false
            for one in waiting { one.resume() }
            waiting = []
            say(error)
            // What moves goes on, seen or not.
            if let untold { try? renderer.update(untold) }
        }
    }

    /// Waits until a picture of everything as it is now is on the screen: the
    /// first of a scene can take seconds, while its shaders are built. Returns
    /// too when this one hides or gives way to another, and when there is
    /// nothing to be seen: no camera, or no way to draw. While the view is
    /// paused, it waits.
    public func shown() async {
        guard let shownBehind, shownBehind.backdrop === self else { return }
        await withCheckedContinuation { waiting.append($0) }
    }

    public func present() {
        defer {
            for one in coming { one.resume() }
            coming = []
        }
        guard let texture, unseenIn != GLObject.context else { return }
        do {
            // Its values may be new ones, and it itself not be ready.
            let isShown = postEffect?.function == shownEffect?.function
            try gl.present(texture, through: isShown ? postEffect : shownEffect)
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
        (texture, next, isHeld, owed) = (nil, nil, false, 0)
        for one in coming + waiting { one.resume() }
        (coming, waiting) = ([], [])
        gl.rest()
    }

    private func output(width: Int, height: Int) throws -> RuntimeTexture {
        for texture in [texture, next].compactMap({ $0 }) where texture.width == width && texture.height == height { return texture }
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba16Float, width: width, height: height, mipmapped: false)
        descriptor.usage = [.renderTarget, .shaderRead]
        guard let made = MTLCreateSystemDefaultDevice()?.makeTexture(descriptor: descriptor) as? RuntimeTexture else { throw RealityRendererError("no texture to draw into") }
        next = made
        return made
    }
}
#endif
