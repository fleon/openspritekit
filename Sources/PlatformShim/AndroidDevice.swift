import Foundation

/// The device as a game's diagnostics name it, where iOS has TestFlight's
/// feedback: its maker and model ("Google Pixel 9"), its system ("Android")
/// and that system's version ("17"), and whether it's an emulator.
/// `MainActivity` puts them in the environment before the Swift libraries
/// load (`SKA_DEVICE_MODEL`, `SKA_OS_VERSION`, `SKA_EMULATOR`; the system is
/// Android unless `SKA_OS_NAME` says otherwise). In a browser, the web host
/// sets them from the page: the browser as the model ("Chrome 143"), the
/// system it runs on ("macOS", "iOS") and its version where the browser
/// gives a true one, else empty.
public struct AndroidDevice: Equatable, Sendable {
    public let model: String
    /// The system's name: "Android", or in a browser what it runs on.
    public let osName: String
    /// The system's version, bare ("17", "15.1"), or empty where unknown.
    public let osVersion: String
    public let isEmulator: Bool

    /// This device, as `MainActivity` described it.
    public static let current = AndroidDevice(environment: ProcessInfo.processInfo.environment)

    public init(environment: [String: String]) {
        model = environment["SKA_DEVICE_MODEL"] ?? ""
        osName = environment["SKA_OS_NAME"] ?? "Android"
        osVersion = environment["SKA_OS_VERSION"] ?? ""
        isEmulator = environment["SKA_EMULATOR"] == "1"
    }
}

/// Launch arguments a game adds when the launch doesn't name them, keyed by
/// argument name (without its dash): on an emulator, which a game can only
/// tell from a phone at run time where Apple's simulator is known at compile
/// time. A game names its own
/// (`Shell.start(launchDefaults:)`); the launch's own arguments always win.
public struct LaunchDefaults: Equatable, Sendable {
    public var onEmulator: [String: Bool]

    public init(onEmulator: [String: Bool] = [:]) {
        self.onEmulator = onEmulator
    }

    public static let none = LaunchDefaults()

    /// The launch's arguments with the defaults this device takes added
    /// where the launch doesn't name them.
    public func apply(to arguments: [String: Any], device: AndroidDevice) -> [String: Any] {
        var arguments = arguments
        if device.isEmulator {
            for (key, value) in onEmulator where arguments[key] == nil { arguments[key] = value }
        }
        return arguments
    }
}
