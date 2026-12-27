#if !SPRITEKIT_SHIM
import AVFoundation
import PlatformServices
import Testing
@testable import PlatformAudio

/// Plays sounds into memory instead of an audio device: the engine renders
/// when asked, at a clock moved on by as much as it rendered. A player node
/// takes what it's told on a queue of its own, so whatever changes what is
/// heard waits until it has.
private final class Harness {
    static let rate = 44_100.0
    let queue = DispatchQueue(label: "sounds")
    let voices: SoundVoices
    private let engine = AVAudioEngine()
    private let time = Locked<TimeInterval>(100)
    private let folder: URL
    private var last: (left: Float, right: Float) = (0, 0)

    init(cacheLimit: Int = SoundVoices.cacheBytes) throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: Self.rate, channels: 2))
        try engine.enableManualRenderingMode(.offline, format: format, maximumFrameCount: 4_096)
        voices = SoundVoices(queue: queue, engine: engine, cacheLimit: cacheLimit) { [time] in time.withLock { $0 } }
    }

    deinit { try? FileManager.default.removeItem(at: folder) }

    /// A file that holds `level` for `seconds`.
    func file(_ name: String, level: Float = 0.5, seconds: Double = 0.5, rate: Double = Harness.rate, channels: AVAudioChannelCount = 1) throws -> URL {
        try writeTone(folder.appendingPathComponent("\(name).wav"), level: level, seconds: seconds, rate: rate, channels: channels)
    }

    func prepare(_ name: String, at url: URL, volume: Float = 1, limit: Int = 2) {
        queue.sync { voices.prepare(name, at: url, volume: volume, limit: limit) }
    }

    func play(_ name: String, rate: Float = 1, share: Float = 1, pan: Float = 0, id: Int? = nil, repeats: Bool = false, level: Float? = nil) {
        change { $0.play(name, rate: rate, share: share, pan: pan, id: id, repeats: repeats, level: level) }
    }

    /// Changes what is heard, and renders a few frames at a time until it has
    /// changed and stays as it is: for half a second at most, as it may sound
    /// no different.
    func change(_ act: (SoundVoices) -> Void) {
        let before = last
        var steady = 0
        queue.sync { act(voices) }
        for _ in 0..<500 {
            let previous = last
            guard (try? render(2)) == true else { return }
            steady = Self.isSame(last, previous, within: 0.0005) ? steady + 1 : 0
            if steady >= 40, !Self.isSame(last, before, within: 0.005) { return }
            usleep(1_000)
        }
    }

    private static func isSame(_ a: (left: Float, right: Float), _ b: (left: Float, right: Float), within most: Float) -> Bool {
        abs(a.left - b.left) < most && abs(a.right - b.right) < most
    }

    /// Whether the engine runs, and so rendered the next `count` frames.
    private func render(_ count: AVAudioFrameCount) throws -> Bool {
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: engine.manualRenderingFormat, frameCapacity: count))
        let isRunning = try queue.sync {
            voices.stepFades()
            guard engine.isRunning else { return false }
            let status = try engine.renderOffline(count, to: buffer)
            #expect(status == .success)
            return true
        }
        let sides = try #require(buffer.floatChannelData), end = Int(count) - 1
        last = isRunning ? (sides[0][end], sides[1][end]) : (0, 0)
        time.withLock { $0 += Double(count) / Self.rate }
        return isRunning
    }

    /// What's heard over the next `seconds`: each side's level at their end.
    @discardableResult
    func heard(after seconds: Double = 0.1) throws -> (left: Float, right: Float) {
        var frames = Int(seconds * Self.rate)
        while frames > 0 {
            _ = try render(512)
            frames -= 512
        }
        return last
    }
}

@discardableResult
private func writeTone(_ url: URL, level: Float, seconds: Double, rate: Double, channels: AVAudioChannelCount) throws -> URL {
    let format = try #require(AVAudioFormat(standardFormatWithSampleRate: rate, channels: channels))
    let tone = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(seconds * rate)))
    tone.frameLength = tone.frameCapacity
    let data = try #require(tone.floatChannelData)
    for channel in 0..<Int(channels) {
        for frame in 0..<Int(tone.frameLength) { data[channel][frame] = level }
    }
    try AVAudioFile(forWriting: url, settings: format.settings).write(from: tone)
    return url
}

private func expect(_ heard: (left: Float, right: Float), _ left: Float, _ right: Float, at place: SourceLocation = #_sourceLocation) {
    #expect(abs(heard.left - left) < 0.01 && abs(heard.right - right) < 0.01, "\(heard) rather than \((left, right))", sourceLocation: place)
}

/// One at a time: side by side they keep a node's queue waiting.
@Suite(.serialized) struct SoundVoicesTests {
    @Test func aSoundIsAsLoudAsItsFileAtItsVolumeAndEnds() throws {
        let harness = try Harness()
        harness.prepare("Tone", at: try harness.file("Tone"), volume: 0.6)
        harness.play("Tone")
        expect(try harness.heard(), 0.3, 0.3)
        expect(try harness.heard(after: 0.6), 0, 0)
    }

    @Test func aStereoSoundIsAsLoudAsItsFileToo() throws {
        let harness = try Harness()
        harness.prepare("Wide", at: try harness.file("Wide", channels: 2))
        harness.prepare("Tone", at: try harness.file("Tone", level: 0.25))
        harness.play("Wide")
        expect(try harness.heard(), 0.5, 0.5)
        harness.play("Tone")
        expect(try harness.heard(), 0.75, 0.75)
    }

    @Test func aFileOfAnotherRateLastsAsLongAndPlaysWithTheRest() throws {
        let harness = try Harness()
        let url = try harness.file("Low", seconds: 0.5, rate: 22_050)
        #expect(SoundVoices.duration(of: url) == 0.5)
        harness.prepare("Low", at: url)
        harness.prepare("Tone", at: try harness.file("Tone", level: 0.25))
        harness.play("Low")
        harness.play("Tone")
        expect(try harness.heard(after: 0.4), 0.75, 0.75)
        expect(try harness.heard(after: 0.2), 0, 0)
    }

    @Test func aFasterPlayIsOverSooner() throws {
        let harness = try Harness()
        harness.prepare("Tone", at: try harness.file("Tone"))
        harness.play("Tone", rate: 2)
        expect(try harness.heard(after: 0.2), 0.5, 0.5)
        expect(try harness.heard(after: 0.1), 0, 0)
    }

    @Test func aPlayMayBeQuieterAndToOneSide() throws {
        let harness = try Harness()
        harness.prepare("Tone", at: try harness.file("Tone"), limit: 1)
        harness.play("Tone", share: 0.5, pan: 1)
        let right = try harness.heard()
        #expect(right.left < 0.01 && right.right > 0.25)
        // The next one is as loud as ever, in the middle.
        harness.play("Tone")
        expect(try harness.heard(), 0.5, 0.5)
    }

    @Test func theLevelTurnsWhatPlaysAndWhatComesDown() throws {
        let harness = try Harness()
        harness.prepare("Tone", at: try harness.file("Tone", seconds: 1), volume: 0.8, limit: 1)
        harness.play("Tone")
        try harness.heard()
        harness.queue.sync { harness.voices.setLevel(0.5) }
        expect(try harness.heard(), 0.2, 0.2)
        harness.play("Tone")
        expect(try harness.heard(), 0.2, 0.2)
    }

    @Test func onePlayedAtALevelOfItsOwnKeepsToIt() throws {
        let harness = try Harness()
        harness.prepare("Tone", at: try harness.file("Tone", seconds: 2), volume: 0.8)
        harness.queue.sync { harness.voices.setLevel(0) }
        harness.play("Tone", id: 1, level: 0.5)
        expect(try harness.heard(), 0.2, 0.2)
        harness.queue.sync { harness.voices.setLevel(1) }
        expect(try harness.heard(), 0.2, 0.2)
        harness.queue.sync { harness.voices.stop(1, over: 1) }
        expect(try harness.heard(after: 0.5), 0.1, 0.1)
        expect(try harness.heard(after: 0.6), 0, 0)
        // Its voice plays the next one at everyone's level.
        harness.play("Tone")
        expect(try harness.heard(), 0.4, 0.4)
    }

    @Test func soundsOverlapUpToTheirLimit() throws {
        let harness = try Harness()
        harness.prepare("Tone", at: try harness.file("Tone", level: 0.1), limit: 2)
        harness.play("Tone")
        try harness.heard()
        for _ in 0..<4 { harness.play("Tone") }
        expect(try harness.heard(), 0.2, 0.2)
        // One of its own doesn't count among them.
        harness.play("Tone", id: 1)
        expect(try harness.heard(), 0.3, 0.3)
    }

    @Test func withEveryVoiceTakenTheOldestGivesWayButNotWhatRepeats() throws {
        let harness = try Harness()
        harness.prepare("Hum", at: try harness.file("Hum", level: 0.5))
        harness.prepare("Tick", at: try harness.file("Tick", level: 0.01), limit: 100)
        harness.play("Hum", id: 1, repeats: true)
        for _ in 0..<SoundVoices.voicesPerBank + 5 { harness.play("Tick") }
        let all = 0.5 + 0.01 * Float(SoundVoices.voicesPerBank - 1)
        expect(try harness.heard(), all, all)
    }

    @Test func whatRepeatsGoesOnUntilItIsStoppedAndFades() throws {
        let harness = try Harness()
        harness.prepare("Hum", at: try harness.file("Hum", seconds: 0.2))
        harness.play("Hum", id: 7, repeats: true)
        expect(try harness.heard(after: 2), 0.5, 0.5)
        harness.queue.sync { harness.voices.stop(7, over: 1) }
        expect(try harness.heard(after: 0.5), 0.25, 0.25)
        expect(try harness.heard(after: 0.6), 0, 0)
        // Its voice plays on, as loud as before.
        harness.play("Hum")
        expect(try harness.heard(), 0.5, 0.5)
        harness.play("Hum", id: 8, repeats: true)
        harness.change { $0.stop(8, over: 0) }
        expect(try harness.heard(after: 0.3), 0, 0)
    }

    @Test func whatRepeatsComesBackAfterTheBackground() throws {
        let harness = try Harness()
        harness.prepare("Hum", at: try harness.file("Hum", level: 0.5, seconds: 0.2))
        harness.prepare("Tone", at: try harness.file("Tone", level: 0.1))
        harness.play("Hum", id: 1, repeats: true)
        harness.play("Tone")
        expect(try harness.heard(), 0.6, 0.6)
        harness.change { $0.suspend() }
        harness.play("Tone")
        expect(try harness.heard(), 0, 0)
        harness.change { $0.resume() }
        expect(try harness.heard(), 0.5, 0.5)
    }

    /// Two of them have room; a third takes that of the one not played for longest.
    @Test func onlySoMuchIsKeptDecoded() async throws {
        let harness = try Harness(cacheLimit: Int(1.1 * Harness.rate) * MemoryLayout<Float>.size)
        let names = ["A", "B", "C"]
        for name in names { harness.prepare(name, at: try harness.file(name, level: 0.5)) }
        func decoded() -> [String] { harness.queue.sync { names.filter(harness.voices.isDecoded) } }
        for _ in 0..<500 where decoded().count < 2 { try await Task.sleep(nanoseconds: 10_000_000) }
        #expect(decoded() == ["A", "B"])
        harness.play("A")
        harness.play("C")
        #expect(decoded() == ["A", "C"])
        harness.play("B")
        #expect(decoded() == ["B", "C"])
        // Those that lost their place still play.
        expect(try harness.heard(), 1.5, 1.5)
    }
}

@MainActor
struct AppleSoundTests {
    @Test func aSoundHasItsLengthAndVoicesOfItsOwn() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).bundle")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try writeTone(folder.appendingPathComponent("Tone.wav"), level: 0, seconds: 0.5, rate: 8_000, channels: 1)
        let backend = AppleAudioBackend(bundle: try #require(Bundle(url: folder)), musicExtensions: [])
        #expect(backend.duration(ofSound: "Tone") == nil)
        backend.prepareSounds(["Tone", "Missing"], poolSize: 2, volume: 1)
        #expect(backend.duration(ofSound: "Tone") == 0.5)
        let first = try #require(backend.play(sound: "Tone", rate: 1, looping: true))
        let second = try #require(backend.play(sound: "Tone", rate: 1, looping: false))
        #expect(first != second)
        backend.stop(first, over: 0)
        #expect(backend.duration(ofSound: "Missing") == nil)
        #expect(backend.play(sound: "Missing", rate: 1, looping: false) == nil)
    }
}
#endif
