#if !SPRITEKIT_SHIM
@preconcurrency import AVFoundation
import Foundation

/// Moves the soundtrack's volumes in time on a queue of its own: stepped on
/// the main thread, a track that starts as a screen is built would stay
/// silent, and the one before it loud, until the frame is done.
nonisolated final class MusicFader: @unchecked Sendable {
    private struct Fade {
        var node: AVAudioPlayerNode
        var from: Float
        var to: Float
        var start: TimeInterval
        var duration: TimeInterval
        var onEnd: @Sendable () -> Void
    }

    private static let step: TimeInterval = 1.0 / 60

    private let queue = DispatchQueue(label: "\(Bundle.main.bundleIdentifier ?? "app").music-fades", qos: .userInteractive)
    private var fades: [ObjectIdentifier: Fade] = [:]
    private var isStepDue = false

    /// Takes `node` from the volume it has to `volume`, in place of any fade
    /// it's in, whose `onEnd` isn't called. `onEnd` runs on the fader's queue.
    func fade(_ node: AVAudioPlayerNode, to volume: Float, over duration: TimeInterval, onEnd: @escaping @Sendable () -> Void) {
        queue.sync {
            fades[ObjectIdentifier(node)] = Fade(
                node: node, from: node.volume, to: volume, start: ProcessInfo.processInfo.systemUptime, duration: duration, onEnd: onEnd
            )
            step()
        }
    }

    /// Leaves `node` at the volume it has.
    func cancel(_ node: AVAudioPlayerNode) {
        queue.sync { fades[ObjectIdentifier(node)] = nil }
    }

    /// Linear volume ramps.
    private func step() {
        let now = ProcessInfo.processInfo.systemUptime
        for (id, fade) in fades {
            let progress = fade.duration > 0 ? Float(min(1, max(0, (now - fade.start) / fade.duration))) : 1
            fade.node.volume = progress == 1 ? fade.to : fade.from + (fade.to - fade.from) * progress
            guard progress == 1 else { continue }
            fades[id] = nil
            fade.onEnd()
        }
        guard !fades.isEmpty, !isStepDue else { return }
        isStepDue = true
        queue.asyncAfter(deadline: .now() + Self.step) { [weak self] in
            guard let self else { return }
            isStepDue = false
            step()
        }
    }
}
#endif
