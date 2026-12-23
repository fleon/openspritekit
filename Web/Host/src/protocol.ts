// What the page and the game's worker say to each other. The game runs in a
// worker (`game.ts`), drawing on the page's canvas through an
// OffscreenCanvas; the page keeps what only a page has: the loading screen,
// input, sound, the text field, links, the clipboard and the wake lock.

/** What the page hands the worker to start the game. */
export interface StartMessage {
    type: "start";
    name: string;
    key: string;
    module: WebAssembly.Module;
    /** The module's imported memory, for a threaded build; null without threads. */
    memory: { initial: number; maximum: number } | null;
    pack: ArrayBuffer;
    /** What the game saved last time (`/data`), which the page keeps. */
    saved: Map<string, Uint8Array>;
    canvas: OffscreenCanvas;
    width: number;
    height: number;
    scale: number;
    args: string[];
    env: string[];
}

/** The page to the game's worker. */
export type PageMessage =
    | StartMessage
    | { type: "frame" }
    | { type: "resize"; width: number; height: number; scale: number }
    | { type: "visibility"; visible: boolean }
    | { type: "pagehide" }
    | { type: "pointer"; phase: number; id: number; x: number; y: number }
    | { type: "key"; usage: number; modifiers: number }
    | { type: "back" }
    | { type: "text"; text: string }
    | { type: "gamepad"; kind: number; pad: number; button: number; x: number; y: number }
    | { type: "audioDecoded"; path: string; duration: number }
    | { type: "readFile"; id: number; path: string }
    /** Events from the page's services (`services.ts`), for the game's `PlatformChannel.page`. */
    | { type: "services"; events: object[] };

/** What the game asks of the page's sound (`audio.ts`). */
export type AudioCommand =
    | { op: "load"; path: string }
    | { op: "play"; path: string; rate: number; volume: number; pan: number; loop: boolean; voice: number }
    | { op: "stop"; voice: number; fade: number }
    | { op: "soundLevel"; level: number }
    | { op: "music"; path: string | null; start: number; end: number; volume: number; fade: number }
    | { op: "suspend"; suspended: boolean };

/** The game's worker to the page. */
export type GameMessage =
    | { type: "started"; threads: boolean }
    | { type: "framed"; running: boolean }
    | { type: "ended" }
    | { type: "failed"; message: string }
    | { type: "log"; level: "log" | "warn" | "error"; line: string }
    | { type: "audio"; command: AudioCommand }
    | { type: "textInput"; show: boolean; x: number; y: number; width: number; height: number }
    | { type: "openURL"; url: string }
    | { type: "clipboard"; text: string }
    | { type: "keepAwake"; awake: boolean }
    | { type: "file"; id: number; bytes: Uint8Array | null }
    /** A call to one of the page's services: `service.method`, its arguments as JSON. */
    | { type: "services"; name: string; arguments: string }
    /** Everything in `/data`, for the page to keep: the game saved. */
    | { type: "saved"; files: Map<string, Uint8Array> };

/** A console line as the module writes it: errors and warnings by their prefix. */
export function lineLevel(line: string): "log" | "warn" | "error" {
    return line.startsWith("E ") ? "error" : line.startsWith("W ") ? "warn" : "log";
}
