import Foundation
import PlatformShim
import Testing

/// The device as `MainActivity` hands it over.
@Suite struct AndroidDeviceTests {
    @Test func readsWhatMainActivityExports() {
        let device = AndroidDevice(environment: [
            "SKA_DEVICE_MODEL": "Google Pixel 9",
            "SKA_OS_VERSION": "17",
            "SKA_EMULATOR": "0",
        ])
        #expect(device.model == "Google Pixel 9")
        #expect(device.osName == "Android")
        #expect(device.osVersion == "17")
        #expect(!device.isEmulator)
    }

    @Test func aBrowserNamesItsSystem() {
        let device = AndroidDevice(environment: [
            "SKA_DEVICE_MODEL": "Safari 26.1",
            "SKA_OS_NAME": "iOS",
            "SKA_OS_VERSION": "26.1",
        ])
        #expect(device.model == "Safari 26.1" && device.osName == "iOS" && device.osVersion == "26.1")
    }

    @Test func nothingExportedIsAPhoneWithNoName() {
        let device = AndroidDevice(environment: [:])
        #expect(device.model.isEmpty && device.osVersion.isEmpty && !device.isEmulator)
    }
}

/// A game's launch defaults: added only on an emulator, where the launch
/// doesn't name them.
@Suite struct LaunchDefaultsTests {
    let defaults = LaunchDefaults(onEmulator: ["Recording": false])
    let emulator = AndroidDevice(environment: ["SKA_EMULATOR": "1"])
    let phone = AndroidDevice(environment: ["SKA_EMULATOR": "0"])

    @Test func noneAddsNothing() {
        #expect(LaunchDefaults.none.apply(to: [:], device: emulator).isEmpty)
    }

    @Test func anEmulatorTakesItsDefaults() {
        let arguments = defaults.apply(to: ["StartLevel": "level-12"], device: emulator)
        #expect(arguments["Recording"] as? Bool == false)
        #expect(arguments["StartLevel"] as? String == "level-12")
    }

    @Test func aPhoneKeepsItsArguments() {
        #expect(defaults.apply(to: [:], device: phone).isEmpty)
    }

    @Test func theLaunchWins() {
        let arguments = defaults.apply(to: ["Recording": "YES"], device: emulator)
        #expect(arguments["Recording"] as? String == "YES")
    }
}

@Suite("Music loops")
struct MusicLoopTests {
    @Test("The whole track's loop starts at the top and ends past any file")
    func wholeTrack() {
        let loop = MusicLoop.wholeTrack
        #expect(loop.start == 0)
        // An hour at 192 kHz is well inside it.
        #expect(loop.end > 192_000 * 3_600)
    }
}
