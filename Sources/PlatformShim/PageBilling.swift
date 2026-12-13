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
///   - `store.fulfill {purchaseId}`: `fulfilled {purchaseId, ok}`.
///
/// The page may send `owned` at any time (a purchase made from the store's
/// own page while the game runs). **Owned** is what the page last said with
/// `ok`: one that can't say (offline, signed out) sends `ok: false`, which
/// changes nothing, so going offline never reads as a refund.
///
/// **Consumables** are never owned. The page hands each one bought to the
/// game as `consumable {purchaseId, productId, receipt, purchasedAt}`: as
/// it's bought (before its purchase's `purchased`, so it's delivered before
/// `purchase` returns), from the store's own page while the game runs, and
/// again at every start until the game has said it's fulfilled (one bought
/// while the game wasn't running, or one whose fulfilling never got
/// through). Each is handed to `deliver` once, its ID written down
/// (`deliveredKey`) and the saved data kept (`saveNow`) before the page is
/// asked to fulfill it (`store.fulfill`), so a game that stops between the
/// two never grants it twice; once the page says it's fulfilled, the ID is
/// forgotten. Until the game sets `deliver`, nothing is delivered or
/// fulfilled. With `confirm` (a game whose server credits each purchase,
/// from its receipt), nothing is delivered or fulfilled until it says yes;
/// with `confirm` and no `deliver`, the server's credit is the delivery.
public final class PageBilling: BillingBackend {
    /// A consumable the page's store sold: what `confirm` is shown.
    public struct Purchase: Sendable, Equatable {
        /// The store's ID for this purchase, the same each time it's handed
        /// over.
        public var id: String
        public var productID: String
        /// The store's signed proof of it, for a server to check
        /// (Wavedash's `receiptJwt`), where the store gives one.
        public var receipt: String?
        public var date: Date?
    }

    /// The user defaults key of the consumables' purchase IDs delivered and
    /// not yet known fulfilled.
    public static let deliveredKey = "billing.pageDeliveredPurchases"
    /// Keeps the game's saved data now (the web shell's), so a consumable
    /// delivered stays delivered before the page is told it's fulfilled.
    nonisolated(unsafe) public static var saveNow: (() -> Void)?

    private static let service = "store"
    /// How long a restore waits for the page before it gives up.
    private static let restoreTimeout: TimeInterval = 30

    private let channel: PlatformChannel
    private let productIDs: [String]
    /// Products bought to be used up rather than owned.
    public let consumables: Set<String>
    /// Hands the game a consumable bought: the product and how many.
    public var deliver: ((_ productID: String, _ quantity: Int) -> Void)? {
        didSet { deliverHeld() }
    }
    /// Says whether a consumable may be delivered and fulfilled: a game
    /// whose server credits it, from its receipt. Until it says yes, the
    /// purchase stays unfulfilled, and the store hands it over again at the
    /// next start.
    public var confirm: ((Purchase) async -> Bool)? {
        didSet { deliverHeld() }
    }
    private let defaults: UserDefaults
    /// Consumables handed over and not yet delivered, in order.
    private var held: [Purchase] = []
    /// Purchase IDs being confirmed or fulfilled now.
    private var busy: Set<String> = []
    /// Purchase IDs the page has said are fulfilled, this session: a list
    /// of unfulfilled ones asked before then hands them over late.
    private var fulfilled: Set<String> = []
    /// Purchase IDs delivered and not yet known fulfilled (`deliveredKey`).
    private var delivered: Set<String> {
        get { Set(defaults.stringArray(forKey: Self.deliveredKey) ?? []) }
        set { defaults.set(newValue.sorted(), forKey: Self.deliveredKey) }
    }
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

    public init(channel: PlatformChannel, products: [String], consumables: Set<String> = [], defaults: UserDefaults = .standard) {
        self.channel = channel
        productIDs = products
        self.consumables = consumables
        self.defaults = defaults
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
        guard productIDs.contains(productID) else { return .failed }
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
        case "consumable":
            guard let id = body["purchaseId"] as? String, let productID = body["productId"] as? String,
                  consumables.contains(productID), productIDs.contains(productID),
                  !held.contains(where: { $0.id == id }), !busy.contains(id), !fulfilled.contains(id) else { return }
            let date = (body["purchasedAt"] as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue / 1000) }
            held.append(Purchase(id: id, productID: productID, receipt: body["receipt"] as? String, date: date))
            deliverHeld()
        case "fulfilled":
            guard let id = body["purchaseId"] as? String else { return }
            busy.remove(id)
            // Fulfilled (or gone, refunded before it was): never handed over
            // again. Otherwise it is, at the next start.
            if body.bool("ok") == true {
                fulfilled.insert(id)
                delivered.remove(id)
            }
        default:
            break
        }
    }

    // MARK: - Consumables

    /// Delivers what's held, once the game can take it: each purchase once,
    /// whatever the page hands over again, then asks the page to fulfill it.
    private func deliverHeld() {
        guard deliver != nil || confirm != nil else { return }
        let purchases = held
        held = []
        for purchase in purchases {
            busy.insert(purchase.id)
            if delivered.contains(purchase.id) {
                fulfill(purchase)
            } else if let confirm {
                Task { @MainActor [weak self] in
                    let confirmed = await confirm(purchase)
                    guard let self else { return }
                    if confirmed {
                        self.grant(purchase)
                    } else {
                        // Handed over again at the next start.
                        self.busy.remove(purchase.id)
                    }
                }
            } else {
                grant(purchase)
            }
        }
    }

    private func grant(_ purchase: Purchase) {
        deliver?(purchase.productID, 1)
        delivered.insert(purchase.id)
        Self.saveNow?()
        fulfill(purchase)
    }

    private func fulfill(_ purchase: Purchase) {
        channel.call("store.fulfill", ["purchaseId": purchase.id])
    }
}
