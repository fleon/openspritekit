import Foundation

/// The service a game's achievements and leaderboards go to on this
/// platform: Game Center on Apple platforms, Google Play Games on Android,
/// and on the web the page's own store, if it has one. A game names its
/// Game Center button (and anything else that names the service) after it,
/// so the player sees the name of the service that opens, with no platform
/// check in the game.
public enum GameService: String, Sendable, CaseIterable {
    case gameCenter
    case playGames
    /// The web page's store (`PlatformChannel.page`'s achievements), whose
    /// own pages show them: there's nothing for the game to open.
    case page

    /// The service `GameCenterManager` speaks to where this is built.
    public nonisolated static var current: GameService {
        #if os(WASI)
        .page
        #elseif SPRITEKIT_SHIM
        .playGames
        #else
        .gameCenter
        #endif
    }

    /// Whether the game opens the service's dashboard itself, so it shows
    /// a button for it: not on the web, where the page's store shows the
    /// achievements on its own pages.
    public nonisolated var hasDashboard: Bool { self != .page }
}

extension GameCenterManager {
    /// The service behind this manager on this platform (`GameService.current`).
    public nonisolated var service: GameService { .current }
}
