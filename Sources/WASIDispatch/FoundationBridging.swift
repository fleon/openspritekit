#if os(WASI)
import Foundation

/// Links Foundation's bridging conformances into the module, which the
/// static `libFoundation.a` of the Swift SDK for WASI can leave out:
/// swift-corelibs-foundation#5580. A conformance is found by a cast at run
/// time, never by a reference, so its member (`Array.swift.o`, …) is
/// linked only if something else in it is. Without `Array`'s,
/// `UserDefaults.set` traps on any value that is or holds an array, and
/// `as? [Any]` on an `NSArray` gives nil.
///
/// Never called: these references are what pulls each member in. Public, so
/// no optimisation drops the function and the references with it.
public func _linkFoundationBridging() {
    _ = [Int]()._bridgeToObjectiveC()
    _ = Set<Int>()._bridgeToObjectiveC()
    _ = [String: Int]()._bridgeToObjectiveC()
    _ = ""._bridgeToObjectiveC()
    _ = AnyHashable(0)._bridgeToObjectiveC()
    _ = 0._bridgeToObjectiveC()
    _ = Data()._bridgeToObjectiveC()
    _ = Date()._bridgeToObjectiveC()
    _ = URL(fileURLWithPath: "/")._bridgeToObjectiveC()
    _ = UUID()._bridgeToObjectiveC()
    _ = Locale.current._bridgeToObjectiveC()
    _ = Notification(name: .init(""))._bridgeToObjectiveC()
}
#endif
