import CAndroidShell
import Foundation
import PlatformServices
import ShellCore

/// `AudioBackend` in a browser: the page's Web Audio (`Host/src/audio.ts`)
/// decodes the game's own files (the sounds and soundtrack the Apple build
/// bundles, at `AudioPaths`: a sound in any container a browser decodes,
/// `.wav`, `.mp3`, `.m4a` or `.ogg`) and plays them.
/// Everything here is bookkeeping: which file a name is, and what the
/// game asked for.
///
/// A browser starts a page's audio only after the player first touches or
/// presses a key: what's asked before then starts on that gesture.
public final class WebAudioBackend: AudioBackend {
    /// Each sound prepared, by name: the file it is, and how loud.
    private var prepared: [String: (path: String, volume: Float)] = [:]

    public init() {}

    public func prepareSounds(_ names: [String], poolSize: Int, volume: Float) {
        var loaded = 0
        for name in names where prepared[name] == nil {
            guard let path = AudioPaths.decodedSoundCandidates(name).first(where: { FileManager.default.fileExists(atPath: $0) }) else {
                Log.error("no sound \(name) in the game's files")
                continue
            }
            Self.withPath(path) { ska_web_audio_load($0, $1) }
            prepared[name] = (path, volume)
            loaded += 1
        }
        Log.info("audio: \(loaded) sounds")
    }

    public func setSoundLevel(_ level: Float) {
        ska_web_audio_sound_level(level)
    }

    public func play(sound name: String, rate: Float) {
        play(sound: name, rate: rate, volume: 1, pan: 0)
    }

    public func play(sound name: String, rate: Float, volume: Float, pan: Float) {
        guard let sound = prepared[name] else { return }
        Self.withPath(sound.path) { _ = ska_web_audio_play($0, $1, rate, sound.volume * volume, pan, 0) }
    }

    public func play(sound name: String, rate: Float, looping: Bool) -> AudioVoice? {
        guard let sound = prepared[name] else { return nil }
        var voice: Int32 = 0
        Self.withPath(sound.path) { voice = ska_web_audio_play($0, $1, rate, sound.volume, 0, looping ? 1 : 0) }
        return voice > 0 ? AudioVoice(id: Int(voice)) : nil
    }

    public func stop(_ voice: AudioVoice, over fade: TimeInterval) {
        ska_web_audio_stop(Int32(voice.id), fade)
    }

    public func duration(ofSound name: String) -> TimeInterval? {
        guard let path = prepared[name]?.path else { return nil }
        var seconds: Double = -1
        Self.withPath(path) { seconds = ska_web_audio_duration($0, $1) }
        return seconds >= 0 ? seconds : nil
    }

    public func playMusic(_ track: String?, loop: MusicLoop?, volume: Float, over fade: TimeInterval) {
        guard let track else {
            ska_web_audio_music(nil, 0, 0, 0, 0, fade)
            return
        }
        let candidates = AudioPaths.musicCandidates(track)
        guard let path = candidates.first(where: { FileManager.default.fileExists(atPath: $0) }) else {
            Log.error("no soundtrack \(track) in the game's files (\(candidates[0]))")
            return
        }
        let loop = loop ?? .wholeTrack
        Self.withPath(path) { ska_web_audio_music($0, $1, Double(loop.start), Double(loop.end), volume, fade) }
    }

    public func suspend() {
        ska_web_audio_suspend(1)
    }

    public func resume() {
        ska_web_audio_suspend(0)
    }

    private static func withPath(_ path: String, _ body: (UnsafePointer<CChar>, Int32) -> Void) {
        path.withCString { body($0, Int32(strlen($0))) }
    }
}
