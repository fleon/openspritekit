// The page around a SpriteKit game built for the web: it shows the loading
// screen, fetches the game's module and files with their progress, and
// starts the game in a worker (`game.ts`) that draws on the page's canvas
// through an OffscreenCanvas. The page then hands the worker its input and
// a frame at a time, and plays the sound the game asks for.
//
//     import { boot } from "./openspritekit.js";
//     boot({ container: document.getElementById("game")!, loading: { title: "My Game" } });
//
// The build (`Web/Scripts/build.sh`) writes `game.json` beside the module and
// the pack of the game's files; `boot` reads it from `manifest`. A build with
// threads has a second module, which runs where the page is cross-origin
// isolated (served with COOP and COEP headers, `Web/README.md`); elsewhere the
// page runs the one without.

import { deviceEnvironment } from "./device.js";
import { fetchAll } from "./fetch.js";
import { unpack } from "./files.js";
import { GameAudio } from "./audio.js";
import { Input } from "./input.js";
import { LoadingScreen, type LoadingOptions } from "./loading.js";
import { importedMemory } from "./memory.js";
import type { GameMessage, PageMessage, StartMessage } from "./protocol.js";
import type { PageServices } from "./services.js";
import { decodeSaved, encodeSaved, savedDigest, SavedData } from "./storage.js";

export type { LoadingOptions, LoadingText } from "./loading.js";
export type { PageServices, ServiceEmit } from "./services.js";
export { wavedash, type WavedashOptions } from "./wavedash.js";

/** What the build writes as `game.json`. */
export interface Manifest {
    /** The game's name, and the key its saved data is kept under. */
    name: string;
    key: string;
    /** The module and the pack of its files, with their sizes as they arrive. */
    wasm: { path: string; size: number };
    /** The module built with threads, if the build made one. */
    threads?: { path: string; size: number };
    files: { path: string; size: number };
}

export interface BootOptions {
    /** The element the game fills: its canvas and the loading screen go in it. */
    container: HTMLElement;
    /** Where the build's `game.json` is (default `game.json`, beside the page). */
    manifest?: string;
    /** Launch arguments, as `-Key value` pairs (default: the URL's `?args=a,b`). */
    args?: string[];
    /** Whether to run the module with threads where the page can (default true). */
    threads?: boolean;
    loading?: LoadingOptions;
    /** What the page around the game offers it: a store's purchases and
     *  achievements (`wavedash()`), its loading screen and its links. */
    services?: PageServices;
}

/** A running game. */
export interface Game {
    readonly canvas: HTMLCanvasElement;
    /** Whether it runs the module built with threads. */
    readonly threads: boolean;
    /** Settles when the game quits. */
    readonly ended: Promise<void>;
    /** A file from the game's file system (a capture in `/tmp`), or null. */
    readFile(path: string): Promise<Uint8Array | null>;
}

export async function boot(options: BootOptions): Promise<Game> {
    const loading = new LoadingScreen(options.container, options.loading);
    try {
        return await start(options, loading);
    } catch (error) {
        console.error(error);
        if (!(error instanceof Unsupported)) loading.fail(undefined, error instanceof Error ? error.message : String(error));
        // A store's loading screen lets the player see why.
        options.services?.shown?.();
        throw error;
    }
}

class Unsupported extends Error {}

/** How long the start waits for a store's cloud to hand back the saved data. */
const cloudWait = 10_000;

/** Whether a worker can draw WebGL 2 on a canvas the page hands it. */
function canDrawInWorker(canvas: HTMLCanvasElement): boolean {
    if (typeof WebAssembly !== "object" || typeof Worker !== "function") return false;
    if (typeof OffscreenCanvas !== "function" || typeof canvas.transferControlToOffscreen !== "function") return false;
    try {
        return new OffscreenCanvas(1, 1).getContext("webgl2") !== null;
    } catch {
        return false;
    }
}

async function start(options: BootOptions, loading: LoadingScreen): Promise<Game> {
    const canvas = document.createElement("canvas");
    Object.assign(canvas.style, { display: "block", width: "100%", height: "100%" });
    options.container.prepend(canvas);
    if (!canDrawInWorker(canvas)) {
        loading.unsupported();
        throw new Unsupported("WebGL 2 in a worker (OffscreenCanvas) or WebAssembly isn't available");
    }

    const services = options.services;
    services?.progress?.(0);
    const manifestURL = new URL(options.manifest ?? "game.json", location.href);
    const manifestResponse = await fetch(manifestURL);
    if (!manifestResponse.ok) throw new Error(`${manifestURL}: ${manifestResponse.status}`);
    const manifest = (await manifestResponse.json()) as Manifest;
    // Threads need memory the workers share, which a page has only when
    // it's cross-origin isolated.
    const threads = options.threads !== false && !!manifest.threads && globalThis.crossOriginIsolated === true;
    const module = threads ? manifest.threads! : manifest.wasm;
    const saved = new SavedData(manifest.key);
    /** What the store's cloud was last handed (or handed back). */
    let cloudDigest = "";
    // What the game saved: this browser's copy, or the store's cloud's where
    // it's newer (another device's, or another build's, whose page the
    // browser keeps apart).
    const loadSaved = async () => {
        const local = await saved.load();
        const cloud = services?.cloud;
        if (!cloud) return local.files;
        const kept = await Promise.race([
            cloud.load().catch(() => null),
            new Promise<null>((resolve) => setTimeout(() => resolve(null), cloudWait)),
        ]);
        const remote = kept ? decodeSaved(kept) : null;
        if (!remote || remote.savedAt <= local.savedAt) return local.files;
        void saved.save(remote.files, remote.savedAt);
        cloudDigest = savedDigest(remote.files);
        return remote.files;
    };
    const [[wasm, pack], savedFiles] = await Promise.all([
        fetchAll([
            { url: new URL(module.path, manifestURL).href, size: module.size },
            { url: new URL(manifest.files.path, manifestURL).href, size: manifest.files.size },
        ], (loaded, total) => {
            loading.downloading(loaded, total);
            // The download is most of the wait; compiling and starting the rest.
            if (total > 0) services?.progress?.(0.9 * loaded / total);
        }),
        loadSaved(),
    ]);

    loading.preparing();
    services?.progress?.(0.9);
    const memory = importedMemory(wasm);
    if (threads && !memory?.shared) throw new Error(`${module.path} imports no shared memory: it isn't a build with threads`);
    const [compiled, env] = await Promise.all([WebAssembly.compile(wasm), deviceEnvironment()]);

    // The pack's sound stays here, for Web Audio; the rest goes to the worker.
    const audioFiles = new Map<string, Uint8Array>();
    for (const [path, bytes] of unpack(pack)) {
        if (path.startsWith("audio/")) audioFiles.set(path, bytes.slice());
    }

    const worker = new Worker(new URL("./openspritekit-worker.js", import.meta.url), { type: "module", name: "game" });
    const post = (message: PageMessage, transfer: Transferable[] = []) => worker.postMessage(message, transfer);
    services?.connect((service, event, body = {}) => post({ type: "services", events: [{ ...body, service, event }] }));
    const input = new Input(canvas, {
        pointer: (phase, id, x, y) => post({ type: "pointer", phase, id, x, y }),
        key: (usage, modifiers) => post({ type: "key", usage, modifiers }),
        back: () => post({ type: "back" }),
        text: (text) => post({ type: "text", text }),
        gamepad: (kind, pad, button, x, y) => post({ type: "gamepad", kind, pad, button, x, y }),
    });
    const audio = new GameAudio(
        (path) => audioFiles.get(path.replace(/^\/+/, "")) ?? null,
        (path, duration) => post({ type: "audioDecoded", path, duration }),
    );
    let wakeLock: WakeLockSentinel | null = null;

    // The canvas's backing store in device pixels, which the worker sizes.
    let size = { width: 0, height: 0 };
    const pixels = (width: number, height: number) => ({ width: Math.max(1, Math.round(width)), height: Math.max(1, Math.round(height)) });
    const rect = canvas.getBoundingClientRect();
    size = pixels(rect.width * devicePixelRatio, rect.height * devicePixelRatio);
    const offscreen = canvas.transferControlToOffscreen();

    let ended = false;
    let endGame: () => void = () => {};
    const endedPromise = new Promise<void>((resolve) => { endGame = resolve; });
    let observer: ResizeObserver | null = null;
    const finish = () => {
        if (ended) return;
        ended = true;
        observer?.disconnect();
        endGame();
    };

    // The frames: the page's animation frame asks for one when the last is
    // drawn, and the loading screen goes once the game has drawn a couple.
    let drawing = false;
    let drawn = 0;
    const frame = () => {
        if (ended) return;
        if (!drawing) {
            input.pollGamepads();
            drawing = true;
            post({ type: "frame" });
        }
        requestAnimationFrame(frame);
    };

    const files = new Map<number, (bytes: Uint8Array | null) => void>();
    let nextFile = 1;
    let started: (threads: boolean) => void = () => {};
    let failedToStart: (error: Error) => void = () => {};
    const running = new Promise<boolean>((resolve, reject) => { started = resolve; failedToStart = reject; });

    worker.onmessage = (event: MessageEvent<GameMessage>) => {
        const message = event.data;
        switch (message.type) {
            case "started":
                started(message.threads);
                break;
            case "framed":
                drawing = false;
                drawn += 1;
                if (drawn === 2) {
                    loading.done();
                    services?.progress?.(1);
                    services?.shown?.();
                }
                if (!message.running) finish();
                break;
            case "ended":
                finish();
                break;
            case "failed":
                failedToStart(new Error(message.message));
                if (!ended) loading.fail(undefined, message.message);
                services?.shown?.();
                finish();
                break;
            case "log":
                console[message.level](message.line);
                break;
            case "audio": {
                const command = message.command;
                if (command.op === "load") void audio.load(command.path);
                else if (command.op === "play") audio.play(command.path, command.rate, command.volume, command.pan, command.loop, command.voice);
                else if (command.op === "stop") audio.stop(command.voice, command.fade);
                else if (command.op === "soundLevel") audio.soundLevel(command.level);
                else if (command.op === "music") audio.music(command.path, command.start, command.end, command.volume, command.fade);
                else audio.suspend(command.suspended);
                break;
            }
            case "textInput":
                input.textInput(message.show, message.x, message.y, message.width, message.height);
                break;
            case "openURL":
                if (services?.openURL) services.openURL(message.url);
                else window.open(message.url, "_blank", "noopener");
                break;
            case "services": {
                let args: Record<string, unknown> = {};
                try { args = JSON.parse(message.arguments) as Record<string, unknown>; } catch { /* none */ }
                services?.call(message.name, args);
                break;
            }
            case "clipboard":
                void navigator.clipboard?.writeText(message.text).catch(() => {});
                break;
            case "keepAwake":
                if (message.awake && !wakeLock) {
                    navigator.wakeLock?.request("screen").then((lock) => { wakeLock = lock; }, () => {});
                } else if (!message.awake && wakeLock) {
                    void wakeLock.release();
                    wakeLock = null;
                }
                break;
            case "file":
                files.get(message.id)?.(message.bytes);
                files.delete(message.id);
                break;
            case "saved": {
                const savedAt = Date.now();
                void saved.save(message.files, savedAt);
                // The cloud hears of saves that changed something, and of
                // every save as the page hides, which keeps one still waiting
                // its turn before the page goes.
                const hiding = document.visibilityState === "hidden";
                const digest = services?.cloud ? savedDigest(message.files) : "";
                if (services?.cloud && (digest !== cloudDigest || hiding)) {
                    cloudDigest = digest;
                    services.cloud.save(encodeSaved({ files: message.files, savedAt }), hiding);
                }
                break;
            }
        }
    };
    worker.onerror = (event) => {
        event.preventDefault();
        const message = event.message || "the game's worker failed";
        failedToStart(new Error(message));
        if (!ended) loading.fail(undefined, message);
        services?.shown?.();
        finish();
    };

    const startMessage: StartMessage = {
        type: "start",
        name: manifest.name,
        key: manifest.key,
        module: compiled,
        memory: threads && memory ? { initial: memory.initial, maximum: memory.maximum } : null,
        pack: pack.buffer as ArrayBuffer,
        saved: savedFiles,
        canvas: offscreen,
        width: size.width,
        height: size.height,
        scale: devicePixelRatio || 1,
        args: options.args ?? new URLSearchParams(location.search).get("args")?.split(",").filter(Boolean) ?? [],
        // The services the page offers, which the shell hands the game's managers.
        env: services?.names.length ? [...env, `SKA_WEB_SERVICES=${services.names.join(",")}`] : env,
    };
    loading.starting();
    services?.progress?.(0.95);
    post(startMessage, [offscreen, pack.buffer as ArrayBuffer]);
    const runsThreads = await running;

    observer = new ResizeObserver((entries) => {
        const entry = entries[entries.length - 1];
        const width = entry.contentRect.width * devicePixelRatio;
        const height = entry.contentRect.height * devicePixelRatio;
        // The device-pixel box is exact where it's the CSS size at this
        // ratio (an emulated ratio isn't in it).
        const box = entry.devicePixelContentBoxSize?.[0];
        const exact = box && Math.abs(box.inlineSize - width) < 2 && Math.abs(box.blockSize - height) < 2;
        const next = exact ? pixels(box.inlineSize, box.blockSize) : pixels(width, height);
        if (next.width === size.width && next.height === size.height) return;
        size = next;
        if (!ended) post({ type: "resize", width: size.width, height: size.height, scale: devicePixelRatio || 1 });
    });
    try {
        observer.observe(canvas, { box: "device-pixel-content-box" });
    } catch {
        observer.observe(canvas);
    }
    document.addEventListener("visibilitychange", () => {
        if (!ended) post({ type: "visibility", visible: !document.hidden });
    });
    addEventListener("pagehide", () => {
        if (!ended) post({ type: "pagehide" });
    });
    canvas.focus({ preventScroll: true });
    requestAnimationFrame(frame);

    return {
        canvas,
        threads: runsThreads,
        ended: endedPromise,
        readFile: (path: string) => new Promise((resolve) => {
            const id = nextFile++;
            files.set(id, resolve);
            post({ type: "readFile", id, path });
        }),
    };
}
