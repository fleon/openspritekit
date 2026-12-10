import Foundation

/// Runs `block` every `interval` seconds on the main thread until it's
/// invalidated (or released): Foundation's repeating `Timer` on the main run
/// loop, and on WASI, where Foundation can't schedule one (no run loop), the
/// web shell's queue between frames.
public final class RepeatingTimer {
    #if os(WASI)
    private var isValid = true
    #else
    private var timer: Timer?
    #endif

    public init(every interval: TimeInterval, _ block: @escaping @Sendable () -> Void) {
        #if os(WASI)
        schedule(after: interval, interval: interval, block)
        #else
        timer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { _ in block() }
        #endif
    }

    deinit {
        invalidate()
    }

    public func invalidate() {
        #if os(WASI)
        isValid = false
        #else
        timer?.invalidate()
        timer = nil
        #endif
    }

    #if os(WASI)
    private func schedule(after delay: TimeInterval, interval: TimeInterval, _ block: @escaping @Sendable () -> Void) {
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self, isValid else { return }
            block()
            schedule(after: max(interval, 0.001), interval: interval, block)
        }
    }
    #endif
}
