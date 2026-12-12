import Foundation

/// Achievements through the web page's store behind `AchievementsBackend`:
/// the page around a game built for the web (a store's, such as Wavedash's)
/// keeps them, under the player its store has signed in
/// (`PlatformChannel.page`, its `achievements` service).
///
/// As with Play Games, the game works out each achievement's percentage
/// from its saved progress and the manager sends what has moved; the page
/// keeps what its store can, by the game's own IDs (a store that only
/// unlocks takes those at 100). Every answer is an event (`Web/README.md`,
/// "Stores and game services"):
///
///   - `achievements.start`: `signedIn {signedIn, player: {id, name}}`, and
///     again whenever the player changes.
///   - `achievements.load {request}`: `loaded {request, achieved}`, the
///     percentage the store holds for each achievement it has.
///   - `achievements.report {request, progress, banners}`:
///     `reported {request, ok}`, `ok` once the store has kept them all.
///
/// The store's own pages show the achievements, so there's no dashboard to
/// open from the game, and a page resets nothing (a store clears its test
/// players' data itself).
public final class PageAchievements: AchievementsBackend {
    private static let service = "achievements"
    /// How long the launch waits for the page to say who's signed in.
    private static let startTimeout: TimeInterval = 5
    /// How long a load or a report waits for the page.
    private static let requestTimeout: TimeInterval = 30

    private let channel: PlatformChannel
    private var answered: (() -> Void)?
    private var hasAnswered = false
    private let loads = RequestTable<[String: Double]>(ifAbandoned: [:])
    private let reports = RequestTable<Bool>(ifAbandoned: false)

    public private(set) var isSignedIn = false
    public private(set) var player: GamePlayer?
    public var playerChanged: ((GamePlayer?) -> Void)?
    /// Also called whenever `player` changes, for what else rides on the
    /// store's sign-in (the stand-in `GKLocalPlayer`): the Game Center
    /// manager takes `playerChanged` for itself.
    public var identityChanged: ((GamePlayer?) -> Void)?

    public init(channel: PlatformChannel) {
        self.channel = channel
        channel.on(Self.service) { [weak self] event, body in self?.handle(event, body) }
    }

    public func start(answered: @escaping () -> Void) {
        self.answered = answered
        channel.call("achievements.start")
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.startTimeout) { [weak self] in
            guard let self, !self.hasAnswered else { return }
            self.hasAnswered = true
            answered()
        }
    }

    @MainActor
    public func load() async -> [String: Double] {
        guard isSignedIn else { return [:] }
        return await loads.send(timeout: (Self.requestTimeout, [:])) { request in
            channel.call("achievements.load", ["request": request])
            return nil
        }
    }

    @MainActor
    public func report(_ progress: [String: Double], showingBanners: Bool) async -> Bool {
        guard isSignedIn else { return false }
        return await reports.send(timeout: (Self.requestTimeout, false)) { request in
            channel.call("achievements.report", ["request": request, "progress": progress, "banners": showingBanners])
            return nil
        }
    }

    public func reset() async -> Bool { false }

    public var hasDashboard: Bool { false }

    public func showDashboard() {}

    public func localPlayer() async -> (name: String, photo: Data?)? {
        player.map { ($0.name, nil) }
    }

    // MARK: - Events

    private func handle(_ event: String, _ body: PlatformChannel.Message) {
        switch event {
        case "signedIn":
            let signedIn = body.bool("signedIn") ?? false
            let said = body["player"] as? [String: Any]
            let player = signedIn ? (said?["id"] as? String).map { GamePlayer(id: $0, name: said?["name"] as? String ?? "") } : nil
            isSignedIn = signedIn
            if player != self.player {
                self.player = player
                playerChanged?(player)
                identityChanged?(player)
            }
            if !signedIn {
                loads.finishAll([:])
                reports.finishAll(false)
            }
            // The first answer lets the launch go on; a later sign-in lets
            // the game catch up.
            if !hasAnswered || signedIn {
                hasAnswered = true
                answered?()
            }
        case "loaded":
            guard let request = body.int("request") else { return }
            let achieved = body["achieved"] as? [String: Any] ?? [:]
            loads.finish(id: request, achieved.compactMapValues { ($0 as? NSNumber)?.doubleValue })
        case "reported":
            guard let request = body.int("request") else { return }
            reports.finish(id: request, body.bool("ok") ?? false)
        default:
            break
        }
    }
}
