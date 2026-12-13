import Foundation

/// Leaderboards through the web page's store behind `LeaderboardsBackend`:
/// the page around a game built for the web (a store's, such as Wavedash's)
/// keeps its scores, under the player its store has signed in
/// (`PlatformChannel.page`, its `leaderboards` service).
///
/// The game speaks Game Center's IDs; the page knows which of them its
/// store keeps, and under what names. Every answer is an event
/// (`Web/README.md`, "Stores and game services"):
///
///   - `leaderboards.submit {items: [{id, score, context}], request}`:
///     `submitted {request, ok, reason?}`, `ok` once every score has
///     arrived.
///   - `leaderboards.load {ids?, request}`: `loaded {request, ok, reason?,
///     items: [{id, title}]}`, the leaderboards the store keeps.
///   - `leaderboards.scores {id, timeSpan, collection, count, request}`:
///     `scores {request, ok, reason?, items: [score], local?: score,
///     total}`, the top `count` scores (none for 0) and the signed-in
///     player's, each score `{rank, score, formattedScore, context, time,
///     playerId, name}`.
///
/// `reason` is `signedOut` (nobody signed in) or `unknown` (a leaderboard
/// the store doesn't keep). The store's own pages show the leaderboards, so
/// there's no dashboard to open from the game. Every request answers within
/// `timeout`.
public final class PageLeaderboards: LeaderboardsBackend {
    private static let service = "leaderboards"
    /// How long a request waits for the page before it fails.
    public static let timeout: TimeInterval = 30

    private typealias Answer = Result<PlatformChannel.Message, LeaderboardError>

    private let channel: PlatformChannel
    private let requests: RequestTable<Answer>

    /// `after` runs a closure later on the game's thread; the default is the
    /// main queue, which the shell drains once a frame.
    public init(
        channel: PlatformChannel,
        after: @escaping (TimeInterval, @escaping () -> Void) -> Void = { delay, work in
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
        }
    ) {
        self.channel = channel
        requests = RequestTable(ifAbandoned: .failure(.failed), after: after)
        channel.on(Self.service) { [weak self] event, body in self?.handle(event, body) }
    }

    @MainActor
    public func submitScore(_ score: Int, context: Int, to ids: [String]) async throws(LeaderboardError) {
        guard !ids.isEmpty else { throw .unknownLeaderboard }
        let items: [[String: Any]] = ids.map { ["id": $0, "score": score, "context": context] }
        _ = try await request("leaderboards.submit", ["items": items]).get()
    }

    @MainActor
    public func loadLeaderboards(_ ids: [String]?) async throws(LeaderboardError) -> [LeaderboardInfo] {
        var arguments: PlatformChannel.Message = [:]
        if let ids { arguments["ids"] = ids }
        let body = try await request("leaderboards.load", arguments).get()
        return (body["items"] as? [PlatformChannel.Message] ?? []).compactMap { item in
            guard let id = item["id"] as? String else { return nil }
            return LeaderboardInfo(id: id, title: item["title"] as? String)
        }
    }

    @MainActor
    public func loadScores(
        _ id: String, timeSpan: LeaderboardTimeSpan, collection: LeaderboardCollection, range: ClosedRange<Int>?
    ) async throws(LeaderboardError) -> LeaderboardScores {
        let body = try await request("leaderboards.scores", [
            "id": id, "timeSpan": timeSpan.rawValue, "collection": collection.rawValue,
            "count": range?.upperBound ?? 0,
        ]).get()
        let loaded = (body["items"] as? [PlatformChannel.Message] ?? []).compactMap(Self.score)
        var entries: [LeaderboardScore] = []
        if let range, range.lowerBound >= 1, range.lowerBound <= loaded.count {
            entries = Array(loaded[(range.lowerBound - 1)..<min(range.upperBound, loaded.count)])
        }
        let total = body.int("total") ?? -1
        return LeaderboardScores(
            local: (body["local"] as? PlatformChannel.Message).flatMap(Self.score),
            entries: entries,
            total: total >= 0 ? total : loaded.count
        )
    }

    public var hasDashboard: Bool { false }

    public func showLeaderboards(_ id: String?, timeSpan: LeaderboardTimeSpan, collection: LeaderboardCollection) {}

    private static func score(_ item: PlatformChannel.Message) -> LeaderboardScore? {
        guard let rank = item.int("rank"), let score = item.int("score") else { return nil }
        return LeaderboardScore(
            rank: rank,
            score: score,
            formattedScore: item["formattedScore"] as? String ?? String(score),
            context: item.int("context") ?? 0,
            date: Date(timeIntervalSince1970: (item.double("time") ?? 0) / 1000),
            playerID: item["playerId"] as? String ?? "",
            playerName: item["name"] as? String ?? ""
        )
    }

    @MainActor
    private func request(_ name: String, _ arguments: PlatformChannel.Message) async -> Answer {
        await requests.send(timeout: (Self.timeout, .failure(.failed))) { request in
            var arguments = arguments
            arguments["request"] = request
            channel.call(name, arguments)
            return nil
        }
    }

    private func handle(_ event: String, _ body: PlatformChannel.Message) {
        switch event {
        case "submitted", "loaded", "scores":
            guard let request = body.int("request") else { return }
            if body.bool("ok") == true {
                requests.finish(id: request, .success(body))
            } else {
                let error: LeaderboardError = switch body["reason"] as? String {
                case "signedOut": .signedOut
                case "unknown": .unknownLeaderboard
                default: .failed
                }
                requests.finish(id: request, .failure(error))
            }
        default:
            break
        }
    }
}
