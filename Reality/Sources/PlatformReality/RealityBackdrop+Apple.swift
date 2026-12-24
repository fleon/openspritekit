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

    /// Told, for each picture drawn, how long after the last one it came: what
    /// the picture's own scale is to be chosen by
    /// (`RenderScaleController.pictureWasDrawn`), as the `SKView` in front
    /// doesn't wait for it.
    public var onFrame: ((TimeInterval) -> Void)?

    /// A new one each time it is shown: a layer that has been drawn in keeps
    /// some of what it drew.
    private var picture = PictureView()
    private weak var view: SKView?
    private var link: CADisplayLink?
    private var last: CFTimeInterval?
    /// The time the renderer hasn't been told of yet.
    private var owed: TimeInterval = 0
    private var isOwed = false
    private var wasPaused = false
    /// What it can draw into, that no frame under way has.
    private var idle: [Output] = []
    private var framesUnderWay = 0
    /// How often it has been hidden: what was under way then is no longer its.
    private var life = 0
    private var said: Set<String> = []
    /// How many pictures it has asked for, and who waits for one after which.
    private var asked = 0
    private var waiting: [(after: Int, one: CheckedContinuation<Void, Never>)] = []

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

    /// Waits until a picture of everything as it is now is on the screen: the
    /// first of a scene can take seconds, while its shaders are built. Returns
    /// too when this one hides or gives way to another, and when there is
    /// nothing to be seen: no camera, or no way to draw. While the view is
    /// paused, it waits.
    public func shown() async {
        guard view != nil else { return }
        await withCheckedContinuation { waiting.append((asked, $0)) }
    }

    /// Frees what it draws into.
    public func hide() {
        tellWaiting()
        link?.invalidate()
        link = nil
        last = nil
        owed = 0
        isOwed = false
        wasPaused = false
        idle = []
        framesUnderWay = 0
        life += 1
        picture.removeFromSuperview()
        picture = PictureView()
        guard let view else { return }
        Self.shown.removeObject(forKey: view)
        view.allowsTransparency = false
        self.view = nil
    }

    /// Right behind the view, wherever it has got to, under way there too. A
    /// controller's own view has none above it until it is in a window.
    private func place() {
        guard let view, let parent = view.superview else { return picture.removeFromSuperview() }
        UIView.performWithoutAnimation {
            if picture.superview !== parent || (parent.subviews.firstIndex(of: picture) ?? 0) > (parent.subviews.firstIndex(of: view) ?? 0) {
                parent.insertSubview(picture, belowSubview: view)
            }
            let from = view.layer.presentation() ?? view.layer, to = picture.layer
            if to.bounds.size != from.bounds.size { to.bounds.size = from.bounds.size }
            if to.anchorPoint != from.anchorPoint { to.anchorPoint = from.anchorPoint }
            if to.position != from.position { to.position = from.position }
            if !CATransform3DEqualToTransform(to.transform, from.transform) { to.transform = from.transform }
            if to.opacity != from.opacity { to.opacity = from.opacity }
            if picture.isHidden != view.isHidden { picture.isHidden = view.isHidden }
        }
    }

    @objc private func tick(_ link: CADisplayLink) {
        guard let view else { return hide() }
        place()
        guard let window = view.window, !view.isHidden else { return last = nil }
        let rate = Float(max(view.preferredFramesPerSecond, 1))
        if link.preferredFrameRateRange.preferred != rate { link.preferredFrameRateRange = CAFrameRateRange(minimum: min(rate, 30), maximum: rate, preferred: rate) }
        // The frame the view pauses in is still to come here.
        if view.isPaused, wasPaused {
            last = nil
        } else {
            // A stop, as for a debugger, isn't made up for.
            if let last { owed += min(max(link.targetTimestamp - last, 0), 0.25) }
            last = link.targetTimestamp
            isOwed = true
        }
        wasPaused = view.isPaused
        // Of the size it comes to, not of each on the way there.
        let density = window.screen.nativeScale
        let screen = CGSize(width: (view.bounds.width * density).rounded(), height: (view.bounds.height * density).rounded())
        guard screen.width >= 1, screen.height >= 1 else { return }
        if picture.metal.drawableSize != screen {
            picture.metal.contentsScale = density
            picture.metal.drawableSize = screen
            isOwed = true
        }
        // The GPU is behind: a later frame makes up for this one.
        guard isOwed, framesUnderWay < Self.mostUnderWay else { return }
        let elapsed = owed
        owed = 0
        isOwed = false
        do {
            if try !draw(elapsed, over: screen) {
                tellWaiting()
            } else if elapsed > 0 {
                onFrame?(elapsed)
            }
        } catch {
            tellWaiting()
            say(error)
        }
    }

    /// One that the GPU draws, and one that is made ready.
    private static let mostUnderWay = 2

    /// False with nothing to see it by, which leaves the picture as it is.
    private func draw(_ elapsed: TimeInterval, over screen: CGSize) throws -> Bool {
        let painter = try Painter.shared.get()
        // By none, Apple's never says that it is done. By one that is disabled
        // or elsewhere it does, and has drawn nothing.
        guard let camera = renderer.activeCamera, camera.isCamera, camera.isEnabledInHierarchy, let scene = camera.scene, scene === renderer.entities.first?.scene else {
            try renderer.update(elapsed)
            return false
        }
        if picture.metal.device == nil { picture.metal.device = painter.device }
        let scale = min(max(renderScale, 0.25), 1)
        let output = try output(painter.device, width: max(Int(screen.width * scale), 1), height: max(Int(screen.height * scale), 1))
        let values = (0..<RealityPostEffect.valueCount).map { index in postEffect.map { $0.values.indices.contains(index) ? $0.values[index] : .zero } ?? .zero }
        let showing = Showing(texture: output.texture, layer: picture.metal, queue: painter.queue, pipeline: postEffect?.pipeline ?? painter.plain, values: values)
        asked += 1
        // Shown once it is there, by whoever says so, and not by an event the
        // GPU waits for: one that never came would hold all it does.
        try renderer.updateAndRender(deltaTime: elapsed, cameraOutput: output.camera, onComplete: { [weak self, life, asked] _ in
            showing.go { error in
                DispatchQueue.main.async { self?.isDone(output, asked, life, error) }
            }
        })
        framesUnderWay += 1
        return true
    }

    private func isDone(_ output: Output, _ number: Int, _ life: Int, _ error: (any Error)?) {
        if let error { say(error) }
        guard life == self.life else { return }
        framesUnderWay -= 1
        idle.append(output)
        tellWaiting(before: number)
    }

    /// Those that asked before a picture was asked for, or all.
    private func tellWaiting(before number: Int = .max) {
        let seen = waiting.filter { $0.after < number }
        waiting.removeAll { $0.after < number }
        for (_, one) in seen { one.resume() }
    }

    private func say(_ error: any Error) {
        if said.insert("\(error)").inserted { print("RealityKit: \(error)") }
    }

    private func output(_ device: any MTLDevice, width: Int, height: Int) throws -> Output {
        idle.removeAll { $0.texture.width != width || $0.texture.height != height }
        if let output = idle.popLast() { return output }
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba16Float, width: width, height: height, mipmapped: false)
        descriptor.usage = [.renderTarget, .shaderRead]
        descriptor.storageMode = .private
        guard let texture = device.makeTexture(descriptor: descriptor) else { throw RealityBackdropError("no texture to draw into") }
        return Output(texture: texture, camera: try .init(.singleProjection(colorTexture: texture)))
    }
}

/// One frame's own, until it is on the screen.
@available(iOS 18.0, tvOS 26.0, macCatalyst 18.0, *)
private struct Output: @unchecked Sendable {
    let texture: any MTLTexture
    let camera: RealityRenderer.CameraOutput
}

/// Puts one frame's picture on the screen.
private nonisolated struct Showing: @unchecked Sendable {
    let texture: any MTLTexture
    let layer: CAMetalLayer
    let queue: any MTLCommandQueue
    let pipeline: any MTLRenderPipelineState
    let values: [SIMD4<Float>]

    /// The screen can keep one waiting for somewhere to draw.
    private static let line = DispatchQueue(label: "RealityBackdrop", qos: .userInteractive)

    func go(_ done: @escaping @Sendable ((any Error)?) -> Void) {
        Self.line.async {
            guard let drawable = layer.nextDrawable(), let buffer = queue.makeCommandBuffer() else { return done(RealityBackdropError("a frame had nowhere on the screen to go")) }
            let pass = MTLRenderPassDescriptor()
            pass.colorAttachments[0].texture = drawable.texture
            pass.colorAttachments[0].loadAction = .dontCare
            pass.colorAttachments[0].storeAction = .store
            if let encoder = buffer.makeRenderCommandEncoder(descriptor: pass) {
                encoder.setRenderPipelineState(pipeline)
                encoder.setFragmentTexture(texture, index: 0)
                encoder.setFragmentBytes(values, length: values.count * MemoryLayout<SIMD4<Float>>.stride, index: 0)
                encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
                encoder.endEncoding()
            }
            buffer.addCompletedHandler { done($0.error) }
            buffer.present(drawable)
            buffer.commit()
        }
    }
}

@available(iOS 18.0, tvOS 26.0, macCatalyst 18.0, *)
extension Entity {
    fileprivate var isCamera: Bool {
        components.has(PerspectiveCameraComponent.self) || components.has(OrthographicCameraComponent.self) || components.has(ProjectiveTransformCameraComponent.self)
    }
}

nonisolated struct RealityBackdropError: Error, CustomStringConvertible {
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
