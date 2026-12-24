#if !SPRITEKIT_SHIM
import Metal
import QuartzCore
@_exported import RealityKitShim
import SpriteKitShim

/// A `RealityRenderer`'s picture behind an `SKView`'s scene.
///
/// Its own view stands behind the `SKView`, follows where that is and how fast
/// it draws, and holds still while it is paused. The scene has to have a clear
/// `backgroundColor`.
@available(iOS 18.0, tvOS 26.0, macCatalyst 18.0, *)
public final class RealityBackdrop {
    public let renderer: RealityRenderer
    /// Nil shows the picture as it is, in sRGB.
    public var postEffect: RealityPostEffect?
    /// The share of the screen's pixels the picture has each way. It is
    /// stretched over all of them, and the scene in front keeps its own.
    public var renderScale: Double = 1
    /// Apple's renderer sees to it itself, whatever this says.
    public static var drawsDepthFirst = false

    private let picture = PictureView()
    private weak var view: SKView?
    private var link: CADisplayLink?
    private var last: CFTimeInterval?
    private var wasPaused = false
    private var output: (texture: any MTLTexture, camera: RealityRenderer.CameraOutput)?
    /// Reached by each step of a frame on the GPU, one after another.
    private var event: (any MTLEvent)?
    private var step: UInt64 = 0
    private var framesUnderWay = 0
    private var hasFailed = false

    public init(_ renderer: RealityRenderer) { self.renderer = renderer }

    /// The view keeps it until this one hides, or the view goes. One view has
    /// one at a time.
    public func show(behind view: SKView) {
        guard self.view !== view || link == nil else { return }
        hide()
        if let shown = Self.shown.object(forKey: view) { shown.hide() }
        Self.shown.setObject(self, forKey: view)
        self.view = view
        view.allowsTransparency = true
        view.isOpaque = false
        view.backgroundColor = .clear
        let link = CADisplayLink(target: self, selector: #selector(tick))
        link.add(to: .main, forMode: .common)
        self.link = link
        place()
    }

    private static let shown = NSMapTable<SKView, RealityBackdrop>.weakToWeakObjects()

    /// Frees what it draws into.
    public func hide() {
        link?.invalidate()
        link = nil
        last = nil
        output = nil
        picture.removeFromSuperview()
        guard let view else { return }
        Self.shown.removeObject(forKey: view)
        view.allowsTransparency = false
        self.view = nil
    }

    /// Right behind the view, wherever it has got to. A controller's own view
    /// has none above it until it is in a window.
    private func place() {
        guard let view, let parent = view.superview else { return picture.removeFromSuperview() }
        if picture.superview !== parent || (parent.subviews.firstIndex(of: picture) ?? 0) > (parent.subviews.firstIndex(of: view) ?? 0) {
            parent.insertSubview(picture, belowSubview: view)
        }
        if picture.bounds.size != view.bounds.size { picture.bounds.size = view.bounds.size }
        if picture.center != view.center { picture.center = view.center }
        if picture.transform != view.transform { picture.transform = view.transform }
        if picture.isHidden != view.isHidden { picture.isHidden = view.isHidden }
    }

    @objc private func tick(_ link: CADisplayLink) {
        guard let view else { return hide() }
        place()
        guard let window = view.window, !view.isHidden else { return last = nil }
        // The frame the view pauses in is still to come here.
        let isHeld = view.isPaused && wasPaused
        defer { wasPaused = view.isPaused }
        guard !isHeld else { return last = nil }
        let rate = Float(max(view.preferredFramesPerSecond, 1))
        if link.preferredFrameRateRange.preferred != rate { link.preferredFrameRateRange = CAFrameRateRange(minimum: min(rate, 30), maximum: rate, preferred: rate) }
        // The GPU is behind: the next frame makes up for this one.
        guard framesUnderWay < Self.mostUnderWay else { return }
        // A stop, as for a debugger, isn't made up for.
        let elapsed = last.map { min(max(link.targetTimestamp - $0, 0), 0.25) } ?? 0
        last = link.targetTimestamp
        do {
            try draw(elapsed, density: window.screen.nativeScale)
        } catch {
            guard !hasFailed else { return }
            hasFailed = true
            print("RealityKit: \(error)")
        }
    }

    private static let mostUnderWay = 3

    private func draw(_ elapsed: TimeInterval, density: CGFloat) throws {
        let painter = try Painter.shared.get()
        guard let event = event ?? painter.device.makeEvent() else { throw RealityBackdropError("no Metal event") }
        self.event = event
        let screen = CGSize(width: (picture.bounds.width * density).rounded(), height: (picture.bounds.height * density).rounded())
        guard screen.width >= 1, screen.height >= 1 else { return }
        if picture.metal.drawableSize != screen {
            picture.metal.contentsScale = density
            picture.metal.drawableSize = screen
        }
        let scale = min(max(renderScale, 0.25), 1)
        let output = try output(painter.device, width: max(Int(screen.width * scale), 1), height: max(Int(screen.height * scale), 1))
        // Not over the last picture before it has been shown.
        try renderer.updateAndRender(
            deltaTime: elapsed, cameraOutput: output.camera, actionsBeforeRender: step > 0 ? [.wait(for: event, value: step)] : [], actionsAfterRender: [.signal(event, value: step + 1)]
        )
        step += 1
        guard let drawable = picture.metal.nextDrawable(), let buffer = painter.queue.makeCommandBuffer() else { return }
        buffer.encodeWaitForEvent(event, value: step)
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = drawable.texture
        pass.colorAttachments[0].loadAction = .dontCare
        pass.colorAttachments[0].storeAction = .store
        if let encoder = buffer.makeRenderCommandEncoder(descriptor: pass) {
            encoder.setRenderPipelineState(postEffect?.pipeline ?? painter.plain)
            encoder.setFragmentTexture(output.texture, index: 0)
            let values = (0..<RealityPostEffect.valueCount).map { index in postEffect.map { $0.values.indices.contains(index) ? $0.values[index] : .zero } ?? .zero }
            encoder.setFragmentBytes(values, length: values.count * MemoryLayout<SIMD4<Float>>.stride, index: 0)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            encoder.endEncoding()
        }
        step += 1
        buffer.encodeSignalEvent(event, value: step)
        framesUnderWay += 1
        buffer.addCompletedHandler { [weak self] _ in
            DispatchQueue.main.async { self?.framesUnderWay -= 1 }
        }
        buffer.present(drawable)
        buffer.commit()
    }

    private func output(_ device: any MTLDevice, width: Int, height: Int) throws -> (texture: any MTLTexture, camera: RealityRenderer.CameraOutput) {
        if let output, output.texture.width == width, output.texture.height == height { return output }
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba16Float, width: width, height: height, mipmapped: false)
        descriptor.usage = [.renderTarget, .shaderRead]
        descriptor.storageMode = .private
        guard let texture = device.makeTexture(descriptor: descriptor) else { throw RealityBackdropError("no texture to draw into") }
        let made = (texture, try RealityRenderer.CameraOutput(.singleProjection(colorTexture: texture)))
        output = made
        return made
    }
}

struct RealityBackdropError: Error, CustomStringConvertible {
    let description: String
    init(_ description: String) { self.description = description }
}

/// Where the picture is shown.
private final class PictureView: UIView {
    let metal = CAMetalLayer()

    init() {
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        backgroundColor = .black
        metal.pixelFormat = Painter.format
        // What the shaders hand it is sRGB already.
        metal.colorspace = CGColorSpace(name: CGColorSpace.sRGB)
        layer.addSublayer(metal)
    }

    required init?(coder: NSCoder) { nil }

    override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        metal.frame = bounds
        CATransaction.commit()
    }
}
#endif
