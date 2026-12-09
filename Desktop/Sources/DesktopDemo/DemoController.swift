import DesktopShell
import Foundation
import GLESBackend
import PlatformServices
import ShellCore
import SpriteKitShim

/// A game with one scene and nothing else, for the desktop shell to draw.
final class DemoController: GameHost {
    let view: SKView
    var captureFrame: ((@escaping (RasterImage?) -> Void) -> Void)?

    init(view: SKView) {
        self.view = view
    }

    static func launch(link: URL?) {}
    static func useAudio(_ backend: AudioBackend) {}
    static func sceneSize(for size: CGSize) -> CGSize { size }
    static var fixedFrameStep: TimeInterval? { nil }
    static var holdsFrameClock: Bool { false }
    static var displayChoices: (rate: Int, scales: [Double], governs: Bool, decided: Double?) { (60, [1], false, 1) }
    static var pinnedRenderScale: Double? { 1 }
    static func observeDisplayChoices(_ changed: @escaping @MainActor () -> Void) {}
    static func isMeasured(_ scene: SKScene?) -> Bool { false }
    static func setRunning(rate: Int, scale: Double) {}
    static func noteAutoChosen(rate: Int, scale: Double) {}

    func layout(size: CGSize, safeArea: UIEdgeInsets, orientation: UIInterfaceOrientation, idiom: UIUserInterfaceIdiom, maximumFramesPerSecond: Int) {
        if let scene = view.scene as? DemoScene, scene.size == size { return }
        let scene = DemoScene(size: size)
        scene.scaleMode = .aspectFill
        view.presentScene(scene)
        Log.info("demo: presented a \(Int(size.width))x\(Int(size.height)) pt scene")
    }

    func didAppear() {
        // `-Capture <file>`: the frame a moment after the scene shows, as a
        // PNG, then quit.
        guard let path = ShellArguments.value(after: "-Capture") else { return }
        view.scene?.run(.sequence([.wait(forDuration: 1.5), .run { [weak self] in self?.capture(to: path) }]))
    }

    private func capture(to path: String) {
        guard let captureFrame else {
            Log.error("demo: the renderer gave no way to capture a frame")
            Desktop.quit()
            return
        }
        captureFrame { image in
            if let image, let png = PNGEncoder.encode(image) {
                do {
                    try png.write(to: URL(fileURLWithPath: path))
                    Log.info("demo: saved the frame to \(path)")
                } catch {
                    Log.error("demo: couldn't write \(path): \(error)")
                }
            } else {
                Log.error("demo: the frame came back empty")
            }
            Desktop.quit()
        }
    }

    func handleBack() -> Bool {
        Desktop.quit()
        return true
    }

    func handleKey(_ key: UIKeyboardHIDUsage, modifiers: UIKeyModifierFlags) -> Bool { false }
    func open(_ url: URL) {}
    var debugSummary: String { "demo" }
}
