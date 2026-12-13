import Foundation
import Testing
@testable import PlatformShim

// The web page's store behind the billing and achievements backends, driven
// by the events a page would send (`Web/Host/src/services.ts`): the page
// only answers; what's owned and what's reported is decided here.

/// Stands in for the page: records each call, answers nothing at once.
final class FakePage {
    private(set) var calls: [(name: String, arguments: [String: Any])] = []
    private(set) lazy var channel = PlatformChannel(services: ["store", "achievements", "leaderboards"]) { [unowned self] name, data in
        let arguments = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        self.calls.append((name, arguments))
        return nil
    }

    var names: [String] { calls.map(\.name) }

    func last(_ name: String) -> [String: Any]? { calls.last { $0.name == name }?.arguments }

    func send(_ service: String, _ event: String, _ body: [String: Any] = [:]) {
        var message = body
        message["service"] = service
        message["event"] = event
        channel.deliver(try! JSONSerialization.data(withJSONObject: [message]))
    }

    /// Lets queued tasks run until `name` has been called `times` times.
    func waitFor(_ name: String, times: Int = 1) async {
        for _ in 0..<1000 where names.filter({ $0 == name }).count < times {
            await Task.yield()
        }
    }
}

private let fullGame = "com.example.game.fullgame"
private let coins = "com.example.game.coins"
private let firstLevel = "com.example.game.achievement.first"

@Suite("Page billing")
@MainActor
struct PageBillingTests {
    // MARK: Consumables

    private func consumableBilling(_ page: FakePage) -> (PageBilling, UserDefaults) {
        let defaults = UserDefaults(suiteName: "PageBillingTests.\(UUID().uuidString)")!
        let billing = PageBilling(channel: page.channel, products: [fullGame, coins], consumables: [coins], defaults: defaults)
        return (billing, defaults)
    }

    @Test("A consumable is delivered once, saved, then fulfilled; handed over again it isn't delivered again")
    func consumable() {
        let page = FakePage()
        let (billing, defaults) = consumableBilling(page)
        var saves = 0
        PageBilling.saveNow = { saves += 1 }
        defer { PageBilling.saveNow = nil }
        var delivered: [String] = []
        billing.deliver = { id, quantity in delivered += Array(repeating: id, count: quantity) }
        billing.start {}
        page.send("store", "consumable", ["purchaseId": "p1", "productId": coins, "receipt": "jwt", "purchasedAt": 1_790_000_000_000.0])
        #expect(delivered == [coins])
        #expect(saves == 1)
        #expect(defaults.stringArray(forKey: PageBilling.deliveredKey) == ["p1"])
        #expect(page.last("store.fulfill")?["purchaseId"] as? String == "p1")
        // Handed over again before the page has answered: nothing.
        page.send("store", "consumable", ["purchaseId": "p1", "productId": coins])
        #expect(delivered == [coins])
        #expect(page.names.filter { $0 == "store.fulfill" }.count == 1)
        // Fulfilling failed: still remembered, and only fulfilled when handed over again.
        page.send("store", "fulfilled", ["purchaseId": "p1", "ok": false])
        #expect(defaults.stringArray(forKey: PageBilling.deliveredKey) == ["p1"])
        page.send("store", "consumable", ["purchaseId": "p1", "productId": coins])
        #expect(delivered == [coins])
        #expect(page.names.filter { $0 == "store.fulfill" }.count == 2)
        page.send("store", "fulfilled", ["purchaseId": "p1", "ok": true])
        #expect(defaults.stringArray(forKey: PageBilling.deliveredKey) == [])
        // A late list that still names it changes nothing.
        page.send("store", "consumable", ["purchaseId": "p1", "productId": coins])
        #expect(delivered == [coins])
        #expect(billing.ownedProducts.isEmpty)
    }

    @Test("A consumable delivered before a relaunch is only fulfilled after it")
    func consumableAfterRelaunch() {
        let page = FakePage()
        let (billing, defaults) = consumableBilling(page)
        defaults.set(["p1"], forKey: PageBilling.deliveredKey)
        var delivered: [String] = []
        billing.deliver = { id, _ in delivered.append(id) }
        page.send("store", "consumable", ["purchaseId": "p1", "productId": coins])
        #expect(delivered.isEmpty)
        #expect(page.last("store.fulfill")?["purchaseId"] as? String == "p1")
    }

    @Test("Consumables handed over before the game can take them wait for it")
    func consumableHeld() {
        let page = FakePage()
        let (billing, _) = consumableBilling(page)
        page.send("store", "consumable", ["purchaseId": "p1", "productId": coins])
        page.send("store", "consumable", ["purchaseId": "p2", "productId": coins])
        page.send("store", "consumable", ["purchaseId": "p3", "productId": fullGame])
        #expect(!page.names.contains("store.fulfill"))
        var delivered: [String] = []
        billing.deliver = { id, _ in delivered.append(id) }
        #expect(delivered == [coins, coins])
        #expect(page.calls.filter { $0.name == "store.fulfill" }.compactMap { $0.arguments["purchaseId"] as? String } == ["p1", "p2"])
    }

    @Test("Buying a consumable delivers it before the purchase returns")
    func buyConsumable() async {
        let page = FakePage()
        let (billing, _) = consumableBilling(page)
        var delivered: [String] = []
        billing.deliver = { id, _ in delivered.append(id) }
        billing.start {}
        async let result = billing.purchase(coins)
        await page.waitFor("store.purchase")
        #expect(page.last("store.purchase")?["productId"] as? String == coins)
        page.send("store", "consumable", ["purchaseId": "p1", "productId": coins])
        page.send("store", "purchased", ["request": page.last("store.purchase")?["request"] as? Int ?? 0, "result": "purchased"])
        #expect(await result == .purchased)
        #expect(delivered == [coins])
        // Never owned: bought again, it goes to the page again.
        async let again = billing.purchase(coins)
        await page.waitFor("store.purchase", times: 2)
        page.send("store", "purchased", ["request": page.last("store.purchase")?["request"] as? Int ?? 0, "result": "cancelled"])
        #expect(await again == .cancelled)
    }

    @Test("With confirm, a consumable is delivered and fulfilled only once it says yes")
    func confirmConsumable() async {
        let page = FakePage()
        let (billing, defaults) = consumableBilling(page)
        var shown: [PageBilling.Purchase] = []
        var answer = false
        billing.confirm = { purchase in shown.append(purchase); return answer }
        page.send("store", "consumable", ["purchaseId": "p1", "productId": coins, "receipt": "jwt", "purchasedAt": 1_790_000_000_000.0])
        for _ in 0..<100 where shown.isEmpty { await Task.yield() }
        #expect(shown == [PageBilling.Purchase(id: "p1", productID: coins, receipt: "jwt", date: Date(timeIntervalSince1970: 1_790_000_000))])
        for _ in 0..<100 { await Task.yield() }
        #expect(!page.names.contains("store.fulfill"))
        #expect(defaults.stringArray(forKey: PageBilling.deliveredKey) == nil)
        // Said no: asked again when handed over again, and now yes.
        answer = true
        page.send("store", "consumable", ["purchaseId": "p1", "productId": coins])
        await page.waitFor("store.fulfill")
        #expect(shown.count == 2)
        #expect(defaults.stringArray(forKey: PageBilling.deliveredKey) == ["p1"])
    }

    @Test("Starting asks the page for the products; prices and what's owned come back")
    func start() {
        let page = FakePage()
        let billing = PageBilling(channel: page.channel, products: [fullGame])
        var changes = 0
        billing.start { changes += 1 }
        #expect(page.names == ["store.start"])
        #expect(page.last("store.start")?["products"] as? [String] == [fullGame])
        #expect(!billing.knowsOwnedProducts)
        page.send("store", "prices", ["prices": [fullGame: "$9.99", "other": "$1"]])
        #expect(billing.price(of: fullGame) == "$9.99")
        #expect(billing.displayPrice == "$9.99")
        page.send("store", "owned", ["ok": true, "owned": [fullGame, "unknown"], "dates": [fullGame: 1_790_000_000_000.0]])
        #expect(billing.knowsOwnedProducts)
        #expect(billing.ownedProducts == [fullGame])
        #expect(billing.purchaseDates[fullGame] == Date(timeIntervalSince1970: 1_790_000_000))
        #expect(changes == 2)
    }

    @Test("A page that can't say what's owned changes nothing")
    func unknown() {
        let page = FakePage()
        let billing = PageBilling(channel: page.channel, products: [fullGame])
        billing.start {}
        page.send("store", "owned", ["ok": true, "owned": [fullGame]])
        page.send("store", "owned", ["ok": false])
        #expect(billing.ownedProducts == [fullGame])
        page.send("store", "owned", ["ok": true, "owned": [String]()])
        #expect(billing.ownedProducts.isEmpty)
    }

    @Test("What's just bought counts even where the page can't say what else is owned")
    func bought() {
        let page = FakePage()
        let billing = PageBilling(channel: page.channel, products: [fullGame, "other"])
        var changes = 0
        billing.start { changes += 1 }
        page.send("store", "owned", ["ok": true, "owned": ["other"]])
        page.send("store", "owned", ["ok": false, "bought": [fullGame]])
        #expect(billing.ownedProducts == [fullGame, "other"])
        #expect(changes == 2)
        // Nothing new: no change.
        page.send("store", "owned", ["ok": false, "bought": [fullGame]])
        #expect(changes == 2)
        // A list that hasn't caught up yet still counts the purchase.
        page.send("store", "owned", ["ok": true, "owned": ["other"], "bought": [fullGame]])
        #expect(billing.ownedProducts == [fullGame, "other"])
    }

    @Test("A purchase ends as the page says, owned first")
    func purchase() async {
        let page = FakePage()
        let billing = PageBilling(channel: page.channel, products: [fullGame])
        billing.start {}
        async let result = billing.purchase(fullGame)
        await page.waitFor("store.purchase")
        let request = page.last("store.purchase")?["request"] as? Int
        #expect(page.last("store.purchase")?["productId"] as? String == fullGame)
        page.send("store", "owned", ["ok": true, "owned": [fullGame]])
        page.send("store", "purchased", ["request": request ?? 0, "result": "purchased"])
        #expect(await result == .purchased)
        #expect(billing.ownedProducts == [fullGame])
        // Owned, it isn't bought again.
        #expect(await billing.purchase(fullGame) == .purchased)
        #expect(page.names.filter { $0 == "store.purchase" }.count == 1)
    }

    @Test("A dismissed paywall is cancelled, and a product the page doesn't sell fails")
    func cancelled() async {
        let page = FakePage()
        let billing = PageBilling(channel: page.channel, products: [fullGame])
        billing.start {}
        async let result = billing.purchase(fullGame)
        await page.waitFor("store.purchase")
        page.send("store", "purchased", ["request": page.last("store.purchase")?["request"] as? Int ?? 0, "result": "cancelled"])
        #expect(await result == .cancelled)
        #expect(await billing.purchase("unknown") == .failed)
    }

    @Test("A restore answers once the page has said what's owned")
    func restore() async {
        let page = FakePage()
        let billing = PageBilling(channel: page.channel, products: [fullGame])
        billing.start {}
        async let restored = billing.restore()
        await page.waitFor("store.restore")
        page.send("store", "owned", ["ok": true, "owned": [fullGame]])
        page.send("store", "restored", ["request": page.last("store.restore")?["request"] as? Int ?? 0])
        #expect(await restored)
    }
}

@Suite("Page achievements")
@MainActor
struct PageAchievementsTests {
    @Test("Starting answers once the page says who's signed in")
    func start() {
        let page = FakePage()
        let achievements = PageAchievements(channel: page.channel)
        var answers = 0
        var identities: [GamePlayer?] = []
        achievements.identityChanged = { identities.append($0) }
        achievements.start { answers += 1 }
        #expect(page.names == ["achievements.start"])
        #expect(answers == 0)
        page.send("achievements", "signedIn", ["signedIn": true, "player": ["id": "u1", "name": "Ann"]])
        #expect(answers == 1)
        #expect(achievements.isSignedIn)
        #expect(achievements.player == GamePlayer(id: "u1", name: "Ann"))
        #expect(identities == [GamePlayer(id: "u1", name: "Ann")])
        #expect(!achievements.hasDashboard)
        #expect(achievements.opensDashboard)
    }

    @Test("Signed out, the first answer still lets the launch go on")
    func signedOut() async {
        let page = FakePage()
        let achievements = PageAchievements(channel: page.channel)
        var answers = 0
        achievements.start { answers += 1 }
        page.send("achievements", "signedIn", ["signedIn": false])
        #expect(answers == 1)
        #expect(!achievements.isSignedIn)
        #expect(await achievements.load().isEmpty)
        #expect(await !achievements.report([firstLevel: 100], showingBanners: true))
        #expect(!page.names.contains("achievements.load"))
    }

    @Test("Loads and reports go to the page and come back by request")
    func loadAndReport() async {
        let page = FakePage()
        let achievements = PageAchievements(channel: page.channel)
        achievements.start {}
        page.send("achievements", "signedIn", ["signedIn": true, "player": ["id": "u1", "name": "Ann"]])

        async let loaded = achievements.load()
        await page.waitFor("achievements.load")
        page.send("achievements", "loaded", ["request": page.last("achievements.load")?["request"] as? Int ?? 0, "achieved": [firstLevel: 100]])
        #expect(await loaded == [firstLevel: 100])

        async let reported = achievements.report([firstLevel: 100, "other": 40], showingBanners: true)
        await page.waitFor("achievements.report")
        let call = page.last("achievements.report")
        #expect(call?["progress"] as? [String: Double] == [firstLevel: 100, "other": 40])
        #expect(call?["banners"] as? Bool == true)
        page.send("achievements", "reported", ["request": call?["request"] as? Int ?? 0, "ok": true])
        #expect(await reported)
        #expect(await achievements.reset() == false)
    }
}

private let board = "com.example.game.leaderboard.score"

@Suite("Page leaderboards")
@MainActor
struct PageLeaderboardsTests {
    @Test("A score goes to the page and arrives as it says")
    func submit() async throws {
        let page = FakePage()
        let leaderboards = PageLeaderboards(channel: page.channel)
        async let submitted: Void = leaderboards.submitScore(1500, context: 7, to: [board])
        await page.waitFor("leaderboards.submit")
        let call = try #require(page.last("leaderboards.submit"))
        let items = call["items"] as? [[String: Any]]
        #expect(items?.first?["id"] as? String == board)
        #expect(items?.first?["score"] as? Int == 1500)
        #expect(items?.first?["context"] as? Int == 7)
        page.send("leaderboards", "submitted", ["request": call["request"] as? Int ?? 0, "ok": true])
        try await submitted
        #expect(!leaderboards.hasDashboard)
    }

    @Test("The page's reasons are Game Center's errors")
    func failures() async {
        let page = FakePage()
        let leaderboards = PageLeaderboards(channel: page.channel)
        async let signedOut = leaderboards.submit(1, context: 0, to: [board])
        await page.waitFor("leaderboards.submit")
        page.send("leaderboards", "submitted", ["request": page.last("leaderboards.submit")?["request"] as? Int ?? 0, "ok": false, "reason": "signedOut"])
        #expect(await signedOut == false)
        do {
            async let scores = leaderboards.loadScores("other", timeSpan: .allTime, collection: .public, range: 1...10)
            await page.waitFor("leaderboards.scores")
            page.send("leaderboards", "scores", ["request": page.last("leaderboards.scores")?["request"] as? Int ?? 0, "ok": false, "reason": "unknown"])
            _ = try await scores
            Issue.record("loaded an unknown leaderboard")
        } catch {
            #expect(error as? LeaderboardError == .unknownLeaderboard)
        }
    }

    @Test("Leaderboards and scores come back from the page")
    func load() async throws {
        let page = FakePage()
        let leaderboards = PageLeaderboards(channel: page.channel)
        async let infos = leaderboards.loadLeaderboards(nil)
        await page.waitFor("leaderboards.load")
        page.send("leaderboards", "loaded", ["request": page.last("leaderboards.load")?["request"] as? Int ?? 0, "ok": true,
                                              "items": [["id": board, "title": "Score"]]])
        #expect(try await infos == [LeaderboardInfo(id: board, title: "Score")])

        async let scores = leaderboards.loadScores(board, timeSpan: .allTime, collection: .public, range: 2...3)
        await page.waitFor("leaderboards.scores")
        let call = try #require(page.last("leaderboards.scores"))
        #expect(call["count"] as? Int == 3)
        let entry = { (rank: Int, name: String) -> [String: Any] in
            ["rank": rank, "score": 100 - rank, "context": 0, "time": 1_790_000_000_000.0, "playerId": name, "name": name]
        }
        page.send("leaderboards", "scores", ["request": call["request"] as? Int ?? 0, "ok": true,
                                              "items": [entry(1, "a"), entry(2, "b"), entry(3, "c")], "local": entry(2, "b"), "total": 40])
        let loaded = try await scores
        #expect(loaded.entries.map(\.playerName) == ["b", "c"])
        #expect(loaded.local?.rank == 2)
        #expect(loaded.local?.formattedScore == "98")
        #expect(loaded.total == 40)
    }
}
