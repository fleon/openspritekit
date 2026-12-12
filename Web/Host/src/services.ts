// The page's services: what the page around a game offers it beyond the
// browser's own, a store's purchases and achievements (`wavedash.ts` is
// Wavedash's). The game reaches them through `PlatformChannel.page`, its
// managers through `PageBilling` and `PageAchievements`: each call goes out
// as `service.method` with its arguments, and every answer comes back as an
// event, `{service, event, ...}`, since the page answers nothing at once
// (`Web/README.md`, "Stores and game services", has each service's calls
// and events).
//
// A store that shows its own loading screen in front of the page hears the
// load's progress and when the game shows, may open the game's links its own
// way, and may keep the game's saved data in its cloud.

/** Sends the game an event of one of the page's services. */
export type ServiceEmit = (service: string, event: string, body?: Record<string, unknown>) => void;

export interface PageServices {
    /** The services it answers, by name: `store`, `achievements`. */
    readonly names: string[];
    /** Called once, before the game starts, with how to send it events. */
    connect(emit: ServiceEmit): void;
    /** A call from the game: `service.method` and its arguments. */
    call(name: string, args: Record<string, unknown>): void;
    /** How far the game has loaded, from 0 to 1. */
    progress?(fraction: number): void;
    /** The game is showing (it has drawn), or it failed to start and says why. */
    shown?(): void;
    /** Opens a link the game asks for; without it the page opens a new tab. */
    openURL?(url: string): void;
    /** The player's saved data in the store's cloud, as one file
     *  (`storage.ts`'s `encodeSaved`): what the game saved on another
     *  device, or in another of the store's builds, which the browser's own
     *  storage doesn't share. */
    cloud?: {
        /** The copy kept last, or null where there's none (or no player). */
        load(): Promise<Uint8Array | null>;
        /** Keeps `bytes`, at once when `now` (the page is hiding), else when
         *  the store's limits allow. */
        save(bytes: Uint8Array, now: boolean): void;
    };
}
