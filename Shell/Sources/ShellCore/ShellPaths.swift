import CAndroidShell
import Foundation
import SpriteKitShim

/// Where the shell keeps what it unpacks or writes for itself.
nonisolated public enum ShellPaths {
    /// The app's cache: Android's for the app, else a folder of the app's
    /// own in the system's temporary directory.
    public static var cache: String? {
        #if os(Android)
        return SDL_GetAndroidCachePath().map { String(cString: $0) }
        #else
        let folder = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent(AppIdentity.current.key)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder.path
        #endif
    }
}
