// The page around a SpriteKit game built for the web (`Web/`): it shows the
// loading screen, fetches the game's module and files with their progress,
// compiles and starts the module, and then drives its frames and hands it
// the page's input until the game quits.
//
//     import { boot } from "./openspritekit.js";
//     boot({ container: document.getElementById("game")!, loading: { title: "My Game" } });
//
// The build (`Web/Scripts/build.sh`) writes `game.json` beside the module and
// the pack of the game's files; `boot` reads it from `manifest`.

import { ConsoleStdout, Directory, File, OpenFile, PreopenDirectory, WASI, WASIProcExit } from "@bjorn3/browser_wasi_shim";
import { deviceEnvironment } from "./device.js";
import { fetchAll } from "./fetch.js";
import { flatten, read, tree, unpack } from "./files.js";
import { GameAudio } from "./audio.js";
import { Input, type InputExports } from "./input.js";
import { LoadingScreen, type LoadingOptions } from "./loading.js";
import { Memory, type ModuleExports } from "./memory.js";
import { Network, type NetworkExports } from "./network.js";
import { SavedData } from "./storage.js";
import { makeGL } from "./webgl.js";

export type { LoadingOptions, LoadingText } from "./loading.js";

/** What the build writes as `game.json`. */
export interface Manifest {
    /** The game's name, and the key its saved data is kept under. */
    name: string;
    key: string;
    /** The module and the pack of its files, with their sizes as they arrive. */
    wasm: { path: string; size: number };
    files: { path: string; size: number };
}

export interface BootOptions {
    /** The element the game fills: its canvas and the loading screen go in it. */
    container: HTMLElement;
    /** Where the build's `game.json` is (default `game.json`, beside the page). */
    manifest?: string;
    /** Launch arguments, as `-Key value` pairs (default: the URL's `?args=a,b`). */
    args?: string[];
    loading?: LoadingOptions;
}

/** A running game. */
export interface Game {
    readonly canvas: HTMLCanvasElement;
    /** Settles when the game quits. */
    readonly ended: Promise<void>;
    /** A file from the game's file system (a capture in `/tmp`), or null. */
    readFile(path: string): Uint8Array | null;
}

interface Exports extends ModuleExports, InputExports, NetworkExports {
    _initialize(): void;
    __main_argc_argv(argc: number, argv: number): number;
    ska_web_frame(): number;
    ska_web_resize(width: number, height: number): void;
    ska_web_visibility(visible: number): void;
    ska_web_page_hide(): void;
}

export async function boot(options: BootOptions): Promise<Game> {
    const loading = new LoadingScreen(options.container, options.loading);
    try {
        return await start(options, loading);
    } catch (error) {
        console.error(error);
        if (!(error instanceof Unsupported)) loading.fail(undefined, error instanceof Error ? error.message : String(error));
        throw error;
    }
}

class Unsupported extends Error {}

async function start(options: BootOptions, loading: LoadingScreen): Promise<Game> {
    const canvas = document.createElement("canvas");
    Object.assign(canvas.style, { display: "block", width: "100%", height: "100%" });
    options.container.prepend(canvas);
    const gl = typeof WebAssembly === "object"
        ? canvas.getContext("webgl2", {
            alpha: false, antialias: false, depth: false, stencil: true,
            premultipliedAlpha: true, preserveDrawingBuffer: false, powerPreference: "high-performance",
        })
        : null;
    if (!gl) {
        loading.unsupported();
        throw new Unsupported("WebGL 2 or WebAssembly isn't available");
    }

    const manifestURL = new URL(options.manifest ?? "game.json", location.href);
    const manifestResponse = await fetch(manifestURL);
    if (!manifestResponse.ok) throw new Error(`${manifestURL}: ${manifestResponse.status}`);
    const manifest = (await manifestResponse.json()) as Manifest;
    const saved = new SavedData(manifest.key);
    const [[wasm, pack], savedFiles] = await Promise.all([
        fetchAll([
            { url: new URL(manifest.wasm.path, manifestURL).href, size: manifest.wasm.size },
            { url: new URL(manifest.files.path, manifestURL).href, size: manifest.files.size },
        ], (loaded, total) => loading.downloading(loaded, total)),
        saved.load(),
    ]);

    loading.preparing();
    const compiled = await WebAssembly.compile(wasm);

    // The game's files at the root, what it saved in /data, scratch in /tmp.
    const root = tree(unpack(pack));
    const data = tree(savedFiles);
    root.contents.set("data", data);
    root.contents.set("tmp", new Directory(new Map()));
    const preopen = new PreopenDirectory("/", root.contents);
    const args = options.args ?? new URLSearchParams(location.search).get("args")?.split(",").filter(Boolean) ?? [];
    // The browser and its system, for the game's diagnostics (`AndroidDevice`).
    const wasi = new WASI([manifest.name, ...args], await deviceEnvironment(), [
        new OpenFile(new File([])),
        ConsoleStdout.lineBuffered((line) => console.log(line)),
        ConsoleStdout.lineBuffered((line) => (line.startsWith("E ") ? console.error(line) : line.startsWith("W ") ? console.warn(line) : console.log(line))),
        preopen,
    ], { debug: false });

    const memory = new Memory();
    let exports: Exports | null = null;
    const input = new Input(canvas, () => exports, (bytes) => memory.allocBytes(bytes), (pointer) => memory.free(pointer));
    const glImports = makeGL(gl, memory);
    const audio = new GameAudio((path) => read(root, path));
    const network = new Network(memory, () => exports);
    let wakeLock: WakeLockSentinel | null = null;
    const persist = () => saved.save(flatten(data));

    const instance = await WebAssembly.instantiate(compiled, {
        wasi_snapshot_preview1: wasi.wasiImport,
        webgl: glImports.imports,
        spritekit: {
            canvas_size: (width: number, height: number) => {
                const view = memory.i32();
                view[width >> 2] = canvas.width;
                view[height >> 2] = canvas.height;
            },
            display_scale: () => devicePixelRatio || 1,
            languages: (out: number, capacity: number) => memory.writeString((navigator.languages ?? [navigator.language]).join(","), out, capacity),
            persist: () => { void persist(); },
            open_url: (url: number, length: number) => { window.open(memory.string(url, length), "_blank", "noopener"); },
            set_clipboard: (text: number, length: number) => { void navigator.clipboard?.writeText(memory.string(text, length)).catch(() => {}); },
            keep_awake: (awake: number) => {
                if (awake && !wakeLock) {
                    navigator.wakeLock?.request("screen").then((lock) => { wakeLock = lock; }, () => {});
                } else if (!awake && wakeLock) {
                    void wakeLock.release();
                    wakeLock = null;
                }
            },
            text_input: (show: number, x: number, y: number, width: number, height: number) => input.textInput(!!show, x, y, width, height),
            audio_load: (path: number, length: number) => { void audio.load(memory.string(path, length)); },
            audio_play: (path: number, length: number, rate: number, volume: number, loop: number) =>
                audio.play(memory.string(path, length), rate, volume, !!loop),
            audio_stop: (voice: number, fade: number) => audio.stop(voice, fade),
            audio_duration: (path: number, length: number) => audio.duration(memory.string(path, length)),
            audio_music: (path: number, length: number, start: number, end: number, volume: number, fade: number) =>
                audio.music(path ? memory.string(path, length) : null, start, end, volume, fade),
            audio_suspend: (suspended: number) => audio.suspend(!!suspended),
            fetch_start: (id: number, url: number, urlLength: number, method: number, methodLength: number,
                headers: number, headersLength: number, body: number, bodyLength: number, idle: number, deadline: number, cache: number) =>
                network.start(id, memory.string(url, urlLength), memory.string(method, methodLength),
                    memory.string(headers, headersLength), memory.u8().slice(body, body + bodyLength), idle, deadline, cache),
            fetch_cancel: (id: number) => network.cancel(id),
        },
    });
    exports = instance.exports as unknown as Exports;
    const module = exports;
    memory.attach(module);
    wasi.initialize(instance as unknown as { exports: { memory: WebAssembly.Memory; _initialize?: () => unknown } });

    // The canvas's backing store in device pixels, kept to its size on the page.
    const fit = (width: number, height: number) => {
        width = Math.max(1, Math.round(width));
        height = Math.max(1, Math.round(height));
        if (canvas.width === width && canvas.height === height) return false;
        canvas.width = width;
        canvas.height = height;
        return true;
    };
    const rect = canvas.getBoundingClientRect();
    fit(rect.width * devicePixelRatio, rect.height * devicePixelRatio);

    loading.starting();
    let ended = false;
    let endGame: () => void = () => {};
    const endedPromise = new Promise<void>((resolve) => { endGame = resolve; });
    const finish = () => {
        if (ended) return;
        ended = true;
        void persist();
        endGame();
    };
    try {
        module.__main_argc_argv(0, 0);
    } catch (error) {
        if (!(error instanceof WASIProcExit)) throw error;
        finish();
    }

    const observer = new ResizeObserver((entries) => {
        const entry = entries[entries.length - 1];
        const width = entry.contentRect.width * devicePixelRatio;
        const height = entry.contentRect.height * devicePixelRatio;
        // The device-pixel box is exact where it's the CSS size at this
        // ratio (an emulated ratio isn't in it).
        const box = entry.devicePixelContentBoxSize?.[0];
        const exact = box && Math.abs(box.inlineSize - width) < 2 && Math.abs(box.blockSize - height) < 2;
        const resized = exact ? fit(box.inlineSize, box.blockSize) : fit(width, height);
        if (resized && !ended) module.ska_web_resize(canvas.width, canvas.height);
    });
    try {
        observer.observe(canvas, { box: "device-pixel-content-box" });
    } catch {
        observer.observe(canvas);
    }
    document.addEventListener("visibilitychange", () => {
        if (!ended) module.ska_web_visibility(document.hidden ? 0 : 1);
    });
    addEventListener("pagehide", () => {
        if (!ended) module.ska_web_page_hide();
    });
    canvas.focus({ preventScroll: true });

    // The frames: the loading screen goes once the game has drawn a couple.
    let drawn = 0;
    const frame = () => {
        if (ended) return;
        try {
            input.pollGamepads();
            if (module.ska_web_frame() === 0) {
                observer.disconnect();
                finish();
                return;
            }
        } catch (error) {
            observer.disconnect();
            finish();
            if (error instanceof WASIProcExit) return;
            loading.fail(undefined, error instanceof Error ? error.message : String(error));
            console.error(error);
            return;
        }
        drawn += 1;
        if (drawn === 2) loading.done();
        requestAnimationFrame(frame);
    };
    requestAnimationFrame(frame);

    return {
        canvas,
        ended: endedPromise,
        readFile: (path: string) => read(root, path),
    };
}
