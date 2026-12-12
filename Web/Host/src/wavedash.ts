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
//             products: { "com.example.game.fullgame": { content: "full-game", price: "$9.99" } },
//             achievements: { "com.example.game.achievement.first": "FIRST" },
//         }),
//     });
//
// `wavedash()` is undefined where there's no SDK (the page served anywhere
// else), so the same page runs there as any other.
//
// Purchases are Wavedash's durables, each owned for good once bought: a
// product is its offer's content identifier, its price the one the offer is
// set to (Wavedash sells in US dollars, and its SDK doesn't say). What's
// owned is `getEntitlements()`, asked as the game starts, on a restore and
// whenever a purchase completes anywhere (the game's paywall, the store's
// page, a gift). Consumables aren't sold through it yet.
//
// Saved data goes to the player's cloud saves (one file), after each save the
// game makes but at most every `saveInterval`, and at once as the page hides:
// each build's page has an origin of its own, so the browser's copy is gone
// with the next build, and the cloud's copy is what the next build starts
// from. A player not signed in keeps the browser's copy alone.
//
// Achievements unlock once the game reports them at 100%: Wavedash's have no
// progress. Its stats and achievements load a moment after the page does,
// and until then it drops what it's told, so loads and reports wait for
// them.

import type { PageServices, ServiceEmit } from "./services.js";

/** What this needs of Wavedash's SDK (`@wvdsh/sdk-js`'s `WavedashSDK`). */
interface WavedashResponse<T> { success: boolean; data?: T; message?: string }
interface WavedashPurchase { contentIdentifier?: string; type?: string; purchasedAt?: number | string }
interface WavedashSDK {
    readonly initialized?: boolean;
    readonly Events?: { PURCHASE_COMPLETED?: string };
    init(config?: { debug?: boolean }): boolean;
    updateLoadProgressZeroToOne(progress: number): void;
    on(event: string, listener: (payload: unknown) => void): unknown;
    getUser?(): { id?: string; username?: string } | null | undefined;
    getEntitlements(): Promise<WavedashResponse<string[]>>;
    triggerPaywall(contentIdentifier: string): Promise<WavedashResponse<boolean>>;
    getAchievement(identifier: string): boolean;
    setAchievement(identifier: string, storeNow?: boolean): boolean;
    storeStats(): boolean;
    copyLink?(url: string): Promise<boolean>;
    writeLocalFile?(path: string, data: Uint8Array): Promise<boolean>;
    readLocalFile?(path: string): Promise<Uint8Array | null>;
    uploadRemoteFile?(path: string): Promise<WavedashResponse<string>>;
    downloadRemoteFile?(path: string): Promise<WavedashResponse<string>>;
}

export interface WavedashOptions {
    /** Each product the game sells, by its store ID: the content identifier
     *  of its Wavedash offer (a durable), and the price it's set to there,
     *  as the game shows it. */
    products?: Record<string, { content: string; price: string }>;
    /** Each achievement's Wavedash identifier, by the game's ID. One left
     *  out is never sent. */
    achievements?: Record<string, string>;
    /** Keeps the game's saved data in the player's Wavedash cloud saves
     *  (default true): the only copy that outlives a build, since Wavedash
     *  serves each build from an origin of its own. */
    cloudSaves?: boolean;
    /** Wavedash's verbose logging in the console. */
    debug?: boolean;
}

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
    private readonly products: Record<string, { content: string; price: string }>;
    private readonly achievements: Record<string, string>;
    /** When each product was bought, as purchases this session said. */
    private readonly dates: Record<string, number> = {};

    constructor(private readonly sdk: WavedashSDK, private readonly options: WavedashOptions) {
        this.products = options.products ?? {};
        this.achievements = options.achievements ?? {};
        this.names = [
            ...(Object.keys(this.products).length ? ["store"] : []),
            ...(Object.keys(this.achievements).length ? ["achievements"] : []),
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
                break;
            case "store.prices":
                this.emitPrices();
                break;
            case "store.purchase":
                void this.purchase(String(args.productId ?? ""), request);
                break;
            case "store.restore":
                void this.refreshOwned().then(() => this.emit("store", "restored", { request }));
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
        }
    }

    // MARK: - The store

    private product(content: string | undefined): string | undefined {
        return Object.entries(this.products).find(([, product]) => product.content === content)?.[0];
    }

    private emitPrices(): void {
        const prices = Object.fromEntries(Object.entries(this.products).map(([id, product]) => [id, product.price]));
        this.emit("store", "prices", { prices });
    }

    /** Says what the player owns; `bought`, just paid for, counts even if
     *  the entitlements haven't caught up. */
    private async refreshOwned(bought: string[] = []): Promise<void> {
        let owned: string[];
        try {
            const response = await this.sdk.getEntitlements();
            if (!response?.success || !Array.isArray(response.data)) throw new Error(response?.message ?? "no entitlements");
            const contents = new Set(response.data);
            owned = Object.entries(this.products).filter(([, product]) => contents.has(product.content)).map(([id]) => id);
        } catch (error) {
            console.warn(`Wavedash: what's owned is unknown: ${error instanceof Error ? error.message : String(error)}`);
            if (!bought.length) {
                this.emit("store", "owned", { ok: false });
                return;
            }
            owned = [];
        }
        owned = [...new Set([...owned, ...bought])];
        this.emit("store", "owned", { ok: true, owned, dates: this.dates });
    }

    private async purchase(productID: string, request: number): Promise<void> {
        const product = this.products[productID];
        let result = "failed";
        if (product) {
            try {
                const response = await this.sdk.triggerPaywall(product.content);
                if (response?.success && response.data) {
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
            }
        }
        this.emit("store", "purchased", { request, result });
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
