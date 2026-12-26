#if !_runtime(_multithreaded)
import CAndroidShell
// The way to give Swift an executor (SE-0505) isn't public yet.
@_spi(ExperimentalCustomExecutors) @_spi(ExperimentalScheduling) import _Concurrency

/// Swift's default executor in the build without threads, whose jobs the frame
/// loop runs (`ska_web_run_jobs`).
///
/// `web.c`'s hooks take a `Task`'s jobs there, but not a `Task.sleep`'s
/// wake-up: that goes to the default executor itself where it can wait, as
/// the library's own can. Nothing runs that one here, so a sleep never ended.
nonisolated final class GlobalExecutor: TaskExecutor, SchedulingExecutor {
    /// Before the game's first `Task`.
    static func install() {
        _createExecutors(factory: Factory.self)
    }

    private struct Factory: ExecutorFactory {
        /// Not the main actor's here, which `ska_set_main_executor` sets.
        static var mainExecutor: any MainExecutor { PlatformExecutorFactory.mainExecutor }
        static var defaultExecutor: any TaskExecutor { GlobalExecutor() }
    }

    func enqueue(_ job: consuming ExecutorJob) {
        ska_web_enqueue_job(unsafeBitCast(UnownedJob(job), to: UnsafeMutableRawPointer.self), 0)
    }

    func enqueue<C: Clock>(_ job: consuming ExecutorJob, after delay: C.Duration, tolerance: C.Duration?, clock: C) {
        // Swift's own two clocks: any other sleeps by itself.
        guard let delay = delay as? Swift.Duration else { fatalError("no sleep on \(C.self)") }
        ska_web_enqueue_job(unsafeBitCast(UnownedJob(job), to: UnsafeMutableRawPointer.self), delay.wholeNanoseconds)
    }

    func enqueue<C: Clock>(_ job: consuming ExecutorJob, at instant: C.Instant, tolerance: C.Duration?, clock: C) {
        enqueue(job, after: clock.now.duration(to: instant), tolerance: tolerance, clock: clock)
    }
}

private nonisolated extension Swift.Duration {
    /// None for one that has passed, and the most there is for one too long.
    var wholeNanoseconds: UInt64 {
        guard self > .zero else { return 0 }
        let (seconds, attoseconds) = components
        let (whole, isTooLong) = UInt64(seconds).multipliedReportingOverflow(by: 1_000_000_000)
        let (sum, isTooLongStill) = whole.addingReportingOverflow(UInt64(attoseconds / 1_000_000_000))
        return isTooLong || isTooLongStill ? .max : sum
    }
}
#endif
