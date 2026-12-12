import Foundation

/// Purchases through the web page's store behind `BillingBackend`: the page
/// around a game built for the web (a store's, such as Wavedash's) sells
/// its products, and says what the player owns (`PlatformChannel.page`,
/// its `store` service).
///
/// The page decides nothing about the game; it only answers, each answer an
/// event (`Web/README.md`, "Stores and game services"):
///
///   - `store.start {products}` and `store.prices`: `prices {prices}`, each
///     product's price as the store shows it, for those it sells; and
///     `owned {ok, owned, dates, bought}`, the products the player owns (and
///     when each was bought, in milliseconds since 1970, where the store
///     says), and any just bought, which count even where the list is
///     unknown (`ok: false`).
///   - `store.purchase {productId, request}`: `owned` once the purchase is
///     the player's, then `purchased {request, result}`, `result` being
///     `purchased`, `pending`, `cancelled` or `failed`.
///   - `store.restore {request}`: `owned`, then `restored {request}`.
///
/// The page may send `owned` at any time (a purchase made from the store's
/// own page while the game runs). **Owned** is what the page last said with
/// `ok`: one that can't say (offline, signed out) sends `ok: false`, which
/// changes nothing, so going offline never reads as a refund.
///
/// Consumables aren't sold through a page yet: buying one fails.
public final class PageBilling: BillingBackend {
    private static let service = "store"
    /// How long a restore waits for the page before it gives up.
    private static let restoreTimeout: TimeInterval = 30

    private let channel: PlatformChannel
    private let productIDs: [String]
    /// Products bought to be used up rather than owned: refused.
    public let consumables: Set<String>
    private var prices: [String: String] = [:]
    private var owned: Set<String> = []
    private var dates: [String: Date] = [:]
    private var changed: (() -> Void)?
    private let purchases = RequestTable<BillingResult>(ifAbandoned: .failed)
    private let restores = RequestTable<Bool>(ifAbandoned: false)

    /// Whether the page has said what's owned yet.
    public private(set) var knowsOwnedProducts = false
    /// Whether the page has said the prices yet.
    public private(set) var knowsFreeProducts = false

    public init(channel: PlatformChannel, products: [String], consumables: Set<String> = []) {
        self.channel = channel
        productIDs = products
        self.consumables = consumables
        channel.on(Self.service) { [weak self] event, body in self?.handle(event, body) }
    }

    // MARK: - BillingBackend

    public var displayPrice: String? { productIDs.lazy.compactMap { self.prices[$0] }.first }

    public func price(of productID: String) -> String? { prices[productID] }

    public var ownedProducts: Set<String> { owned.subtracting(consumables) }

    /// Nothing is free in a page's store.
    public var freeProducts: Set<String> { [] }

    public var purchaseDates: [String: Date] { dates.filter { owned.contains($0.key) } }

    public func start(changed: @escaping () -> Void) {
        self.changed = changed
        channel.call("store.start", ["products": productIDs])
    }

    public func reloadPrices() {
        guard changed != nil, productIDs.contains(where: { prices[$0] == nil }) else { return }
        channel.call("store.prices")
    }

    @MainActor
    public func purchase(_ productID: String) async -> BillingResult {
        if ownedProducts.contains(productID) { return .purchased }
        guard !consumables.contains(productID), productIDs.contains(productID) else { return .failed }
        return await purchases.send { request in
            channel.call("store.purchase", ["productId": productID, "request": request])
            return nil
        }
    }

    @MainActor
    public func restore() async -> Bool {
        await restores.send(timeout: (Self.restoreTimeout, false)) { request in
            channel.call("store.restore", ["request": request])
            return nil
        }
    }

    // MARK: - Events

    private func handle(_ event: String, _ body: PlatformChannel.Message) {
        switch event {
        case "prices":
            let said = body["prices"] as? [String: String] ?? [:]
            for id in productIDs {
                if let price = said[id] { prices[id] = price }
            }
            knowsFreeProducts = true
            changed?()
        case "owned":
            // Just bought, whatever the store's list says yet.
            let bought = Set(body["bought"] as? [String] ?? []).intersection(productIDs)
            guard body.bool("ok") == true else {
                // The list is unknown: only the purchase is news.
                guard !bought.isSubset(of: owned) else { return }
                owned.formUnion(bought)
                changed?()
                return
            }
            let said = Set(body["owned"] as? [String] ?? []).intersection(productIDs).union(bought)
            let times = body["dates"] as? [String: Any] ?? [:]
            for (id, value) in times {
                guard let milliseconds = (value as? NSNumber)?.doubleValue else { continue }
                let date = Date(timeIntervalSince1970: milliseconds / 1000)
                dates[id] = min(dates[id] ?? date, date)
            }
            owned = said
            knowsOwnedProducts = true
            changed?()
        case "purchased":
            guard let request = body.int("request") else { return }
            let result: BillingResult = switch body["result"] as? String {
            case "purchased": .purchased
            case "pending": .pending
            case "cancelled": .cancelled
            default: .failed
            }
            purchases.finish(id: request, result)
        case "restored":
            guard let request = body.int("request") else { return }
            restores.finish(id: request, !ownedProducts.isEmpty)
        default:
            break
        }
    }
}
