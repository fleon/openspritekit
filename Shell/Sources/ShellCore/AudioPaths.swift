/// Where the soundtrack and the sound effects sit among the game's files:
/// `audio/Music` and `audio/SFX`, clear of the art at the root, as the
/// game's Gradle project stages them into the APK (and the web build packs
/// them). Every shell's audio finds them here (`AudioAssets`, the web's
/// backend).
nonisolated public enum AudioPaths {
    public static let root = "audio"
    /// The containers a soundtrack may come in, the first one found winning:
    /// AAC in `.m4a`, MP3 or Ogg.
    public static let musicExtensions = ["m4a", "mp3", "ogg"]
    public static let soundExtension = "wav"

    /// Where `name` may be, in the order to look.
    public static func musicCandidates(_ name: String) -> [String] {
        musicExtensions.map { "\(root)/Music/\(name).\($0)" }
    }

    public static func sound(_ name: String) -> String {
        "\(root)/SFX/\(name).\(soundExtension)"
    }
}
