// Wavedash (wavedash.com), a store of browser games, as the page's services
// (`services.ts`): its paid content is the game's store, its achievements
// the game's achievements, and its loading screen stands in front of the
// game until it shows. Wavedash puts its SDK in the page as
// `window.Wavedash` before the page's own scripts run
// (https://docs.wavedash.com/sdk/setup):
//
//     import { boot, wavedash } from "./openspritekit.js";
//     boot({
//         container: document.getElementById("game"),
//         services: wavedash({
//             products: {
//                 "com.example.game.fullgame": { content: "full-game", price: "$9.99" },
//                 "com.example.game.coins": { content: "coins-500", price: "$0.99", consumable: true },
//             },
//             achievements: { "com.example.game.achievement.first": "FIRST" },
//             leaderboards: { "com.example.game.leaderboard.score": { name: "score", title: "Score" } },
//         }),
//     });
//
// `wavedash()` is undefined where there's no SDK (the page served anywhere
// else), so the same page runs there as any other.
//
// Purchases are Wavedash's paid content: a product is its offer's content
// identifier, its price the one the offer is set to (Wavedash sells in US
// dollars, and its SDK doesn't say). A durable is owned for good once
// bought: what's owned is `getEntitlements()`, asked as the game starts, on
// a restore and whenever a purchase completes anywhere (the game's paywall,
// the store's page, a gift). A consumable is never owned: each one bought
// goes to the game (`consumable`, with its purchase ID and signed receipt)
// as `PurchaseCompleted` says, and every one still unfulfilled
// (`getUnfulfilledPurchases()`) as the game starts and on a restore; the
// game delivers it once and then asks for it to be fulfilled
// (`store.fulfill`, `fulfillPurchase`), until which Wavedash hands it over
// again at every launch.
//
// Saved data goes to the player's cloud saves (one file), after each save the
// game makes but at most every `saveInterval`, and at once as the page hides:
// each build's page has an origin of its own, so the browser's copy is gone
// with the next build, and the cloud's copy is what the next build starts
// from. A player not signed in keeps the browser's copy alone.
//
// Leaderboards are Wavedash's by the names given, each made the first time
// it's asked for (`getOrCreateLeaderboard`: made by the team's own player in
// a playtest, it shows on the game's page; made by anyone else, it's
// hidden until the team shows it), each keeping a player's best score. Its
// game page shows them; the game only submits, and may load them.
//
// Achievements unlock once the game reports them at 100%: Wavedash's have no
// progress. The achievements service also says who the player is, which a
// game with none may ask for alone (`player: true`). Its stats and achievements load a moment after the page does,
// and until then it drops what it's told, so loads and reports wait for
// them.

import type { PageServices, ServiceEmit } from "./services.js";

/** What this needs of Wavedash's SDK (`@wvdsh/sdk-js`'s `WavedashSDK`). */
interface WavedashLeaderboard { id: string; name?: string; totalEntries?: number }
interface WavedashEntry {
    userId?: string;
    username?: string;
    score?: number;
    globalRank?: number;
    timestamp?: number;
    metadata?: Record<string, unknown>;
}
interface WavedashResponse<T> { success: boolean; data?: T; message?: string }
interface WavedashPurchase {
    purchaseId?: string;
    contentIdentifier?: string;
    type?: string;
    fulfilled?: boolean;
    purchasedAt?: number | string;
    receiptJwt?: string;
}
interface WavedashSDK {
    readonly initialized?: boolean;
    readonly Events?: { PURCHASE_COMPLETED?: string };
    init(config?: { debug?: boolean }): boolean;
    updateLoadProgressZeroToOne(progress: number): void;
    on(event: string, listener: (payload: unknown) => void): unknown;
    getUser?(): { id?: string; username?: string } | null | undefined;
    getEntitlements(): Promise<WavedashResponse<string[]>>;
    triggerPaywall(contentIdentifier: string): Promise<WavedashResponse<boolean>>;
    fulfillPurchase?(purchaseId: string): Promise<WavedashResponse<{ status?: string }>>;
    getUnfulfilledPurchases?(): Promise<WavedashResponse<WavedashPurchase[]>>;
    getAchievement(identifier: string): boolean;
    setAchievement(identifier: string, storeNow?: boolean): boolean;
    storeStats(): boolean;
    copyLink?(url: string): Promise<boolean>;
    getOrCreateLeaderboard?(name: string, sortOrder: number, displayType: number): Promise<WavedashResponse<WavedashLeaderboard>>;
    uploadLeaderboardScore?(id: string, score: number, keepBest: boolean, ugcId?: string, metadata?: Record<string, number>):
        Promise<WavedashResponse<unknown>>;
    listLeaderboardEntries?(id: string, offset: number, limit: number, friendsOnly?: boolean): Promise<WavedashResponse<WavedashEntry[]>>;
    getMyLeaderboardEntries?(id: string): Promise<WavedashResponse<WavedashEntry[]>>;
    writeLocalFile?(path: string, data: Uint8Array): Promise<boolean>;
    readLocalFile?(path: string): Promise<Uint8Array | null>;
    uploadRemoteFile?(path: string): Promise<WavedashResponse<string>>;
    downloadRemoteFile?(path: string): Promise<WavedashResponse<string>>;
}

export interface WavedashBoard { name: string; title?: string; ascending?: boolean }
export interface WavedashProduct { content: string; price: string; consumable?: boolean }

export interface WavedashOptions {
    /** Each product the game sells, by its store ID: the content identifier
     *  of its Wavedash offer, the price it's set to there, as the game shows
     *  it, and whether it's a consumable (else a durable). */
    products?: Record<string, WavedashProduct>;
    /** Each achievement's Wavedash identifier, by the game's ID. One left
     *  out is never sent. */
    achievements?: Record<string, string>;
    /** Each leaderboard's Wavedash name, by the game's ID, its title (for a
     *  game that lists them), and whether a lower score ranks higher. A
     *  score for one left out is never sent; the others in its batch are. */
    leaderboards?: Record<string, WavedashBoard>;
    /** Offers the Wavedash player as the game's signed-in player (its
     *  achievements service, `signedIn`) even with no achievements: for a
     *  game that keys its own server's accounts on its games service's
     *  player, as on Game Center and Play Games. Implied by achievements. */
    player?: boolean;
    /** Keeps the game's saved data in the player's Wavedash cloud saves
     *  (default true): the only copy that outlives a build, since Wavedash
     *  serves each build from an origin of its own. */
    cloudSaves?: boolean;
    /** Wavedash's verbose logging in the console. */
    debug?: boolean;
}

/** How long a consumable's purchase waits for Wavedash's `PurchaseCompleted`
 *  once its paywall says it's bought. */
const consumableWait = 10_000;

/** How long a load or a report waits for Wavedash's achievements, and how often it looks. */
const statsWait = 20_000;
const statsPoll = 250;

/** Where the saved data is kept, and the least time between uploads
 *  (Wavedash takes 30 a minute and 300 an hour from a player). */
const savePath = "openspritekit/saved-data.bin";
const saveInterval = 20_000;

const sleep = (ms: number) => new Promise<void>((resolve) => setTimeout(resolve, ms));

/** Wavedash's services, where its SDK is in the page. */
export function wavedash(options: WavedashOptions = {}): PageServices | undefined {
    const sdk = (globalThis as { Wavedash?: WavedashSDK }).Wavedash;
    return sdk ? new WavedashServices(sdk, options) : undefined;
}

class WavedashServices implements PageServices {
    readonly names: string[];
    readonly cloud?: PageServices["cloud"];
    private emit: ServiceEmit = () => {};
    private readonly products: Record<string, WavedashProduct>;
    private readonly achievements: Record<string, string>;
    private readonly leaderboards: Record<string, WavedashBoard>;
    /** Each leaderboard's Wavedash ID, by its name, once asked for. */
    private readonly boardIDs = new Map<string, Promise<string>>();
    /** When each product was bought, as purchases this session said. */
    private readonly dates: Record<string, number> = {};
    /** Consumables handed to the game this session, by purchase ID. */
    private readonly handed = new Set<string>();
    /** Purchases waiting for a consumable of their content to be handed over. */
    private consumableWaiters: { content: string; resolve: () => void }[] = [];

    constructor(private readonly sdk: WavedashSDK, private readonly options: WavedashOptions) {
        this.products = options.products ?? {};
        this.achievements = options.achievements ?? {};
        this.leaderboards = sdk.getOrCreateLeaderboard ? options.leaderboards ?? {} : {};
        this.names = [
            ...(Object.keys(this.products).length ? ["store"] : []),
            ...(Object.keys(this.achievements).length || options.player ? ["achievements"] : []),
            ...(Object.keys(this.leaderboards).length ? ["leaderboards"] : []),
        ];
        if (options.cloudSaves !== false && sdk.writeLocalFile && sdk.readLocalFile && sdk.uploadRemoteFile && sdk.downloadRemoteFile) {
            this.cloud = new WavedashCloud(sdk);
        }
    }

    connect(emit: ServiceEmit): void {
        this.emit = emit;
        // Whatever the player buys, wherever: ownership has refreshed by now.
        this.sdk.on(this.sdk.Events?.PURCHASE_COMPLETED ?? "PurchaseCompleted", (payload) => {
            const purchase = payload as WavedashPurchase;
            const product = this.product(purchase.contentIdentifier);
            if (!product) return;
            if (this.products[product].consumable) return this.handOver(purchase);
            const time = typeof purchase.purchasedAt === "string" ? Date.parse(purchase.purchasedAt) : purchase.purchasedAt;
            if (typeof time === "number" && Number.isFinite(time)) this.dates[product] = time;
            void this.refreshOwned([product]);
        });
    }

    progress(fraction: number): void {
        this.sdk.updateLoadProgressZeroToOne(Math.min(1, Math.max(0, fraction)));
    }

    shown(): void {
        // Reveals the page from behind Wavedash's loading screen.
        if (!this.sdk.initialized) this.sdk.init({ debug: this.options.debug ?? false });
    }

    /** Copies the link with Wavedash's notice rather than leaving the game, as
     *  Wavedash asks; a new tab where that fails. */
    openURL(url: string): void {
        const open = () => { window.open(url, "_blank", "noopener"); };
        if (!this.sdk.copyLink) return open();
        this.sdk.copyLink(url).then((copied) => { if (!copied) open(); }, open);
    }

    call(name: string, args: Record<string, unknown>): void {
        const request = typeof args.request === "number" ? args.request : 0;
        switch (name) {
            case "store.start":
                this.emitPrices();
                void this.refreshOwned();
                void this.handOverUnfulfilled();
                break;
            case "store.prices":
                this.emitPrices();
                break;
            case "store.purchase":
                void this.purchase(String(args.productId ?? ""), request);
                break;
            case "store.restore":
                void Promise.all([this.refreshOwned(), this.handOverUnfulfilled()])
                    .then(() => this.emit("store", "restored", { request }));
                break;
            case "store.fulfill":
                void this.fulfill(String(args.purchaseId ?? ""));
                break;
            case "achievements.start":
                this.emitPlayer();
                break;
            case "achievements.load":
                void this.load(request);
                break;
            case "achievements.report":
                void this.report(request, (args.progress ?? {}) as Record<string, number>);
                break;
            case "leaderboards.submit":
                void this.submit(request, (args.items ?? []) as { id?: string; score?: number; context?: number }[]);
                break;
            case "leaderboards.load":
                this.loadBoards(request, args.ids as string[] | undefined);
                break;
            case "leaderboards.scores":
                void this.scores(request, String(args.id ?? ""), String(args.timeSpan ?? "allTime"), String(args.collection ?? "public"), Number(args.count ?? 0));
                break;
        }
    }

    // MARK: - The store

    private get hasConsumables(): boolean {
        return Object.values(this.products).some((product) => product.consumable);
    }

    private product(content: string | undefined): string | undefined {
        return Object.entries(this.products).find(([, product]) => product.content === content)?.[0];
    }

    private emitPrices(): void {
        const prices = Object.fromEntries(Object.entries(this.products).map(([id, product]) => [id, product.price]));
        this.emit("store", "prices", { prices });
    }

    /** Says what the player owns; `bought`, just paid for, counts even if
     *  the entitlements haven't caught up or can't be had (`ok: false`
     *  then, so what else is owned stays as the game knew it). */
    private async refreshOwned(bought: string[] = []): Promise<void> {
        try {
            const response = await this.sdk.getEntitlements();
            if (!response?.success || !Array.isArray(response.data)) throw new Error(response?.message ?? "no entitlements");
            const contents = new Set(response.data);
            const owned = Object.entries(this.products)
                .filter(([, product]) => !product.consumable && contents.has(product.content)).map(([id]) => id);
            this.emit("store", "owned", { ok: true, owned, bought, dates: this.dates });
        } catch (error) {
            console.warn(`Wavedash: what's owned is unknown: ${error instanceof Error ? error.message : String(error)}`);
            this.emit("store", "owned", { ok: false, bought, dates: this.dates });
        }
    }

    private async purchase(productID: string, request: number): Promise<void> {
        const product = this.products[productID];
        let result = "failed";
        if (product) {
            // A consumable bought is handed over when PurchaseCompleted says,
            // before the purchase's answer, so the game has delivered it once
            // `purchase` returns. Its waiter goes however the paywall ends, so
            // a later purchase of the same pack never resolves a stale one.
            const handed = product.consumable ? this.nextConsumable(product.content) : undefined;
            try {
                const response = await this.sdk.triggerPaywall(product.content);
                if (response?.success && response.data && handed) {
                    await Promise.race([handed.promise, sleep(consumableWait)]);
                    result = "purchased";
                } else if (response?.success && response.data) {
                    this.dates[productID] ??= Date.now();
                    await this.refreshOwned([productID]);
                    result = "purchased";
                } else if (response?.success) {
                    result = "cancelled";
                } else {
                    console.warn(`Wavedash: the paywall for ${product.content} failed: ${response?.message ?? "no answer"}`);
                }
            } catch (error) {
                console.warn(`Wavedash: the paywall for ${product.content} failed: ${error instanceof Error ? error.message : String(error)}`);
            } finally {
                handed?.cancel();
            }
        }
        this.emit("store", "purchased", { request, result });
    }

    // MARK: - Leaderboards

    /** A leaderboard's Wavedash ID, made the first time it's asked for. */
    private boardID(board: WavedashBoard): Promise<string> {
        let id = this.boardIDs.get(board.name);
        if (!id) {
            // Sort order 0 ranks lower scores higher; display type 0 is a number.
            id = this.sdk.getOrCreateLeaderboard!(board.name, board.ascending ? 0 : 1, 0).then((response) => {
                if (!response?.success || !response.data?.id) throw new Error(response?.message ?? "no leaderboard");
                return response.data.id;
            });
            // A failure is asked again next time.
            id.catch(() => this.boardIDs.delete(board.name));
            this.boardIDs.set(board.name, id);
        }
        return id;
    }

    /** Why a leaderboard call failed, as `PageLeaderboards` reads it. */
    private failure(error: unknown): string {
        const message = error instanceof Error ? error.message : String(error);
        console.warn(`Wavedash: leaderboard: ${message}`);
        return /sign|auth|logged/i.test(message) ? "signedOut" : "failed";
    }

    private async submit(request: number, items: { id?: string; score?: number; context?: number }[]): Promise<void> {
        // The scores for the leaderboards it keeps go up, as Play's do, and a
        // batch with any it doesn't keep then answers "unknown".
        const known = items.filter((item) => item.id && this.leaderboards[item.id] && typeof item.score === "number");
        if (!known.length) return this.emit("leaderboards", "submitted", { request, ok: false, reason: "unknown" });
        try {
            for (const item of known) {
                const id = await this.boardID(this.leaderboards[item.id!]);
                const metadata = item.context ? { context: item.context } : undefined;
                const response = await this.sdk.uploadLeaderboardScore!(id, item.score!, true, undefined, metadata);
                if (!response?.success) throw new Error(response?.message ?? "not submitted");
            }
            if (known.length !== items.length) return this.emit("leaderboards", "submitted", { request, ok: false, reason: "unknown" });
            this.emit("leaderboards", "submitted", { request, ok: true });
        } catch (error) {
            this.emit("leaderboards", "submitted", { request, ok: false, reason: this.failure(error) });
        }
    }

    private loadBoards(request: number, ids: string[] | undefined): void {
        const items = Object.entries(this.leaderboards)
            .filter(([id]) => !ids || ids.includes(id))
            .map(([id, board]) => ({ id, title: board.title ?? board.name }));
        this.emit("leaderboards", "loaded", { request, ok: true, items });
    }

    private async scores(request: number, gameID: string, timeSpan: string, collection: string, count: number): Promise<void> {
        const board = this.leaderboards[gameID];
        if (!board) return this.emit("leaderboards", "scores", { request, ok: false, reason: "unknown" });
        // Wavedash keeps each player's best of all time and can't list a
        // day's or a week's: a failure, rather than all-time scores shown as
        // today's.
        if (timeSpan !== "allTime") {
            console.warn(`Wavedash: leaderboard: no ${timeSpan} scores, only all-time ones`);
            return this.emit("leaderboards", "scores", { request, ok: false, reason: "failed" });
        }
        const score = (entry: WavedashEntry) => ({
            rank: entry.globalRank ?? 0,
            score: entry.score ?? 0,
            context: typeof entry.metadata?.context === "number" ? entry.metadata.context : 0,
            time: entry.timestamp ?? 0,
            playerId: entry.userId ?? "",
            name: entry.username ?? "",
        });
        try {
            const id = await this.boardID(board);
            const friends = collection === "friends";
            const [top, mine] = await Promise.all([
                count > 0 && this.sdk.listLeaderboardEntries ? this.sdk.listLeaderboardEntries(id, 0, count, friends) : undefined,
                this.sdk.getMyLeaderboardEntries?.(id),
            ]);
            if (top && !top.success) throw new Error(top.message ?? "no scores");
            const local = mine?.success && mine.data?.length ? score(mine.data[0]) : undefined;
            this.emit("leaderboards", "scores", {
                request, ok: true, items: (top?.data ?? []).map(score), ...(local ? { local } : {}),
            });
        } catch (error) {
            this.emit("leaderboards", "scores", { request, ok: false, reason: this.failure(error) });
        }
    }

    // MARK: - Consumables

    /** Hands the game a consumable bought: once a session as Wavedash's
     *  events say, and `again` from its list of unfulfilled ones (the game
     *  skips what it already has, and delivers each purchase once). */
    private handOver(purchase: WavedashPurchase, again = false): void {
        const product = this.product(purchase.contentIdentifier);
        const id = purchase.purchaseId;
        if (!product || !id || purchase.fulfilled || (this.handed.has(id) && !again)) return;
        this.handed.add(id);
        const time = typeof purchase.purchasedAt === "string" ? Date.parse(purchase.purchasedAt) : purchase.purchasedAt;
        this.emit("store", "consumable", {
            purchaseId: id,
            productId: product,
            receipt: purchase.receiptJwt ?? null,
            purchasedAt: typeof time === "number" && Number.isFinite(time) ? time : null,
        });
        const content = purchase.contentIdentifier;
        const waiter = this.consumableWaiters.find((waiting) => waiting.content === content);
        if (waiter) {
            this.consumableWaiters = this.consumableWaiters.filter((waiting) => waiting !== waiter);
            waiter.resolve();
        }
    }

    /** Resolves once a consumable of `content` has been handed over. */
    private nextConsumable(content: string): { promise: Promise<void>; cancel: () => void } {
        let waiter!: { content: string; resolve: () => void };
        const promise = new Promise<void>((resolve) => { waiter = { content, resolve }; });
        this.consumableWaiters.push(waiter);
        return { promise, cancel: () => { this.consumableWaiters = this.consumableWaiters.filter((waiting) => waiting !== waiter); } };
    }

    /** Hands over every consumable bought and not yet fulfilled: one
     *  bought while the game wasn't running, or one whose fulfilling never
     *  got through. */
    private async handOverUnfulfilled(): Promise<void> {
        if (!this.hasConsumables || !this.sdk.getUnfulfilledPurchases) return;
        try {
            const response = await this.sdk.getUnfulfilledPurchases();
            if (!response?.success || !Array.isArray(response.data)) throw new Error(response?.message ?? "no answer");
            for (const purchase of response.data) {
                if (purchase.type === undefined || purchase.type === "CONSUMABLE") this.handOver(purchase, true);
            }
        } catch (error) {
            console.warn(`Wavedash: unfulfilled purchases unknown: ${error instanceof Error ? error.message : String(error)}`);
        }
    }

    /** Marks a consumable fulfilled, once the game has delivered it: `ok`
     *  once Wavedash won't hand it over again (fulfilled now or before, or
     *  gone: refunded before it was fulfilled). */
    private async fulfill(purchaseId: string): Promise<void> {
        let ok = false;
        try {
            if (!this.sdk.fulfillPurchase) throw new Error("no fulfillPurchase");
            const response = await this.sdk.fulfillPurchase(purchaseId);
            if (!response?.success) throw new Error(response?.message ?? "no answer");
            ok = true;
            if (response.data?.status === "NOT_FOUND") console.warn(`Wavedash: purchase ${purchaseId} not found (refunded?)`);
        } catch (error) {
            // Handed over again at the next launch, and fulfilled then.
            console.warn(`Wavedash: purchase ${purchaseId} not fulfilled: ${error instanceof Error ? error.message : String(error)}`);
        }
        this.emit("store", "fulfilled", { purchaseId, ok });
    }

    // MARK: - Achievements

    private emitPlayer(): void {
        let user: { id?: string; username?: string } | null | undefined;
        try { user = this.sdk.getUser?.(); } catch { user = null; }
        const signedIn = !!user?.id;
        this.emit("achievements", "signedIn", { signedIn, player: signedIn ? { id: user!.id, name: user!.username ?? "" } : null });
    }

    /** Waits until Wavedash's stats and achievements have loaded (it takes
     *  nothing before): false if they haven't by `statsWait`. */
    private async statsReady(): Promise<boolean> {
        for (let waited = 0; waited < statsWait; waited += statsPoll) {
            // Answers whether they've loaded, and sends anything still unsent.
            if (this.sdk.storeStats()) return true;
            await sleep(statsPoll);
        }
        return false;
    }

    private async load(request: number): Promise<void> {
        const achieved: Record<string, number> = {};
        if (await this.statsReady()) {
            for (const [id, identifier] of Object.entries(this.achievements)) {
                if (this.sdk.getAchievement(identifier)) achieved[id] = 100;
            }
        }
        this.emit("achievements", "loaded", { request, achieved });
    }

    private async report(request: number, progress: Record<string, number>): Promise<void> {
        // Only an unlock goes to Wavedash; one it doesn't know is never sent.
        let waiting = Object.entries(progress)
            .filter(([id, percent]) => percent >= 100 && this.achievements[id])
            .map(([id]) => this.achievements[id]);
        if (waiting.length && await this.statsReady()) {
            // Its list of achievements may load a moment after the rest.
            for (let waited = 0; waiting.length && waited < statsWait; waited += statsPoll) {
                waiting = waiting.filter((identifier) => !this.sdk.setAchievement(identifier));
                if (waiting.length) await sleep(statsPoll);
            }
            this.sdk.storeStats();
        }
        if (waiting.length) console.warn(`Wavedash: achievements not kept: ${waiting.join(", ")}`);
        this.emit("achievements", "reported", { request, ok: waiting.length === 0 });
    }
}

/** The saved data in the player's Wavedash cloud saves. */
class WavedashCloud {
    private pending: Uint8Array | null = null;
    private timer: ReturnType<typeof setTimeout> | null = null;
    private uploading: Promise<void> = Promise.resolve();
    private lastUpload = 0;
    private warned = false;

    constructor(private readonly sdk: WavedashSDK) {}

    async load(): Promise<Uint8Array | null> {
        try {
            const downloaded = await this.sdk.downloadRemoteFile!(savePath);
            if (!downloaded?.success) return null;
            return (await this.sdk.readLocalFile!(savePath)) ?? null;
        } catch {
            return null;
        }
    }

    save(bytes: Uint8Array, now: boolean): void {
        this.pending = bytes;
        if (now) return this.flush();
        if (this.timer) return;
        const wait = Math.max(0, this.lastUpload + saveInterval - Date.now());
        this.timer = setTimeout(() => this.flush(), wait);
    }

    private flush(): void {
        if (this.timer) clearTimeout(this.timer);
        this.timer = null;
        const bytes = this.pending;
        if (!bytes) return;
        this.pending = null;
        this.lastUpload = Date.now();
        this.uploading = this.uploading.then(async () => {
            try {
                if (!(await this.sdk.writeLocalFile!(savePath, bytes))) throw new Error("the local copy wasn't written");
                const uploaded = await this.sdk.uploadRemoteFile!(savePath);
                if (!uploaded?.success) throw new Error(uploaded?.message ?? "not uploaded");
            } catch (error) {
                // Once: a player who isn't signed in has no cloud saves.
                if (!this.warned) console.warn(`Wavedash: saved data not in the cloud: ${error instanceof Error ? error.message : String(error)}`);
                this.warned = true;
            }
        });
    }
}
