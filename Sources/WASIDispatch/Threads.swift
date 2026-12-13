#if os(WASI) && _runtime(_multithreaded)
import Foundation
import WASILibc
import wasi_pthread

// libdispatch's queues on WebAssembly with threads (`wasm32-unknown-wasip1-
// threads`): the main queue is the shell's list (`Cooperative`), run by the
// frame loop between frames; the global queues run on a few worker threads
// (`Workers`); a queue of the game's own runs its work one item at a time,
// in order, on them (concurrent ones too, which keeps a barrier's promise);
// work for later waits on a timer thread (`Timers`) until it's due. A wait
// (a semaphore, a group, a work item, `sync`) blocks, as it does on Apple:
// every thread here is a worker's, none of them the page's, so each may.

// MARK: - Threads

/// The threads the global queues' work runs on: one more starts whenever
/// work comes and no waiting thread is left to wake for it, up to
/// `maximum`, so work that waits for other work still finds a thread.
enum Workers {
    private static let condition = NSCondition()
    nonisolated(unsafe) private static var jobs: [() -> Void] = []
    nonisolated(unsafe) private static var next = 0
    nonisolated(unsafe) private static var started = 0
    /// Threads waiting for work, and how many of them have been woken for
    /// it and not yet run: a waiting thread counts as free only until then.
    nonisolated(unsafe) private static var waiting = 0
    nonisolated(unsafe) private static var wakes = 0
    /// The host's pool has a worker for each thread (`Web/Host/src/threads.ts`):
    /// these and the runtime's few others fit in its smallest.
    static let maximum = 6

    static func submit(_ job: @escaping () -> Void) {
        condition.lock()
        jobs.append(job)
        if waiting > wakes {
            wakes += 1
            condition.signal()
        } else if started < maximum {
            started += 1
            let thread = Thread { run() }
            thread.name = "WASIDispatch \(started)"
            thread.start()
        }
        condition.unlock()
    }

    private static func run() {
        while true {
            condition.lock()
            while next == jobs.count {
                waiting += 1
                repeat { condition.wait() } while wakes == 0
                wakes -= 1
                waiting -= 1
            }
            let job = jobs[next]
            next += 1
            if next == jobs.count {
                jobs.removeAll(keepingCapacity: true)
                next = 0
            }
            condition.unlock()
            job()
        }
    }
}

/// Work waiting for its time: one thread sleeps until the earliest is due,
/// then hands it to its queue.
enum Timers {
    private struct Timed {
        let deadline: UInt64
        let order: UInt64
        let work: () -> Void
    }

    private static let condition = NSCondition()
    nonisolated(unsafe) private static var pending: [Timed] = []
    nonisolated(unsafe) private static var order: UInt64 = 0
    nonisolated(unsafe) private static var running = false

    static func add(at deadline: UInt64, _ work: @escaping () -> Void) {
        condition.lock()
        order &+= 1
        pending.append(Timed(deadline: deadline, order: order, work: work))
        if !running {
            running = true
            let thread = Thread { run() }
            thread.name = "WASIDispatch timers"
            thread.start()
        }
        condition.signal()
        condition.unlock()
    }

    private static func run() {
        while true {
            condition.lock()
            var due: [Timed] = []
            while due.isEmpty {
                guard let next = pending.map(\.deadline).min() else {
                    condition.wait()
                    continue
                }
                let now = DispatchTime.now().uptimeNanoseconds
                if next > now {
                    _ = condition.wait(until: Date(timeIntervalSinceNow: Double(next - now) / 1_000_000_000))
                    continue
                }
                due = pending.filter { $0.deadline <= now }.sorted { ($0.deadline, $0.order) < ($1.deadline, $1.order) }
                pending.removeAll { $0.deadline <= now }
            }
            condition.unlock()
            for timed in due { timed.work() }
        }
    }
}

/// The queue the calling thread is running work for, so `sync` onto it runs
/// inline rather than waiting on itself.
private enum CurrentQueue {
    nonisolated(unsafe) static var key: pthread_key_t = {
        var key = pthread_key_t()
        pthread_key_create(&key, nil)
        return key
    }()

    static var queue: DispatchQueue? {
        get { pthread_getspecific(key).map { Unmanaged<DispatchQueue>.fromOpaque($0).takeUnretainedValue() } }
        set { pthread_setspecific(key, newValue.map { Unmanaged.passUnretained($0).toOpaque() }) }
    }
}

/// One `DispatchQueue.sync` call's work and its outcome, shared by the
/// caller and the worker that runs it.
private final class SyncJob<T>: @unchecked Sendable {
    let condition = NSCondition()
    /// Read only under `condition`.
    var result: Result<T, Error>?
    private var work: (() throws -> T)?

    init(_ work: @escaping () throws -> T) {
        self.work = work
    }

    /// Runs the work, lets go of it, and only then wakes the caller.
    func run() {
        let outcome = take()
        condition.lock()
        result = outcome
        condition.broadcast()
        condition.unlock()
    }

    /// The work's outcome, with the last reference to it gone on return.
    @inline(never)
    private func take() -> Result<T, Error> {
        let work = self.work!
        self.work = nil
        return Result { try work() }
    }
}

/// A blocking wait on a condition, until `done` holds or `deadline` passes;
/// whether it held.
private func wait(on condition: NSCondition, until deadline: DispatchTime? = nil, _ done: () -> Bool) -> Bool {
    condition.lock()
    defer { condition.unlock() }
    while !done() {
        guard let deadline else {
            condition.wait()
            continue
        }
        let now = DispatchTime.now()
        if now >= deadline { return false }
        if deadline == .distantFuture {
            condition.wait()
        } else {
            _ = condition.wait(until: Date(timeIntervalSinceNow: Double(deadline.uptimeNanoseconds - now.uptimeNanoseconds) / 1_000_000_000))
        }
    }
    return true
}

// MARK: - Work items

public final class DispatchWorkItem: @unchecked Sendable {
    private let condition = NSCondition()
    private var block: (() -> Void)?
    private var notified: [(DispatchQueue, () -> Void)] = []
    private var cancelled = false
    private var finished = false

    public init(qos: DispatchQoS = .unspecified, flags: DispatchWorkItemFlags = [], block: @escaping @convention(block) () -> Void) {
        self.block = block
    }

    public var isCancelled: Bool {
        condition.lock()
        defer { condition.unlock() }
        return cancelled
    }

    public func perform() {
        condition.lock()
        let work = cancelled ? nil : block
        condition.unlock()
        work?()
        condition.lock()
        finished = true
        block = nil
        let waiting = notified
        notified.removeAll()
        condition.broadcast()
        condition.unlock()
        for (queue, work) in waiting { queue.async(execute: work) }
    }

    public func cancel() {
        condition.lock()
        cancelled = true
        condition.unlock()
    }

    public func wait() { _ = WASIDispatch.wait(on: condition) { finished } }

    public func wait(timeout: DispatchTime) -> DispatchTimeoutResult {
        WASIDispatch.wait(on: condition, until: timeout) { finished } ? .success : .timedOut
    }

    public func wait(wallTimeout: DispatchWallTime) -> DispatchTimeoutResult { wait(timeout: wallTimeout.time) }

    public func notify(queue: DispatchQueue, execute work: @escaping @convention(block) () -> Void) {
        condition.lock()
        if finished {
            condition.unlock()
            queue.async(execute: work)
            return
        }
        notified.append((queue, work))
        condition.unlock()
    }
}

// MARK: - Queues

public final class DispatchQueue: @unchecked Sendable {
    public struct Attributes: OptionSet, Sendable {
        public let rawValue: UInt
        public init(rawValue: UInt) { self.rawValue = rawValue }
        public static let concurrent = Attributes(rawValue: 1)
        public static let initiallyInactive = Attributes(rawValue: 2)
    }

    public enum AutoreleaseFrequency: Sendable {
        case inherit, workItem, never
    }

    private enum Kind {
        /// The frame loop's list.
        case main
        /// The global queues: every item on a worker of its own.
        case global
        /// A queue of the game's: one item at a time, in order.
        case serial
    }

    public let label: String
    public let qos: DispatchQoS
    private let kind: Kind
    private let lock = NSLock()
    private var items: [() -> Void] = []
    private var draining = false

    private init(label: String, qos: DispatchQoS, kind: Kind) {
        self.label = label
        self.qos = qos
        self.kind = kind
    }

    /// A queue of the game's own. A concurrent one runs serially here too,
    /// which keeps its barriers' promise and costs only concurrency.
    public convenience init(
        label: String, qos: DispatchQoS = .unspecified, attributes: Attributes = [],
        autoreleaseFrequency: AutoreleaseFrequency = .inherit, target: DispatchQueue? = nil
    ) {
        self.init(label: label, qos: qos, kind: .serial)
    }

    public static let main = DispatchQueue(label: "com.apple.main-thread", qos: .userInteractive, kind: .main)

    private static let globals = DispatchQueue(label: "com.apple.root.default-qos", qos: .default, kind: .global)

    public static func global(qos: DispatchQoS.QoSClass = .default) -> DispatchQueue { globals }

    /// Runs `work` on this queue, as its turn comes.
    private func enqueue(_ work: @escaping () -> Void) {
        switch kind {
        case .main:
            Cooperative.enqueue(work)
        case .global:
            Workers.submit {
                CurrentQueue.queue = self
                work()
                CurrentQueue.queue = nil
            }
        case .serial:
            lock.lock()
            items.append(work)
            let start = !draining
            draining = true
            lock.unlock()
            if start { Workers.submit { self.drain() } }
        }
    }

    private func drain() {
        CurrentQueue.queue = self
        defer { CurrentQueue.queue = nil }
        while true {
            lock.lock()
            if items.isEmpty {
                draining = false
                lock.unlock()
                return
            }
            let work = items.removeFirst()
            lock.unlock()
            work()
        }
    }

    /// Whether the calling thread is running this queue's work now.
    private var isCurrent: Bool {
        kind == .main ? Thread.isMainThread : CurrentQueue.queue === self
    }

    public func async(
        group: DispatchGroup? = nil, qos: DispatchQoS = .unspecified, flags: DispatchWorkItemFlags = [],
        execute work: @escaping @convention(block) () -> Void
    ) {
        guard let group else {
            enqueue(work)
            return
        }
        group.enter()
        enqueue {
            work()
            group.leave()
        }
    }

    public func async(execute item: DispatchWorkItem) {
        enqueue { item.perform() }
    }

    public func async(group: DispatchGroup, execute item: DispatchWorkItem) {
        group.enter()
        enqueue {
            item.perform()
            group.leave()
        }
    }

    private func enqueue(at deadline: UInt64, _ work: @escaping () -> Void) {
        if kind == .main {
            Cooperative.enqueue(at: deadline, work)
        } else {
            Timers.add(at: deadline) { self.enqueue(work) }
        }
    }

    public func asyncAfter(
        deadline: DispatchTime, qos: DispatchQoS = .unspecified, flags: DispatchWorkItemFlags = [],
        execute work: @escaping @convention(block) () -> Void
    ) {
        enqueue(at: deadline.uptimeNanoseconds, work)
    }

    public func asyncAfter(deadline: DispatchTime, execute item: DispatchWorkItem) {
        enqueue(at: deadline.uptimeNanoseconds) { item.perform() }
    }

    public func asyncAfter(
        wallDeadline: DispatchWallTime, qos: DispatchQoS = .unspecified, flags: DispatchWorkItemFlags = [],
        execute work: @escaping @convention(block) () -> Void
    ) {
        enqueue(at: wallDeadline.time.uptimeNanoseconds, work)
    }

    public func asyncAfter(wallDeadline: DispatchWallTime, execute item: DispatchWorkItem) {
        enqueue(at: wallDeadline.time.uptimeNanoseconds) { item.perform() }
    }

    /// Runs `work` on this queue and waits for it: inline on a global queue
    /// or the one the caller is on, as its turn comes on any other.
    public func sync<T>(execute work: () throws -> T) rethrows -> T {
        if kind == .global || isCurrent { return try work() }
        return try withoutActuallyEscaping(work) { work in
            // The queue's block reaches `work` only through the job, which
            // lets go of it before the caller wakes: the worker may release
            // the block itself only after that, and `withoutActuallyEscaping`
            // traps if `work` is still held when this returns.
            let job = SyncJob(work)
            enqueue { job.run() }
            _ = WASIDispatch.wait(on: job.condition) { job.result != nil }
            return try job.result!.get()
        }
    }

    public func sync<T>(flags: DispatchWorkItemFlags, execute work: () throws -> T) rethrows -> T {
        try sync(execute: work)
    }

    public func sync(execute item: DispatchWorkItem) {
        sync { item.perform() }
    }

    public static func concurrentPerform(iterations: Int, execute work: (Int) -> Void) {
        for index in 0 ..< iterations { work(index) }
    }

    public func activate() {}
    public func suspend() {}
    public func resume() {}
}

public enum DispatchPredicate {
    case onQueue(DispatchQueue)
    case onQueueAsBarrier(DispatchQueue)
    case notOnQueue(DispatchQueue)
}

/// Checked on Apple; here a game's assertion about its queues holds.
public func dispatchPrecondition(condition: @autoclosure () -> DispatchPredicate) {}

// MARK: - Groups and semaphores

public final class DispatchGroup: @unchecked Sendable {
    private let condition = NSCondition()
    private var count = 0
    private var notified: [(DispatchQueue, () -> Void)] = []

    public init() {}

    public func enter() {
        condition.lock()
        count += 1
        condition.unlock()
    }

    public func leave() {
        condition.lock()
        count -= 1
        guard count <= 0 else {
            condition.unlock()
            return
        }
        count = 0
        let waiting = notified
        notified.removeAll()
        condition.broadcast()
        condition.unlock()
        for (queue, work) in waiting { queue.async(execute: work) }
    }

    public func notify(qos: DispatchQoS = .unspecified, flags: DispatchWorkItemFlags = [], queue: DispatchQueue, execute work: @escaping @convention(block) () -> Void) {
        condition.lock()
        if count == 0 {
            condition.unlock()
            queue.async(execute: work)
            return
        }
        notified.append((queue, work))
        condition.unlock()
    }

    public func wait() { _ = WASIDispatch.wait(on: condition) { count == 0 } }

    public func wait(timeout: DispatchTime) -> DispatchTimeoutResult {
        WASIDispatch.wait(on: condition, until: timeout) { count == 0 } ? .success : .timedOut
    }

    public func wait(wallTimeout: DispatchWallTime) -> DispatchTimeoutResult { wait(timeout: wallTimeout.time) }
}

public final class DispatchSemaphore: @unchecked Sendable {
    private let condition = NSCondition()
    private var value: Int

    public init(value: Int) { self.value = value }

    @discardableResult
    public func signal() -> Int {
        condition.lock()
        value += 1
        condition.signal()
        condition.unlock()
        return 0
    }

    public func wait() {
        _ = wait(timeout: .distantFuture)
    }

    public func wait(timeout: DispatchTime) -> DispatchTimeoutResult {
        condition.lock()
        defer { condition.unlock() }
        while value <= 0 {
            let now = DispatchTime.now()
            if now >= timeout { return .timedOut }
            if timeout == .distantFuture {
                condition.wait()
            } else {
                _ = condition.wait(until: Date(timeIntervalSinceNow: Double(timeout.uptimeNanoseconds - now.uptimeNanoseconds) / 1_000_000_000))
            }
        }
        value -= 1
        return .success
    }

    public func wait(wallTimeout: DispatchWallTime) -> DispatchTimeoutResult { wait(timeout: wallTimeout.time) }
}

// MARK: - Operation queues

/// Enough of `OperationQueue` for what a game hands `NotificationCenter`
/// and for queuing blocks: the main one is the main queue, any other runs
/// its operations one at a time on a queue of its own.
open class OperationQueue: @unchecked Sendable {
    public static let main = OperationQueue(queue: .main)
    public static var current: OperationQueue? { Thread.isMainThread ? .main : nil }

    open var name: String?
    open var maxConcurrentOperationCount = 1
    open var qualityOfService: QualityOfService = .default
    open var isSuspended = false
    private let queue: DispatchQueue
    private let group = DispatchGroup()

    private init(queue: DispatchQueue) {
        self.queue = queue
    }

    public init() {
        queue = DispatchQueue(label: "OperationQueue")
    }

    open func addOperation(_ block: @escaping @Sendable () -> Void) {
        queue.async(group: group, execute: block)
    }

    open func waitUntilAllOperationsAreFinished() {
        group.wait()
    }
}
#endif
