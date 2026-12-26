import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import GLESBackend
import PlatformServices
import ShellCore
import SpriteKitShim

/// A game with one scene and nothing else, for a shell with no game of its
/// own to draw (`Desktop/`'s and `Web/`'s demos): each names the scene and
/// says how to end the run, and may bring a scene of its own.
public final class DemoController: GameHost {
    /// The scene's heading and the line under it, set by the demo's `main`
    /// before it starts the shell.
    nonisolated(unsafe) public static var title = "OpenSpriteKit"
    nonisolated(unsafe) public static var subtitle = ""
    /// Ends the run: after a capture, or on Back.
    nonisolated(unsafe) public static var quit: @MainActor () -> Void = {}
    /// The scene for a view this many points across.
    nonisolated(unsafe) public static var makeScene: @MainActor (SKView, CGSize) -> SKScene = { DemoScene(size: $1) }

    /// Whether all of the scene is there to be captured.
    nonisolated(unsafe) public static var isShown: @MainActor () -> Bool = { true }

    public let view: SKView
    public var captureFrame: ((@escaping (RasterImage?) -> Void) -> Void)?

    public init(view: SKView) {
        self.view = view
    }

    public static func launch(link: URL?) {}
    public static func useAudio(_ backend: AudioBackend) { audio = backend }
    private static var audio: AudioBackend?
    public static func sceneSize(for size: CGSize) -> CGSize { size }
    public static var fixedFrameStep: TimeInterval? { nil }
    public static var holdsFrameClock: Bool { false }
    public static var displayChoices: (rate: Int, scales: [Double], governs: Bool, decided: Double?) { (60, [1], false, 1) }
    public static var pinnedRenderScale: Double? { 1 }
    public static func observeDisplayChoices(_ changed: @escaping @MainActor () -> Void) {}
    public static func isMeasured(_ scene: SKScene?) -> Bool { false }
    public static func setRunning(rate: Int, scale: Double) {}
    public static func noteAutoChosen(rate: Int, scale: Double) {}

    public func layout(size: CGSize, safeArea: UIEdgeInsets, orientation: UIInterfaceOrientation, idiom: UIUserInterfaceIdiom, maximumFramesPerSecond: Int) {
        if let scene = view.scene, scene.size == size { return }
        let scene = Self.makeScene(view, size)
        scene.scaleMode = .aspectFill
        view.presentScene(scene)
        Log.info("demo: presented a \(Int(size.width))x\(Int(size.height)) pt scene")
    }

    public func didAppear() {
        // `-Music <track>`: a soundtrack from the shell's audio, as a game's.
        if let track = ShellArguments.value(after: "-Music") {
            Self.audio?.playMusic(track, loop: nil, volume: 1, over: 0)
        }
        // `-Fetch <url>`: a POST to a server and what it answered, in the
        // log, as a game that shares or downloads something.
        if let address = ShellArguments.value(after: "-Fetch"), let url = URL(string: address) {
            var request = URLRequest(url: url, timeoutInterval: 10)
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = Data(#"{"demo":true}"#.utf8)
            Task {
                do {
                    let (data, response) = try await URLSession.shared.data(for: request)
                    let status = (response as? HTTPURLResponse)?.statusCode ?? 0
                    Log.info("demo: fetched \(status), \(data.count) bytes: \(String(decoding: data, as: UTF8.self))")
                } catch {
                    Log.error("demo: fetch failed: \(error)")
                }
            }
        }
        if ShellArguments.has("-SleepCheck") { Task { await Self.checkSleep() } }
        // `-Capture <file>`: the frame a moment after the scene shows, as a
        // PNG, then quit.
        guard let path = ShellArguments.value(after: "-Capture") else { return }
        capture(to: path, after: 1.5)
    }

    /// `-SleepCheck`: a task that sleeps wakes, on either of Swift's clocks and
    /// no sooner than it asked, and one that is cancelled wakes at once.
    private static func checkSleep() async {
        let start = ContinuousClock.now
        do {
            try await Task.sleep(nanoseconds: 100_000_000)
            try await Task.sleep(for: .milliseconds(100))
            try await Task.sleep(until: .now + .milliseconds(100), clock: .suspending)
        } catch {
            return Log.error("demo: sleep check: \(error)")
        }
        let slept = ContinuousClock.now - start
        let long = Task { try await Task.sleep(for: .seconds(3600)) }
        long.cancel()
        let isCancelled = (try? await long.value) == nil
        guard slept >= .milliseconds(300), isCancelled else {
            return Log.error("demo: sleep check: woke after \(slept), cancelled \(isCancelled)")
        }
        Log.info("demo: sleep check: every task woke")
    }

    /// By the clock, not an action's wait: as on Apple, actions don't count the
    /// time of a frame longer than a second, and a heavy scene drawn in
    /// software may have no shorter ones.
    private func capture(to path: String, after delay: TimeInterval) {
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            MainActor.assumeIsolated {
                Self.isShown() ? self?.capture(to: path) : self?.capture(to: path, after: 0.5)
            }
        }
    }

    private func capture(to path: String) {
        guard let captureFrame else {
            Log.error("demo: the renderer gave no way to capture a frame")
            Self.quit()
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
            Self.quit()
        }
    }

    public func handleBack() -> Bool {
        Self.quit()
        return true
    }

    public func handleKey(_ key: UIKeyboardHIDUsage, modifiers: UIKeyModifierFlags) -> Bool { false }
    public func open(_ url: URL) {}
    public var debugSummary: String { "demo" }
}
