#if !SPRITEKIT_SHIM
import AVFoundation
import PlatformServices
import Testing
@testable import PlatformAudio

/// What the backend had its players do, in order.
nonisolated private final class PlayerLog: Sendable {
    enum Action: Equatable {
        case prepare, play, stop
        case fade(to: Float)
    }
    struct Entry: Equatable {
        var player: Int
        var action: Action
        var volume: Float
        var rate: Float
        var loops: Int
        var pan: Float = 0
    }
    let entries = Locked<[Entry]>([])
    let wasOnMain = Locked(false)
    /// While set, a play that has been noted doesn't return, so what's
    /// asked for next waits in the backend's queue.
    let isHeld = Locked(false)

    func note(_ action: Action, _ player: SpyPlayer) {
        if Thread.isMainThread { wasOnMain.withLock { $0 = true } }
        entries.withLock {
            $0.append(Entry(player: player.number, action: action, volume: player.volume, rate: player.rate, loops: player.numberOfLoops, pan: player.pan))
        }
        // Not for ever: on the main thread it would wait for the test itself.
        let limit = Date(timeIntervalSinceNow: 2)
        while action == .play, isHeld.withLock({ $0 }), Date() < limit { Thread.sleep(forTimeInterval: 0.001) }
    }
}

/// Notes what it's told instead of playing, so no audio device is needed.
nonisolated private final class SpyPlayer: AVAudioPlayer {
    var number = 0
    var log: PlayerLog?

    override func prepareToPlay() -> Bool {
        log?.note(.prepare, self)
        return true
    }

    override func play() -> Bool {
        log?.note(.play, self)
        return true
    }

    override func stop() { log?.note(.stop, self) }
    override func setVolume(_ volume: Float, fadeDuration duration: TimeInterval) { log?.note(.fade(to: volume), self) }
}

@MainActor
private final class Harness {
    let log = PlayerLog()
    let backend: AppleAudioBackend
    private let folder: URL

    /// A bundle with half a second of silence as `Tone`.
    init() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).bundle")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 8_000, channels: 1))
        let silence = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 4_000))
        silence.frameLength = silence.frameCapacity
        try AVAudioFile(forWriting: folder.appendingPathComponent("Tone.wav"), settings: format.settings).write(from: silence)
        var opened = 0
        backend = AppleAudioBackend(bundle: try #require(Bundle(url: folder)), soundExtensions: ["wav"], musicExtensions: []) { [log] url in
            let player = try SpyPlayer(contentsOf: url)
            player.number = opened
            player.log = log
            opened += 1
            return player
        }
    }

    deinit { try? FileManager.default.removeItem(at: folder) }

    /// Everything done so far but preparing, once `count` such things have been.
    func actions(_ count: Int) async throws -> [PlayerLog.Entry] {
        for _ in 0..<500 {
            let entries = log.entries.withLock { $0.filter { $0.action != .prepare } }
            if entries.count >= count { return entries }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        Issue.record("fewer than \(count) actions after five seconds")
        return []
    }
}

@MainActor
struct AppleSoundTests {
    @Test func soundsStartOffTheMainThreadInTheOrderAsked() async throws {
        let harness = try Harness()
        harness.backend.prepareSounds(["Tone"], poolSize: 2, volume: 0.6)
        #expect(harness.backend.duration(ofSound: "Tone") == 0.5)
        harness.backend.play(sound: "Tone", rate: 1)
        _ = try await harness.actions(1)
        harness.backend.play(sound: "Tone", rate: 1.5)
        _ = try await harness.actions(2)
        harness.backend.play(sound: "Tone", rate: 1)
        let voice = try #require(harness.backend.play(sound: "Tone", rate: 1, looping: true))
        harness.backend.stop(voice, over: 0)
        #expect(try await harness.actions(5) == [
            .init(player: 0, action: .play, volume: 0.6, rate: 1, loops: 0),
            .init(player: 1, action: .play, volume: 0.6, rate: 1.5, loops: 0),
            .init(player: 0, action: .play, volume: 0.6, rate: 1, loops: 0),
            .init(player: 2, action: .play, volume: 0.6, rate: 1, loops: -1),
            .init(player: 2, action: .stop, volume: 0.6, rate: 1, loops: -1),
        ])
        #expect(!harness.log.wasOnMain.withLock { $0 })
    }

    @Test func theSoundLevelTurnsEverySoundDownFromItsOwnVolume() async throws {
        let harness = try Harness()
        harness.backend.prepareSounds(["Tone"], poolSize: 2, volume: 0.6)
        let voice = try #require(harness.backend.play(sound: "Tone", rate: 1, looping: true))
        _ = try await harness.actions(1)
        harness.backend.setSoundLevel(0.5)
        harness.backend.play(sound: "Tone", rate: 1)
        // The one playing already, as it stops; and one begun after.
        harness.backend.stop(voice, over: 0)
        _ = harness.backend.play(sound: "Tone", rate: 1, looping: false)
        #expect(try await harness.actions(4).map(\.volume) == [0.6, 0.3, 0.3, 0.3])
        harness.backend.setSoundLevel(1)
        harness.backend.play(sound: "Tone", rate: 1)
        #expect(try await harness.actions(5).last?.volume == 0.6)
        // One prepared later has it from the start.
        let other = try Harness()
        other.backend.setSoundLevel(0.5)
        other.backend.prepareSounds(["Tone"], poolSize: 1, volume: 0.6)
        other.backend.play(sound: "Tone", rate: 1)
        #expect(try await other.actions(1).map(\.volume) == [0.3])
    }

    @Test func aPlayMayBeQuieterAndToOneSide() async throws {
        let harness = try Harness()
        harness.backend.prepareSounds(["Tone"], poolSize: 1, volume: 0.6)
        harness.backend.play(sound: "Tone", rate: 1, volume: 0.5, pan: -0.25)
        _ = try await harness.actions(1)
        harness.backend.setSoundLevel(0.5)
        harness.backend.play(sound: "Tone", rate: 1, volume: 0.5, pan: 1)
        _ = try await harness.actions(2)
        harness.backend.setSoundLevel(1)
        // The next play on the same player is as loud as ever, in the middle.
        harness.backend.play(sound: "Tone", rate: 1)
        #expect(try await harness.actions(3) == [
            .init(player: 0, action: .play, volume: 0.3, rate: 1, loops: 0, pan: -0.25),
            .init(player: 0, action: .play, volume: 0.15, rate: 1, loops: 0, pan: 1),
            .init(player: 0, action: .play, volume: 0.6, rate: 1, loops: 0),
        ])
    }

    @Test func aStoppedVoiceFadesFirst() async throws {
        let harness = try Harness()
        harness.backend.prepareSounds(["Tone"], poolSize: 1, volume: 0.6)
        let voice = try #require(harness.backend.play(sound: "Tone", rate: 1, looping: false))
        harness.backend.stop(voice, over: 0.05)
        // Stopped already: nothing more to do.
        harness.backend.stop(voice, over: 0)
        #expect(try await harness.actions(3).map(\.action) == [.play, .fade(to: 0), .stop])
    }

    @Test func aBurstTheQueueIsBehindOnPlaysOnlyWhatWouldBeHeard() async throws {
        let harness = try Harness()
        harness.backend.prepareSounds(["Tone"], poolSize: 2, volume: 1)
        harness.log.isHeld.withLock { $0 = true }
        harness.backend.play(sound: "Tone", rate: 1)
        _ = try await harness.actions(1)
        // The queue is held in the first play. Of these six, each player
        // gets only its last; a voice of its own always plays.
        for rate: Float in [1.1, 1.2, 1.3, 1.4, 1.5, 1.6] { harness.backend.play(sound: "Tone", rate: rate) }
        _ = harness.backend.play(sound: "Tone", rate: 1, looping: false)
        harness.log.isHeld.withLock { $0 = false }
        let entries = try await harness.actions(4)
        #expect(entries.map(\.rate) == [1, 1.5, 1.6, 1])
        #expect(entries.map(\.player) == [0, 1, 0, 2])
    }

    @Test func aSoundThatIsNotThereGivesNoVoice() throws {
        let harness = try Harness()
        harness.backend.prepareSounds(["Missing"], poolSize: 2, volume: 1)
        #expect(harness.backend.duration(ofSound: "Missing") == nil)
        #expect(harness.backend.play(sound: "Missing", rate: 1, looping: false) == nil)
    }
}
#endif
