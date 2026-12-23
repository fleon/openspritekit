import CAndroidShell
import CAndroidAudio
import Foundation
import ShellCore

/// One sound effect, decoded once and kept, with a few voices so quick
/// repeats overlap rather than cutting one another off — the same shape as
/// the Apple build's pool of `AVAudioPlayer`s.
///
/// A voice is an `SDL_AudioStream` bound to the device. Playing means
/// clearing it and putting the whole clip in again, which is what
/// `player.currentTime = 0` does there. SDL gives two things the game needs
/// for free: a gain per stream, and a frequency ratio, which is how
/// a game varies a sound's pitch.
final class SoundPool {
    private final class Voice {
        let stream: OpaquePointer
        /// How loud its last play is, of the sound's own volume.
        var share: Float = 1

        init(stream: OpaquePointer) {
            self.stream = stream
        }
    }

    private let pcm: [UInt8]
    /// How long the sound plays as recorded.
    let duration: TimeInterval
    private var voices: [Voice] = []
    private var next = 0
    private let volume: Float
    private var level: Float

    init?(wav: Data, device: SDL_AudioDeviceID, voices count: Int, volume: Float, level: Float) {
        var spec = SDL_AudioSpec()
        var buffer: UnsafeMutablePointer<UInt8>?
        var length: UInt32 = 0
        let loaded: Bool = wav.withUnsafeBytes { raw in
            guard let base = raw.baseAddress, let io = SDL_IOFromConstMem(base, raw.count) else { return false }
            return SDL_LoadWAV_IO(io, true, &spec, &buffer, &length)
        }
        guard loaded, let buffer, length > 0 else { return nil }
        self.volume = volume
        self.level = level
        pcm = Array(UnsafeBufferPointer(start: buffer, count: Int(length)))
        SDL_free(buffer)
        // SDL_AUDIO_BITSIZE: the format's low byte is its sample's bits.
        let frameBytes = Int(UInt32(spec.format.rawValue) & 0xFF) / 8 * Int(spec.channels)
        duration = frameBytes > 0 && spec.freq > 0 ? TimeInterval(pcm.count / frameBytes) / TimeInterval(spec.freq) : 0

        var source = spec
        var destination = SDL_AudioSpec(format: SKA_AUDIO_FORMAT, channels: spec.channels, freq: spec.freq)
        for _ in 0..<count {
            guard let stream = SDL_CreateAudioStream(&source, &destination) else { continue }
            SDL_SetAudioStreamGain(stream, volume * level)
            SDL_BindAudioStream(device, stream)
            voices.append(Voice(stream: stream))
        }
        guard !voices.isEmpty else { return nil }
    }

    deinit {
        for voice in voices { SDL_DestroyAudioStream(voice.stream) }
    }

    /// Plays on the next voice round the pool, at `rate` (1 as recorded) and
    /// `share` of its own volume.
    func play(rate: Float, share: Float) {
        guard !voices.isEmpty else { return }
        let voice = voices[next]
        next = (next + 1) % voices.count
        SDL_ClearAudioStream(voice.stream)
        SDL_SetAudioStreamFrequencyRatio(voice.stream, rate)
        voice.share = share
        SDL_SetAudioStreamGain(voice.stream, volume * share * level)
        pcm.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return }
            SDL_PutAudioStreamData(voice.stream, base, Int32(raw.count))
        }
    }

    /// `level` times its own volume, in what's playing too.
    func setLevel(_ level: Float) {
        self.level = level
        for voice in voices { SDL_SetAudioStreamGain(voice.stream, volume * voice.share * level) }
    }
}
