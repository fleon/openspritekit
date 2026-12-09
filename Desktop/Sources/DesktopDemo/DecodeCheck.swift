import CAndroidAudio
import Foundation

/// `-DecodeCheck <file>`: decodes a music file whole through the shell's
/// decoder, then seeks to its second second, and prints what it found: the
/// soundtrack's path, checked without an audio device (CI has none).
enum DecodeCheck {
    static func run(_ path: String) -> Int32 {
        guard let decoder = ska_audio_open_path(path) else {
            print("decode: \(path) wouldn't open")
            return 1
        }
        defer { ska_audio_close(decoder) }
        let rate = ska_audio_sample_rate(decoder)
        let channels = Int(ska_audio_channels(decoder))
        let chunk: Int64 = 4096
        var buffer = [Int16](repeating: 0, count: Int(chunk) * channels)
        var total: Int64 = 0
        var peak = 0
        while true {
            let read = buffer.withUnsafeMutableBufferPointer { ska_audio_read(decoder, $0.baseAddress, chunk, nil) }
            if read == 0 { break }
            total += read
            for sample in buffer[0 ..< Int(read) * channels] { peak = max(peak, abs(Int(sample))) }
        }
        print("decode: \(rate) Hz, \(channels) ch, \(total) frames (\(String(format: "%.3f", Double(total) / Double(max(rate, 1)))) s), container says \(ska_audio_duration_us(decoder)) us, peak \(peak)")

        // The music's own frames, the encoder's priming and padding trimmed,
        // as the container counts them.
        let expected = ska_audio_duration_us(decoder) * Int64(rate) / 1_000_000
        let exact = abs(total - expected) <= 1
        print("decode: \(exact ? "exactly" : "NOT") the container's \(expected) frames")

        let target = Int64(rate)
        let sought = ska_audio_seek_frame(decoder, target)
        var position: Int64 = -1
        let after = buffer.withUnsafeMutableBufferPointer { ska_audio_read(decoder, $0.baseAddress, chunk, &position) }
        print("decode: seek to frame \(target) \(sought ? "landed" : "failed"), then read \(after) frames from \(position) us; now at frame \(ska_audio_frame(decoder))")
        return total > 0 && peak > 0 && exact && sought && after > 0 ? 0 : 1
    }
}
