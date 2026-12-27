#if !SPRITEKIT_SHIM
@preconcurrency import AVFoundation
import Foundation

/// Plays sound effects on a few player nodes of one `AVAudioEngine`, shared
/// by them all.
///
/// Telling a node that already runs to play something else takes a few
/// hundredths of a millisecond, where starting an `AVAudioPlayer` waits for
/// the system's audio server, for some twenty milliseconds on a phone. A
/// sound is decoded ahead while there's room, or as it's first played; those
/// not played for the longest make room again. No file stays open.
///
/// It belongs to one queue: everything but `init` and `duration(of:)` is
/// called there.
nonisolated final class SoundVoices: @unchecked Sendable {
    /// Sounds heard at once, of those whose files have the same format.
    static let voicesPerBank = 24
    /// Decoded sounds kept, in bytes: a minute and a half of one channel at
    /// 44.1 kHz, three at half that.
    static let cacheBytes = 16 << 20
    /// Seconds without a sound after which the engine rests. Waking it, and
    /// the hardware if nothing else plays, holds the next sound up for some
    /// seventy milliseconds.
    static let restsAfter: TimeInterval = 20
    /// What the engine has yet to play of a sound that is over by the clock.
    private static let tail: TimeInterval = 0.05
    private static let fadeStep: TimeInterval = 1.0 / 60
    /// A mixer turns one channel down to half its power on each side, for it
    /// to be as loud wherever it's panned; a sound in the middle is to be as
    /// loud as its file.
    private static let monoGain = Float(2).squareRoot()

    private struct Sound {
        let url: URL
        let volume: Float
        /// So many plays of it at once: the next takes the oldest one's voice.
        let limit: Int
        var buffer: AVAudioPCMBuffer?
        var lastUsed = 0
    }

    private struct Format: Hashable {
        let sampleRate: Double
        let channels: AVAudioChannelCount

        init(_ format: AVAudioFormat) {
            sampleRate = format.sampleRate
            channels = format.channelCount
        }
    }

    private final class Voice {
        let node = AVAudioPlayerNode()
        let gain: Float
        /// Its node runs whenever the engine does: started once, as it's
        /// first needed, since that takes as long as the hardware's buffer.
        var isStarted = false
        var name = ""
        /// What `stop` knows it by, if it was handed out.
        var id: Int?
        /// Its sound's volume and that of this play.
        var volume: Float = 0
        /// How loud it is in place of every sound's level.
        var level: Float?
        /// The buffer it repeats for ever.
        var repeated: AVAudioPCMBuffer?
        var order = 0
        var endsAt: TimeInterval = 0
        var fade: (start: TimeInterval, duration: TimeInterval)?

        init(gain: Float) { self.gain = gain }

        func isBusy(at time: TimeInterval) -> Bool { endsAt > time }
    }

    private let queue: DispatchQueue
    private let loader = DispatchQueue(label: "\(Bundle.main.bundleIdentifier ?? "app").sound-loader", qos: .utility)
    let engine: AVAudioEngine
    private let now: () -> TimeInterval
    private let cacheLimit: Int
    private var sounds: [String: Sound] = [:]
    private var cached = 0
    private var uses = 0
    /// Known, and to be decoded before they're first played.
    private var ahead: ArraySlice<String> = []
    private var isDecodingAhead = false
    /// By the format of their sounds' files: a sound is decoded as it is,
    /// and the mixer converts what's heard.
    private var banks: [Format: [Voice]] = [:]
    private var level: Float = 1
    private var isSuspended = false
    private var isRestDue = false
    private var isFading = false

    init(
        queue: DispatchQueue, engine: AVAudioEngine = AVAudioEngine(), cacheLimit: Int = SoundVoices.cacheBytes,
        now: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }
    ) {
        self.queue = queue
        self.engine = engine
        self.cacheLimit = cacheLimit
        self.now = now
    }

    // MARK: Sounds

    /// Makes `name` known, and decodes it ahead if there's room for it.
    func prepare(_ name: String, at url: URL, volume: Float, limit: Int) {
        guard sounds[name] == nil else { return }
        let isFirst = sounds.isEmpty
        sounds[name] = Sound(url: url, volume: volume, limit: max(1, limit))
        // The first start takes the longest: now, rather than as something is to be heard.
        if isFirst, !isSuspended, run() { restLater() }
        ahead.append(name)
        decodeAhead()
    }

    /// Decodes the sounds made known one after another, off the queue, until
    /// there's no room for the next.
    private func decodeAhead() {
        guard !isDecodingAhead else { return }
        while let name = ahead.popFirst() {
            guard let sound = sounds[name], sound.buffer == nil else { continue }
            isDecodingAhead = true
            loader.async { [weak self] in
                let buffer = Self.decode(sound.url)
                guard let self else { return }
                queue.async {
                    self.isDecodingAhead = false
                    if let buffer, self.sounds[name]?.buffer == nil {
                        guard self.cached + Self.size(of: buffer) <= self.cacheLimit else {
                            self.ahead = []
                            return
                        }
                        self.keep(buffer, as: name)
                    }
                    self.decodeAhead()
                }
            }
            return
        }
    }

    /// How long the file at `url` plays; nil for one that can't be opened. From any thread.
    static func duration(of url: URL) -> TimeInterval? {
        guard let file = try? AVAudioFile(forReading: url), file.processingFormat.sampleRate > 0 else { return nil }
        return TimeInterval(file.length) / file.processingFormat.sampleRate
    }

    func isDecoded(_ name: String) -> Bool { sounds[name]?.buffer != nil }

    private func buffer(of name: String) -> AVAudioPCMBuffer? {
        guard let sound = sounds[name] else { return nil }
        uses += 1
        sounds[name]?.lastUsed = uses
        if let buffer = sound.buffer { return buffer }
        guard let buffer = Self.decode(sound.url) else { return nil }
        keep(buffer, as: name)
        return buffer
    }

    /// Keeps a decoded sound and lets go of those not played for the
    /// longest. A voice playing one keeps it itself.
    private func keep(_ buffer: AVAudioPCMBuffer, as name: String) {
        guard Self.size(of: buffer) <= cacheLimit else { return }
        sounds[name]?.buffer = buffer
        cached += Self.size(of: buffer)
        while cached > cacheLimit,
              let oldest = sounds.filter({ $0.value.buffer != nil && $0.key != name }).min(by: { $0.value.lastUsed < $1.value.lastUsed }) {
            cached -= oldest.value.buffer.map(Self.size(of:)) ?? 0
            sounds[oldest.key]?.buffer = nil
        }
    }

    private static func size(of buffer: AVAudioPCMBuffer) -> Int {
        Int(buffer.frameCapacity) * Int(buffer.format.channelCount) * MemoryLayout<Float>.size
    }

    private static func decode(_ url: URL) -> AVAudioPCMBuffer? {
        guard let file = try? AVAudioFile(forReading: url), file.length > 0,
              let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)),
              (try? file.read(into: buffer)) != nil, buffer.frameLength > 0 else { return nil }
        return buffer
    }

    /// `buffer` played `rate` times as fast, and as much higher.
    private static func sped(_ buffer: AVAudioPCMBuffer, by rate: Float) -> AVAudioPCMBuffer? {
        guard rate > 0 else { return nil }
        let frames = Int(buffer.frameLength), count = Int(Double(frames - 1) / Double(rate))
        guard count > 1, let from = buffer.floatChannelData,
              let out = AVAudioPCMBuffer(pcmFormat: buffer.format, frameCapacity: AVAudioFrameCount(count)), let to = out.floatChannelData else { return nil }
        out.frameLength = AVAudioFrameCount(count)
        // Doubles: a float's 24 bits lose the fraction some seconds in.
        for channel in 0..<Int(buffer.format.channelCount) {
            for frame in 0..<count {
                let at = Double(frame) * Double(rate), whole = min(Int(at), frames - 2), part = Float(at - Double(whole))
                to[channel][frame] = from[channel][whole] + (from[channel][whole + 1] - from[channel][whole]) * part
            }
        }
        return out
    }

    // MARK: Plays

    /// Plays `name` at `share` of its volume. One with an `id` can be
    /// stopped by it, and doesn't count among the sound's plays at once. One
    /// with a `level` keeps to it, whatever `setLevel` says.
    func play(_ name: String, rate: Float, share: Float, pan: Float, id: Int? = nil, repeats: Bool = false, level: Float? = nil) {
        guard !isSuspended, let sound = sounds[name], var buffer = buffer(of: name) else { return }
        if rate != 1, let sped = Self.sped(buffer, by: rate) { buffer = sped }
        let time = now()
        guard let voice = voice(for: name, limit: sound.limit, format: buffer.format, isOwn: id != nil, at: time), run() else { return }
        uses += 1
        voice.name = name
        voice.id = id
        voice.volume = sound.volume * share
        voice.level = level
        voice.repeated = repeats ? buffer : nil
        voice.order = uses
        let length = TimeInterval(buffer.frameLength) / buffer.format.sampleRate
        voice.endsAt = repeats ? .infinity : time + length + Self.tail
        voice.fade = nil
        voice.node.pan = pan
        setVolume(of: voice, at: time)
        if !voice.isStarted {
            voice.isStarted = true
            voice.node.play()
        }
        voice.node.scheduleBuffer(buffer, at: nil, options: repeats ? [.interrupts, .loops] : .interrupts)
        restLater()
    }

    /// Fades out the play known by `id` and stops it.
    func stop(_ id: Int, over fade: TimeInterval) {
        let time = now()
        for voice in banks.values.joined() where voice.id == id && voice.isBusy(at: time) {
            voice.id = nil
            guard fade > 0, engine.isRunning else {
                silence(voice)
                continue
            }
            voice.fade = (time, fade)
            fadeLater()
        }
    }

    func setLevel(_ level: Float) {
        self.level = level
        let time = now()
        for voice in banks.values.joined() { setVolume(of: voice, at: time) }
    }

    private func setVolume(of voice: Voice, at time: TimeInterval) {
        let left = voice.fade.map { Float(max(0, 1 - (time - $0.start) / $0.duration)) } ?? 1
        voice.node.volume = voice.volume * (voice.level ?? level) * left * voice.gain
    }

    private func silence(_ voice: Voice) {
        // Running on, rather than stopped and started again.
        let format = voice.node.outputFormat(forBus: 0)
        if let nothing = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 1), let samples = nothing.floatChannelData {
            nothing.frameLength = 1
            for channel in 0..<Int(format.channelCount) { samples[channel][0] = 0 }
            voice.node.scheduleBuffer(nothing, at: nil, options: .interrupts)
        }
        voice.repeated = nil
        voice.fade = nil
        voice.id = nil
        voice.endsAt = 0
    }

    /// The voice for one more play of `name`: the oldest of its own once it
    /// has `limit`, else a free one, else the oldest that doesn't repeat.
    private func voice(for name: String, limit: Int, format: AVAudioFormat, isOwn: Bool, at time: TimeInterval) -> Voice? {
        let voices = bank(for: format)
        let busy = voices.filter { $0.isBusy(at: time) }.sorted { $0.order < $1.order }
        if !isOwn {
            let own = busy.filter { $0.name == name && $0.id == nil && $0.fade == nil && $0.repeated == nil }
            if own.count >= limit { return own.first }
        }
        let idle = voices.filter { !$0.isBusy(at: time) }
        return idle.first(where: \.isStarted) ?? idle.first ?? busy.first { $0.repeated == nil } ?? busy.first
    }

    private func bank(for format: AVAudioFormat) -> [Voice] {
        if let bank = banks[Format(format)] { return bank }
        let bank = (0..<Self.voicesPerBank).map { _ in
            let voice = Voice(gain: format.channelCount == 1 ? Self.monoGain : 1)
            engine.attach(voice.node)
            engine.connect(voice.node, to: engine.mainMixerNode, format: format)
            return voice
        }
        banks[Format(format)] = bank
        return bank
    }

    // MARK: The engine

    /// Has the engine and its nodes run. What repeats begins again if the
    /// system stopped them (a call, another output).
    private func run() -> Bool {
        guard !engine.isRunning else { return true }
        // Made as it's first asked for; an engine without one can't start.
        _ = engine.mainMixerNode
        guard (try? engine.start()) != nil else { return false }
        for voice in banks.values.joined() where voice.isStarted {
            voice.node.play()
            if let repeated = voice.repeated { voice.node.scheduleBuffer(repeated, at: nil, options: [.interrupts, .loops]) }
        }
        return true
    }

    /// Silences everything, until `resume()`, which has what repeats begin again.
    func suspend() {
        isSuspended = true
        rest()
    }

    func resume() {
        isSuspended = false
        restart()
    }

    /// The system stopped the engine: whatever repeats begins again.
    func restart() {
        guard !isSuspended, banks.values.joined().contains(where: { $0.repeated != nil }) else { return }
        _ = run()
    }

    private func rest() {
        for voice in banks.values.joined() where voice.repeated == nil && voice.isBusy(at: now()) { silence(voice) }
        engine.pause()
    }

    /// Lets the engine, and the audio hardware with it, rest once nothing
    /// has sounded for a while.
    private func restLater() {
        guard !isRestDue else { return }
        isRestDue = true
        queue.asyncAfter(deadline: .now() + Self.restsAfter) { [weak self] in
            guard let self else { return }
            isRestDue = false
            guard engine.isRunning else { return }
            let time = now()
            if banks.values.joined().contains(where: { $0.endsAt > time - Self.restsAfter }) { restLater() } else { rest() }
        }
    }

    private func fadeLater() {
        guard !isFading else { return }
        isFading = true
        queue.asyncAfter(deadline: .now() + Self.fadeStep) { [weak self] in
            guard let self else { return }
            isFading = false
            if stepFades() { fadeLater() }
        }
    }

    /// Turns down what fades and stops it at the end; whether anything still fades.
    @discardableResult
    func stepFades() -> Bool {
        let time = now()
        var isMore = false
        for voice in banks.values.joined() {
            guard let fade = voice.fade else { continue }
            if time - fade.start >= fade.duration || !voice.isBusy(at: time) {
                silence(voice)
            } else {
                setVolume(of: voice, at: time)
                isMore = true
            }
        }
        return isMore
    }
}
#endif
