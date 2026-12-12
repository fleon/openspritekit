#if os(WASI)
@_spi(SwiftCorelibsFoundation) import FoundationEssentials
import Foundation
import WASILibc

// The Swift SDK for WASI ships no libdispatch: Foundation there has no
// `DispatchQueue`, no `OperationQueue`, and with them no
// `NotificationCenter.post` or block observers. A SpriteKit game reaches for
// all of them, as the runtime does. This module puts them back, two ways.
//
// Built without threads (`wasm32-unknown-wasip1`), WebAssembly in a browser
// has one thread, and every queue's work goes on one list, in order, which
// the shell runs between frames (`Cooperative.drain`), as a main run loop
// would. `sync` runs inline, and a wait that would block (a semaphore, a
// group) runs the list until what it waits for has happened. Work a game
// sends to a background queue runs on the one thread, between frames, so it
// is done before the next frame draws.
//
// Built with threads (`wasm32-unknown-wasip1-threads`, `Threads.swift`), the
// main queue is still that list, run by the frame loop, and every other
// queue runs on threads of its own, as libdispatch's do: waits block.
//
// It is re-exported where Foundation is (`SpriteKitShim`,
// `PlatformServices`), so `import Foundation` and `import SpriteKit` reach it
// as they reach libdispatch elsewhere. Every other platform builds an empty
// module.

/// The list the main queue's work goes on (every queue's, without threads),
/// run by the shell between frames.
public enum Cooperative {
    /// Guards the lists: other threads add to them, with threads. Without,
    /// Foundation's locks do nothing.
    private static let lock = NSLock()

    fileprivate struct Timed {
        let deadline: UInt64
        let order: UInt64
        let work: () -> Void
    }

    fileprivate nonisolated(unsafe) static var ready: [() -> Void] = []
    fileprivate nonisolated(unsafe) static var timed: [Timed] = []
    fileprivate nonisolated(unsafe) static var order: UInt64 = 0
    fileprivate nonisolated(unsafe) static var depth = 0

    static func enqueue(_ work: @escaping () -> Void) {
        lock.lock()
        ready.append(work)
        lock.unlock()
    }

    static func enqueue(at deadline: UInt64, _ work: @escaping () -> Void) {
        lock.lock()
        order &+= 1
        timed.append(Timed(deadline: deadline, order: order, work: work))
        lock.unlock()
    }

    /// Whether nothing is waiting to run now.
    static var isIdle: Bool {
        lock.lock()
        defer { lock.unlock() }
        return ready.isEmpty
    }

    /// When the next timed work is due, if any is waiting.
    private static var nextDeadline: UInt64? {
        lock.lock()
        defer { lock.unlock() }
        return timed.map(\.deadline).min()
    }

    /// Runs what is due: the work sent so far and what it sends on in turn,
    /// a bounded number of rounds so work that keeps sending itself cannot
    /// hold the frame.
    public static func drain(rounds: Int = 8) {
        for _ in 0 ..< rounds where runOnce() == 0 { return }
    }

    /// Runs everything due once; returns how many ran.
    @discardableResult
    static func runOnce() -> Int {
        depth += 1
        defer { depth -= 1 }
        let now = DispatchTime.now().uptimeNanoseconds
        var due: [() -> Void] = []
        lock.lock()
        if !timed.isEmpty {
            let fired = timed.filter { $0.deadline <= now }.sorted { ($0.deadline, $0.order) < ($1.deadline, $1.order) }
            if !fired.isEmpty {
                timed.removeAll { $0.deadline <= now }
                due = fired.map(\.work)
            }
        }
        let batch = due + ready
        ready.removeAll(keepingCapacity: true)
        lock.unlock()
        for work in batch { work() }
        return batch.count
    }

    /// Runs what is due now or, if nothing is, waits for the next timed
    /// work and runs that: what a thread waiting for another's signal
    /// would see happen meanwhile. False if nothing at all is queued.
    @discardableResult
    public static func runSome() -> Bool {
        if runOnce() > 0 { return true }
        guard let next = nextDeadline else { return false }
        let now = DispatchTime.now().uptimeNanoseconds
        if next > now {
            var spec = timespec(tv_sec: Int64((next - now) / 1_000_000_000), tv_nsec: Int((next - now) % 1_000_000_000))
            nanosleep(&spec, nil)
        }
        return runOnce() > 0
    }

    /// Runs the list until `done` holds or nothing is left that could make
    /// it; false if it never held. A wait on one thread can only be met by
    /// work already queued.
    static func run(until done: () -> Bool) -> Bool {
        var idle = 0
        while !done() {
            if runOnce() == 0 {
                // Only timed work is left: let its time come, briefly.
                guard let next = nextDeadline, idle < 1000 else { return done() }
                let now = DispatchTime.now().uptimeNanoseconds
                if next > now {
                    var spec = timespec(tv_sec: Int64((next - now) / 1_000_000_000), tv_nsec: Int((next - now) % 1_000_000_000))
                    nanosleep(&spec, nil)
                }
                idle += 1
            }
        }
        return true
    }
}

// MARK: - Time

public enum DispatchTimeInterval: Equatable, Sendable {
    case seconds(Int)
    case milliseconds(Int)
    case microseconds(Int)
    case nanoseconds(Int)
    case never

    var nanoseconds: Int64 {
        switch self {
        case .seconds(let s): return Int64(s) * 1_000_000_000
        case .milliseconds(let ms): return Int64(ms) * 1_000_000
        case .microseconds(let us): return Int64(us) * 1_000
        case .nanoseconds(let ns): return Int64(ns)
        case .never: return .max
        }
    }
}

public struct DispatchTime: Comparable, Hashable, Sendable {
    public let uptimeNanoseconds: UInt64

    public init(uptimeNanoseconds: UInt64) { self.uptimeNanoseconds = uptimeNanoseconds }

    public static func now() -> DispatchTime {
        // WASI's monotonic clock; its `CLOCK_MONOTONIC` is a pointer macro
        // Swift cannot import.
        DispatchTime(uptimeNanoseconds: UInt64(ProcessInfo.processInfo.systemUptime * 1_000_000_000))
    }

    public static let distantFuture = DispatchTime(uptimeNanoseconds: .max)

    public static func < (lhs: DispatchTime, rhs: DispatchTime) -> Bool { lhs.uptimeNanoseconds < rhs.uptimeNanoseconds }

    public static func + (time: DispatchTime, seconds: Double) -> DispatchTime {
        time.adding(nanoseconds: Int64(seconds * 1_000_000_000))
    }

    public static func - (time: DispatchTime, seconds: Double) -> DispatchTime {
        time.adding(nanoseconds: -Int64(seconds * 1_000_000_000))
    }

    public static func + (time: DispatchTime, interval: DispatchTimeInterval) -> DispatchTime {
        interval == .never ? .distantFuture : time.adding(nanoseconds: interval.nanoseconds)
    }

    public static func - (time: DispatchTime, interval: DispatchTimeInterval) -> DispatchTime {
        time.adding(nanoseconds: -interval.nanoseconds)
    }

    private func adding(nanoseconds: Int64) -> DispatchTime {
        if uptimeNanoseconds == .max { return self }
        if nanoseconds >= 0 {
            let (sum, overflow) = uptimeNanoseconds.addingReportingOverflow(UInt64(nanoseconds))
            return DispatchTime(uptimeNanoseconds: overflow ? .max : sum)
        }
        let magnitude = nanoseconds.magnitude
        return DispatchTime(uptimeNanoseconds: uptimeNanoseconds > magnitude ? uptimeNanoseconds - magnitude : 0)
    }
}

public struct DispatchWallTime: Comparable, Sendable {
    let time: DispatchTime

    public static func now() -> DispatchWallTime { DispatchWallTime(time: .now()) }
    public static let distantFuture = DispatchWallTime(time: .distantFuture)
    public static func < (lhs: DispatchWallTime, rhs: DispatchWallTime) -> Bool { lhs.time < rhs.time }
    public static func + (time: DispatchWallTime, seconds: Double) -> DispatchWallTime { DispatchWallTime(time: time.time + seconds) }
    public static func + (time: DispatchWallTime, interval: DispatchTimeInterval) -> DispatchWallTime { DispatchWallTime(time: time.time + interval) }
}

public enum DispatchTimeoutResult: Sendable {
    case success
    case timedOut
}

// MARK: - Queues

public struct DispatchQoS: Equatable, Sendable {
    public enum QoSClass: Sendable {
        case background, utility, `default`, userInitiated, userInteractive, unspecified
    }

    public let qosClass: QoSClass
    public let relativePriority: Int

    public init(qosClass: QoSClass, relativePriority: Int) {
        self.qosClass = qosClass
        self.relativePriority = relativePriority
    }

    public static let background = DispatchQoS(qosClass: .background, relativePriority: 0)
    public static let utility = DispatchQoS(qosClass: .utility, relativePriority: 0)
    public static let `default` = DispatchQoS(qosClass: .default, relativePriority: 0)
    public static let userInitiated = DispatchQoS(qosClass: .userInitiated, relativePriority: 0)
    public static let userInteractive = DispatchQoS(qosClass: .userInteractive, relativePriority: 0)
    public static let unspecified = DispatchQoS(qosClass: .unspecified, relativePriority: 0)

    public static func == (lhs: DispatchQoS, rhs: DispatchQoS) -> Bool {
        lhs.qosClass == rhs.qosClass && lhs.relativePriority == rhs.relativePriority
    }
}

public struct DispatchWorkItemFlags: OptionSet, Sendable {
    public let rawValue: UInt
    public init(rawValue: UInt) { self.rawValue = rawValue }
    public static let barrier = DispatchWorkItemFlags(rawValue: 1)
    public static let detached = DispatchWorkItemFlags(rawValue: 2)
    public static let assignCurrentContext = DispatchWorkItemFlags(rawValue: 4)
    public static let noQoS = DispatchWorkItemFlags(rawValue: 8)
    public static let inheritQoS = DispatchWorkItemFlags(rawValue: 16)
    public static let enforceQoS = DispatchWorkItemFlags(rawValue: 32)
}

#if !_runtime(_multithreaded)
public final class DispatchWorkItem: @unchecked Sendable {
    private var block: (() -> Void)?
    private var notified: [(DispatchQueue, () -> Void)] = []
    public private(set) var isCancelled = false
    private var finished = false

    public init(qos: DispatchQoS = .unspecified, flags: DispatchWorkItemFlags = [], block: @escaping @convention(block) () -> Void) {
        self.block = block
    }

    public func perform() {
        if !isCancelled { block?() }
        finished = true
        let waiting = notified
        notified.removeAll()
        for (queue, work) in waiting { queue.async(execute: work) }
    }

    public func cancel() { isCancelled = true }

    public func wait() { _ = Cooperative.run { finished } }

    public func wait(timeout: DispatchTime) -> DispatchTimeoutResult {
        Cooperative.run { finished || DispatchTime.now() >= timeout } && finished ? .success : .timedOut
    }

    public func notify(queue: DispatchQueue, execute work: @escaping @convention(block) () -> Void) {
        if finished { queue.async(execute: work) } else { notified.append((queue, work)) }
    }
}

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

    public let label: String
    public let qos: DispatchQoS

    public init(
        label: String, qos: DispatchQoS = .unspecified, attributes: Attributes = [],
        autoreleaseFrequency: AutoreleaseFrequency = .inherit, target: DispatchQueue? = nil
    ) {
        self.label = label
        self.qos = qos
    }

    public static let main = DispatchQueue(label: "com.apple.main-thread")

    private static let globals = DispatchQueue(label: "com.apple.root.default-qos")

    public static func global(qos: DispatchQoS.QoSClass = .default) -> DispatchQueue { globals }

    public func async(
        group: DispatchGroup? = nil, qos: DispatchQoS = .unspecified, flags: DispatchWorkItemFlags = [],
        execute work: @escaping @convention(block) () -> Void
    ) {
        guard let group else {
            Cooperative.enqueue(work)
            return
        }
        group.enter()
        Cooperative.enqueue {
            work()
            group.leave()
        }
    }

    public func async(execute item: DispatchWorkItem) {
        Cooperative.enqueue { item.perform() }
    }

    public func async(group: DispatchGroup, execute item: DispatchWorkItem) {
        group.enter()
        Cooperative.enqueue {
            item.perform()
            group.leave()
        }
    }

    public func asyncAfter(
        deadline: DispatchTime, qos: DispatchQoS = .unspecified, flags: DispatchWorkItemFlags = [],
        execute work: @escaping @convention(block) () -> Void
    ) {
        Cooperative.enqueue(at: deadline.uptimeNanoseconds, work)
    }

    public func asyncAfter(deadline: DispatchTime, execute item: DispatchWorkItem) {
        Cooperative.enqueue(at: deadline.uptimeNanoseconds) { item.perform() }
    }

    public func asyncAfter(
        wallDeadline: DispatchWallTime, qos: DispatchQoS = .unspecified, flags: DispatchWorkItemFlags = [],
        execute work: @escaping @convention(block) () -> Void
    ) {
        Cooperative.enqueue(at: wallDeadline.time.uptimeNanoseconds, work)
    }

    public func asyncAfter(wallDeadline: DispatchWallTime, execute item: DispatchWorkItem) {
        Cooperative.enqueue(at: wallDeadline.time.uptimeNanoseconds) { item.perform() }
    }

    public func sync<T>(execute work: () throws -> T) rethrows -> T {
        try work()
    }

    public func sync<T>(flags: DispatchWorkItemFlags, execute work: () throws -> T) rethrows -> T {
        try work()
    }

    public func sync(execute item: DispatchWorkItem) {
        item.perform()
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

/// Every queue runs on the one thread, so each holds.
public func dispatchPrecondition(condition: @autoclosure () -> DispatchPredicate) {}

public final class DispatchGroup: @unchecked Sendable {
    private var count = 0
    private var notified: [(DispatchQueue, () -> Void)] = []

    public init() {}

    public func enter() { count += 1 }

    public func leave() {
        count -= 1
        guard count <= 0 else { return }
        count = 0
        let waiting = notified
        notified.removeAll()
        for (queue, work) in waiting { queue.async(execute: work) }
    }

    public func notify(qos: DispatchQoS = .unspecified, flags: DispatchWorkItemFlags = [], queue: DispatchQueue, execute work: @escaping @convention(block) () -> Void) {
        if count == 0 { queue.async(execute: work) } else { notified.append((queue, work)) }
    }

    public func wait() { _ = Cooperative.run { count == 0 } }

    public func wait(timeout: DispatchTime) -> DispatchTimeoutResult {
        _ = Cooperative.run { count == 0 || DispatchTime.now() >= timeout }
        return count == 0 ? .success : .timedOut
    }

    public func wait(wallTimeout: DispatchWallTime) -> DispatchTimeoutResult { wait(timeout: wallTimeout.time) }
}

public final class DispatchSemaphore: @unchecked Sendable {
    private var value: Int

    public init(value: Int) { self.value = value }

    @discardableResult
    public func signal() -> Int {
        value += 1
        return 0
    }

    public func wait() {
        _ = Cooperative.run { value > 0 }
        value -= 1
    }

    public func wait(timeout: DispatchTime) -> DispatchTimeoutResult {
        _ = Cooperative.run { value > 0 || DispatchTime.now() >= timeout }
        guard value > 0 else { return .timedOut }
        value -= 1
        return .success
    }

    public func wait(wallTimeout: DispatchWallTime) -> DispatchTimeoutResult { wait(timeout: wallTimeout.time) }
}

// MARK: - Operation queues and notifications

/// Enough of `OperationQueue` for what a game hands `NotificationCenter`
/// and for queuing blocks: every queue is the one thread's.
open class OperationQueue: @unchecked Sendable {
    public static let main = OperationQueue()
    public static var current: OperationQueue? { .main }

    open var name: String?
    open var maxConcurrentOperationCount = 1
    open var qualityOfService: QualityOfService = .default
    open var isSuspended = false

    public init() {}

    open func addOperation(_ block: @escaping @Sendable () -> Void) {
        Cooperative.enqueue(block)
    }

    open func waitUntilAllOperationsAreFinished() {
        _ = Cooperative.run { Cooperative.isIdle }
    }
}
#endif

extension NotificationCenter {
    public func post(_ notification: Notification) {
        _post(notification.name.rawValue, subject: notification.object, message: notification)
    }

    public func post(name aName: Notification.Name, object anObject: Any?, userInfo aUserInfo: [AnyHashable: Any]? = nil) {
        post(Notification(name: aName, object: anObject, userInfo: aUserInfo))
    }

    public func removeObserver(_ observer: Any) {
        removeObserver(observer, name: nil, object: nil)
    }

    public func removeObserver(_ observer: Any, name aName: Notification.Name?, object: Any?) {
        let objectId = object.map { ObjectIdentifier($0 as AnyObject) }
        guard let observer = observer as? CooperativeObserverToken,
              aName == nil || observer.token.name == aName?.rawValue,
              objectId == nil || observer.token.objectId == objectId
        else { return }
        _removeObserver(observer.token)
    }

    /// Without threads a queue given is the one thread's, so the block runs
    /// as the post is made, as Foundation runs it when posted on the
    /// observer's queue. With them, a block for the main queue posted on
    /// another thread goes to the main queue; any other runs as it's posted.
    public func addObserver(
        forName name: Notification.Name?, object obj: Any?, queue: OperationQueue?,
        using block: @Sendable @escaping (Notification) -> Void
    ) -> NSObjectProtocol {
        #if _runtime(_multithreaded)
        if queue === OperationQueue.main {
            return CooperativeObserverToken(token: _addObserver(name?.rawValue, object: obj) { note in
                if Thread.isMainThread {
                    block(note)
                } else {
                    nonisolated(unsafe) let note = note
                    Cooperative.enqueue { block(note) }
                }
            })
        }
        #endif
        return CooperativeObserverToken(token: _addObserver(name?.rawValue, object: obj, using: block))
    }
}

final class CooperativeObserverToken: NSObject {
    let token: NotificationCenter._NotificationObserverToken

    init(token: NotificationCenter._NotificationObserverToken) {
        self.token = token
    }
}

#endif
