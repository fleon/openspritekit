#if !SPRITEKIT_SHIM
import AVFoundation
import Foundation
import PlatformCore
import PlatformServices
import UIKit

/// `AudioBackend` on iPhone, iPad, Apple TV and the Mac.
///
/// Sounds play from pools of `AVAudioPlayer`s, so quick repeats overlap;
/// a sound on a voice of its own gets a player of its own, let go once it
/// ends. Music streams from its file through an `AVAudioEngine`: a track
/// plays its intro once, then repeats its loop section seamlessly, and
/// tracks crossfade on player nodes of their own (`MusicDeck`).
///
/// Starting, stopping and preparing an `AVAudioPlayer` each hold their
/// thread for several milliseconds (they wait for the system's audio
/// server), a frame or more of a game's. So once its file is open, a player
/// is used only on `soundQueue`, in the order of the calls.
///
/// It looks after the system's side itself: an ambient session, and picking
/// the soundtrack up where it was after an interruption, a route change or
/// the app's time in the background, which stop the engine.
///
/// Ambient mixes with other apps' audio, so the player's own music keeps
/// playing under the game's, no other app's playback interrupts it, and the
/// Ring/Silent switch silences it as it does every game. The system still
/// silences it for a call, Siri or an alarm; the soundtrack comes back as
/// they end, or at the latest as the app is next active.
public final class AppleAudioBackend: AudioBackend {
    private static let fadeStep: TimeInterval = 1.0 / 60

    private let bundle: Bundle
    private let soundExtensions: [String]
    private let musicExtensions: [String]

    private let openPlayer: (URL) throws -> AVAudioPlayer
    private let soundQueue = DispatchQueue(label: "\(Bundle.main.bundleIdentifier ?? "app").sounds", qos: .userInteractive)
    private var pools: [String: SoundPool] = [:]
    private var voices: [AudioVoice: SoundVoice] = [:]
    private var nextVoice = 0
    private var soundLevel: Float = 1

    private let engine = AVAudioEngine()
    /// Player nodes for the soundtrack: the current track's and any still
    /// fading out; idle ones are reused.
    private var decks: [MusicDeck] = []
    private var currentDeck: MusicDeck?
    private var currentTrack: String?
    private var musicVolume: Float = 1
    private var musicFade: TimeInterval = 0
    private var fadeTimer: Timer?
    /// The app is in the background: music waits for `resume()`.
    private var isInBackground = false
    private let sessionQueue = DispatchQueue(label: "\(Bundle.main.bundleIdentifier ?? "app").audio-session", qos: .userInitiated)
    private let observers = ObserverBag()

    /// Starts an ambient session and listens for what stops the engine.
    /// Files are looked for in `bundle` with each extension in turn.
    public convenience init(bundle: Bundle = .main, soundExtensions: [String] = ["wav"], musicExtensions: [String] = ["m4a", "mp3"]) {
        self.init(bundle: bundle, soundExtensions: soundExtensions, musicExtensions: musicExtensions) { try AVAudioPlayer(contentsOf: $0) }
    }

    /// Opens its sounds with `openPlayer`, for a test to hand it players of its own.
    init(bundle: Bundle, soundExtensions: [String], musicExtensions: [String], openPlayer: @escaping (URL) throws -> AVAudioPlayer) {
        self.openPlayer = openPlayer
        self.bundle = bundle
        self.soundExtensions = soundExtensions
        self.musicExtensions = musicExtensions
        sessionQueue.async {
            try? AVAudioSession.sharedInstance().setCategory(.ambient)
        }
        activateSession()
        observe()
    }

    private func observe() {
        func on(_ name: Notification.Name, _ object: Any? = nil, _ run: @escaping (AppleAudioBackend, Notification) -> Void) {
            observers.observe(name, object: object, queue: .main) { [weak self] notification in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    run(self, notification)
                }
            }
        }
        on(AVAudioSession.interruptionNotification) { backend, notification in
            let info = notification.userInfo ?? [:]
            guard (info[AVAudioSessionInterruptionTypeKey] as? UInt).flatMap(AVAudioSession.InterruptionType.init) == .began else {
                backend.activateSession(thenRestart: true)
                return
            }
            // An interruption that came while the app was suspended is told
            // as it comes back, long over: pausing for it would keep the
            // soundtrack quiet with no end to come.
            guard info[AVAudioSessionInterruptionReasonKey] as? UInt != AVAudioSession.InterruptionReason.appWasSuspended.rawValue,
                  info[AVAudioSessionInterruptionWasSuspendedKey] as? Bool != true else { return }
            backend.musicStopped(pausing: true)
        }
        on(.AVAudioEngineConfigurationChange, engine) { backend, _ in
            backend.musicStopped(pausing: false)
            backend.restartMusic()
        }
        on(UIApplication.didEnterBackgroundNotification) { backend, _ in backend.suspend() }
        // Active rather than entering the foreground: the app may play only
        // once it's active, and it's active again too after an interruption
        // that never said it ended (Siri, a call declined).
        on(UIApplication.didBecomeActiveNotification) { backend, _ in backend.resume() }
    }

    /// Activates the session (again, after an interruption ended it) off the
    /// main thread, then picks the soundtrack up if `thenRestart`.
    private func activateSession(thenRestart: Bool = false) {
        sessionQueue.async { [weak self] in
            try? AVAudioSession.sharedInstance().setActive(true)
            guard thenRestart else { return }
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self?.restartMusic() }
            }
        }
    }

    private func url(of name: String, _ extensions: [String]) -> URL? {
        AudioManager.url(of: name, extensions: extensions, in: bundle)
    }

    // MARK: Sounds

    public func prepareSounds(_ names: [String], poolSize: Int, volume: Float) {
        for name in names where pools[name] == nil {
            guard let url = url(of: name, soundExtensions) else { continue }
            let players = (0..<max(1, poolSize)).compactMap { _ in try? openPlayer(url) }
            guard let first = players.first else { continue }
            pools[name] = SoundPool(url: url, volume: volume, duration: first.duration, players: players)
            let heard = volume * soundLevel
            soundQueue.async {
                for player in players {
                    player.volume = heard
                    player.prepareToPlay()
                }
            }
        }
    }

    public func setSoundLevel(_ level: Float) {
        soundLevel = level
        let players = pools.values.flatMap { pool in zip(pool.players, pool.shares).map { ($0, pool.volume * $1 * level) } }
            + voices.values.map { ($0.player, $0.volume * level) }
        soundQueue.async {
            for (player, volume) in players { player.volume = volume }
        }
    }

    public func duration(ofSound name: String) -> TimeInterval? {
        pools[name]?.duration
    }

    public func play(sound name: String, rate: Float) {
        play(sound: name, rate: rate, volume: 1, pan: 0)
    }

    public func play(sound name: String, rate: Float, volume: Float, pan: Float) {
        guard let pool = pools[name] else { return }
        let turn = pool.nextTurn()
        let heard = pool.volume * volume * soundLevel
        pool.shares[turn.index] = volume
        soundQueue.async {
            // A later play has taken this player since: it would cut this
            // one off as it started. So however far the queue is behind,
            // no more plays of a sound wait than it has players.
            guard pool.isLatest(turn) else { return }
            let player = pool.players[turn.index]
            player.currentTime = 0
            Self.set(rate, on: player)
            // It still has the volume and place of its last play.
            if player.volume != heard { player.volume = heard }
            if player.pan != pan { player.pan = pan }
            player.play()
        }
    }

    public func play(sound name: String, rate: Float, looping: Bool) -> AudioVoice? {
        guard let pool = pools[name], let player = try? openPlayer(pool.url) else { return nil }
        nextVoice += 1
        let voice = AudioVoice(id: nextVoice)
        // Let go of the player on the next turn of the run loop: released
        // as it reports its end, its own end-of-playback message would reach
        // a freed player.
        let finisher = VoiceFinisher { [weak self] in
            DispatchQueue.main.async {
                MainActor.assumeIsolated { _ = self?.voices.removeValue(forKey: voice) }
            }
        }
        voices[voice] = SoundVoice(player: player, volume: pool.volume, finisher: finisher)
        let heard = pool.volume * soundLevel
        soundQueue.async {
            player.volume = heard
            player.numberOfLoops = looping ? -1 : 0
            Self.set(rate, on: player)
            player.delegate = finisher
            player.play()
        }
        return voice
    }

    public func stop(_ voice: AudioVoice, over fade: TimeInterval) {
        guard let sound = voices.removeValue(forKey: voice) else { return }
        soundQueue.async { [soundQueue] in
            sound.player.delegate = nil
            guard fade > 0 else {
                sound.stop()
                return
            }
            sound.player.setVolume(0, fadeDuration: fade)
            soundQueue.asyncAfter(deadline: .now() + fade) { sound.stop() }
        }
    }

    /// A player plays at another rate only once it's been told it may, before it prepares.
    nonisolated private static func set(_ rate: Float, on player: AVAudioPlayer) {
        guard rate != 1 || player.enableRate else { return }
        if !player.enableRate {
            player.enableRate = true
            player.prepareToPlay()
        }
        player.rate = rate
    }

    // MARK: Music

    public func playMusic(_ track: String?, loop: MusicLoop?, volume: Float, over fade: TimeInterval) {
        musicVolume = volume
        musicFade = fade
        if track == currentTrack {
            guard let deck = currentDeck else { return }
            if deck.isPlaying {
                self.fade(deck, to: volume, over: fade)
            } else if startEngine() {
                startPlaying(deck)
            }
            return
        }
        let old = currentDeck
        currentDeck = nil
        currentTrack = track
        if let old {
            if old.isPlaying {
                self.fade(old, to: 0, over: fade)
            } else {
                old.release()
            }
        }
        guard let track, let deck = prepareDeck(for: track, loop: loop) else {
            pauseEngineIfIdle()
            return
        }
        currentDeck = deck
        if startEngine() { startPlaying(deck) }
    }

    public func suspend() {
        isInBackground = true
        musicStopped(pausing: true)
    }

    public func resume() {
        isInBackground = false
        activateSession(thenRestart: true)
    }

    /// Plays the current track again if the engine stopped under it.
    private func restartMusic() {
        if let currentDeck, startEngine(), !currentDeck.isPlaying { startPlaying(currentDeck) }
    }

    /// Opens `track` on an idle deck (or a new one) and queues it from its start.
    private func prepareDeck(for track: String, loop: MusicLoop?) -> MusicDeck? {
        guard let url = url(of: track, musicExtensions), let file = try? AVAudioFile(forReading: url) else { return nil }
        let deck = decks.first(where: \.isIdle) ?? {
            let deck = MusicDeck()
            engine.attach(deck.node)
            decks.append(deck)
            return deck
        }()
        if engine.outputConnectionPoints(for: deck.node, outputBus: 0).isEmpty || deck.node.outputFormat(forBus: 0) != file.processingFormat {
            engine.connect(deck.node, to: engine.mainMixerNode, format: file.processingFormat)
        }
        var frames: Range<AVAudioFramePosition>?
        if let loop {
            let end = min(loop.end, file.length)
            frames = 0 <= loop.start && loop.start < end ? loop.start..<end : 0..<file.length
        }
        deck.load(file, loop: frames)
        return deck
    }

    private func startPlaying(_ deck: MusicDeck) {
        deck.node.volume = 0
        deck.node.play()
        deck.isPlaying = true
        fade(deck, to: musicVolume, over: musicFade)
    }

    /// Starts the engine if it isn't running. Tracks that were playing when it
    /// stopped (an interruption, a route change, the app in the background)
    /// are queued again from where they were: a stop clears the players.
    private func startEngine() -> Bool {
        guard !isInBackground else { return false }
        guard !engine.isRunning else {
            // Still running: the players kept their place.
            for deck in decks { deck.resumeFrame = nil }
            return true
        }
        let playing = decks.filter(\.isPlaying)
        for deck in playing { deck.queue(from: deck.resumeFrame ?? deck.restartFrame) }
        do {
            try engine.start()
        } catch {
            return false
        }
        for deck in playing {
            deck.resumeFrame = nil
            deck.node.play()
        }
        return true
    }

    /// Notes where each track is when the engine stops; tracks fading out are
    /// dropped. `pausing` pauses the engine here (an interruption began, or
    /// the app went to the background); otherwise the system already stopped it.
    private func musicStopped(pausing: Bool) {
        let now = mach_absolute_time()
        for deck in decks where deck.isPlaying {
            if deck !== currentDeck {
                deck.release()
            } else if engine.isRunning || deck.resumeFrame == nil {
                // Once stopped, the first estimate is the closest.
                deck.resumeFrame = deck.frame(at: now)
            }
        }
        if pausing { engine.pause() }
    }

    /// Pauses the engine (and the audio hardware) while no track is loaded.
    private func pauseEngineIfIdle() {
        if engine.isRunning, decks.allSatisfy(\.isIdle) { engine.pause() }
    }

    private func fade(_ deck: MusicDeck, to volume: Float, over duration: TimeInterval) {
        deck.fade = MusicDeck.Fade(from: deck.node.volume, to: volume, start: ProcessInfo.processInfo.systemUptime, duration: duration)
        stepFades()
        guard fadeTimer == nil, decks.contains(where: { $0.fade != nil }) else { return }
        fadeTimer = Timer.scheduledTimer(withTimeInterval: Self.fadeStep, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.stepFades() }
        }
    }

    /// Linear volume ramps; a track that faded out is stopped.
    private func stepFades() {
        let now = ProcessInfo.processInfo.systemUptime
        for deck in decks {
            guard let fade = deck.fade else { continue }
            let progress = fade.duration > 0 ? CGFloat((now - fade.start) / fade.duration).clamp(0, 1) : 1
            deck.node.volume = Float(progress.lerp(CGFloat(fade.from), CGFloat(fade.to)))
            deck.noteTime()
            guard progress == 1 else { continue }
            deck.fade = nil
            if deck !== currentDeck { deck.release() }
        }
        if decks.allSatisfy({ $0.fade == nil }) {
            fadeTimer?.invalidate()
            fadeTimer = nil
            pauseEngineIfIdle()
        }
    }
}

/// A sound's players, taken in turn. The main thread hands out the turns;
/// the players are the sound queue's, and `shares` the main thread's.
nonisolated private final class SoundPool: @unchecked Sendable {
    /// One play: the player it takes, and its number among that player's.
    struct Turn {
        let index: Int
        let number: Int
    }

    let url: URL
    let volume: Float
    let duration: TimeInterval
    let players: [AVAudioPlayer]
    /// How loud each player's last play is, of the sound's own volume.
    var shares: [Float]
    private let turns: Locked<(next: Int, taken: [Int])>

    init(url: URL, volume: Float, duration: TimeInterval, players: [AVAudioPlayer]) {
        self.url = url
        self.volume = volume
        self.duration = duration
        self.players = players
        shares = Array(repeating: 1, count: players.count)
        turns = Locked((0, Array(repeating: 0, count: players.count)))
    }

    func nextTurn() -> Turn {
        turns.withLock { turns in
            let index = turns.next
            turns.next = (index + 1) % turns.taken.count
            turns.taken[index] += 1
            return Turn(index: index, number: turns.taken[index])
        }
    }

    /// No later play has taken the turn's player.
    func isLatest(_ turn: Turn) -> Bool {
        turns.withLock { $0.taken[turn.index] == turn.number }
    }
}

/// A sound on a player of its own, and the delegate that hears its end.
nonisolated private final class SoundVoice: @unchecked Sendable {
    let player: AVAudioPlayer
    /// The sound's own, before the level of them all.
    let volume: Float
    let finisher: VoiceFinisher

    init(player: AVAudioPlayer, volume: Float, finisher: VoiceFinisher) {
        self.player = player
        self.volume = volume
        self.finisher = finisher
    }

    /// Stops the player, and lets go of it and its delegate on the main
    /// thread, which may be telling them of its end meanwhile.
    func stop() {
        player.stop()
        DispatchQueue.main.async { withExtendedLifetime(self) {} }
    }
}

/// A voice's `AVAudioPlayerDelegate`: says when it has played to the end.
private final class VoiceFinisher: NSObject, AVAudioPlayerDelegate {
    private let finished: @Sendable () -> Void

    init(_ finished: @escaping @Sendable () -> Void) {
        self.finished = finished
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        finished()
    }

    nonisolated func audioPlayerDecodeErrorDidOccur(_ player: AVAudioPlayer, error: Error?) {
        finished()
    }
}
#endif
