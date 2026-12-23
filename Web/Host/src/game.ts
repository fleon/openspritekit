// The game's worker: the module's instance, drawing WebGL 2 on the page's
// canvas through an OffscreenCanvas, run a frame at a time as the page asks
// (`index.ts`), with the page's input handed to it as it comes.
//
// A threaded build's module imports shared memory. This worker makes it,
// starts the file worker that holds the game's files (`files` below) and
// the pool of workers that run its threads (`threads.ts`, `thread` below),
// and waits for every one before the game starts, so a thread the game
// starts runs at once. Every thread can wait (a lock, a condition), since
// none of them is the page's.

import { WASIProcExit } from "@bjorn3/browser_wasi_shim";
import { GameFiles } from "./files.js";
import { Memory, type ModuleExports } from "./memory.js";
import { Network, type NetworkExports } from "./network.js";
import type { GameMessage, PageMessage, StartMessage } from "./protocol.js";
import { answer, gameImports, threadImports, type GameCalls, type ThreadCall } from "./spritekit.js";
import { ThreadPool } from "./threads.js";
import { localWASI, remoteWASI, RemoteFiles, serveFiles } from "./wasi.js";
import { makeGL } from "./webgl.js";

interface Exports extends ModuleExports, NetworkExports {
    _initialize?(): void;
    __main_argc_argv(argc: number, argv: number): number;
    ska_web_frame(): number;
    ska_web_resize(width: number, height: number): void;
    ska_web_visibility(visible: number): void;
    ska_web_page_hide(): void;
    ska_web_pointer(phase: number, id: number, x: number, y: number): void;
    ska_web_key(usage: number, modifiers: number): void;
    ska_web_back(): number;
    ska_web_text(bytes: number, length: number): void;
    ska_web_gamepad(kind: number, pad: number, button: number, x: number, y: number): void;
    /** Missing from a module built before the page's services. */
    ska_web_services?(bytes: number, length: number): void;
}

type Log = (level: "log" | "warn" | "error", line: string) => void;
type Imports = Record<string, Record<string, unknown>>;

const workerURL = () => new URL(import.meta.url);

/** What the game's worker hands the file worker. */
interface FilesMessage {
    type: "files";
    saved: Map<string, Uint8Array>;
    pack: ArrayBuffer;
    memory: WebAssembly.Memory;
    ports: MessagePort[];
}

/** What the game's worker hands each of the pool's workers. */
interface ThreadMessage {
    type: "thread";
    module: WebAssembly.Module;
    memory: WebAssembly.Memory;
    pool: SharedArrayBuffer;
    slot: number;
    files: MessagePort;
    args: string[];
    env: string[];
}

/** What the file and thread workers say back. */
type HelperMessage =
    | { type: "ready" }
    | { type: "log"; level: "log" | "warn" | "error"; line: string }
    | { type: "failed"; message: string }
    | { type: "exit" }
    | { type: "file"; id: number; bytes: Uint8Array | null }
    | { type: "saved"; files: Map<string, Uint8Array> }
    | ThreadCall;

/** Starts whichever worker the first message says this one is. */
export function main(): void {
    self.onmessage = (event: MessageEvent<StartMessage | FilesMessage | ThreadMessage>) => {
        const message = event.data;
        if (message.type === "start") void game(message);
        else if (message.type === "files") void files(message);
        else if (message.type === "thread") void thread(message);
    };
}

function post(message: GameMessage | HelperMessage, transfer: Transferable[] = []): void {
    (self as unknown as Worker).postMessage(message, transfer);
}

const describe = (error: unknown) => (error instanceof Error ? error.message : String(error));

/** The module's imported memory, by the names it imports it under. */
function memoryImport(module: WebAssembly.Module): { module: string; name: string } | null {
    return WebAssembly.Module.imports(module).find((entry) => entry.kind === "memory") ?? null;
}

/** Imports the module has that `imports` doesn't answer, answered by failing. */
function refuseTheRest(module: WebAssembly.Module, imports: Imports, why: (name: string) => string): void {
    for (const entry of WebAssembly.Module.imports(module)) {
        if (entry.kind !== "function") continue;
        imports[entry.module] ??= {};
        imports[entry.module][entry.name] ??= () => { throw new Error(why(`${entry.module}.${entry.name}`)); };
    }
}

// MARK: - The game

async function game(start: StartMessage): Promise<void> {
    const log: Log = (level, line) => post({ type: "log", level, line });
    const pending: PageMessage[] = [];
    self.onmessage = (event: MessageEvent<PageMessage>) => pending.push(event.data);
    try {
        await run(start, log, pending);
    } catch (error) {
        post({ type: "failed", message: describe(error) });
    }
}

async function run(start: StartMessage, log: Log, pending: PageMessage[]): Promise<void> {
    const canvas = start.canvas;
    canvas.width = start.width;
    canvas.height = start.height;
    let scale = start.scale;
    const gl = canvas.getContext("webgl2", {
        alpha: false, antialias: false, depth: false, stencil: true,
        premultipliedAlpha: true, preserveDrawingBuffer: false, powerPreference: "high-performance",
    });
    if (!gl) throw new Error("WebGL 2 isn't available to the game's worker");

    const memory = new Memory();
    let exports: Exports | null = null;
    const threaded = start.memory !== null;
    const imported = memoryImport(start.module);
    let shared: WebAssembly.Memory | null = null;
    let pool: ThreadPool | null = null;
    let filesWorker: Worker | null = null;
    let localFiles: GameFiles | null = null;
    const threadWorkers: Worker[] = [];
    let wasi: ReturnType<typeof localWASI>;

    // Calls the page answers, from this thread or a thread's.
    const durations = new Map<string, number>();
    const network = new Network(memory, () => exports);
    // The page keeps `/data`: the file worker sends it there, or this one.
    const persist = () => {
        if (filesWorker) filesWorker.postMessage({ type: "persist" });
        else if (localFiles) post({ type: "saved", files: localFiles.saved() });
    };
    const calls: GameCalls = {
        persist,
        open_url: (url) => post({ type: "openURL", url }),
        set_clipboard: (text) => post({ type: "clipboard", text }),
        keep_awake: (awake) => post({ type: "keepAwake", awake: !!awake }),
        text_input: (show, x, y, width, height) => post({ type: "textInput", show: !!show, x, y, width, height }),
        services_call: (name, json) => post({ type: "services", name, arguments: json }),
        audio_load: (path) => post({ type: "audio", command: { op: "load", path } }),
        audio_play: (path, rate, volume, pan, loop, voice) => post({ type: "audio", command: { op: "play", path, rate, volume, pan, loop: !!loop, voice } }),
        audio_stop: (voice, fade) => post({ type: "audio", command: { op: "stop", voice, fade } }),
        audio_sound_level: (level) => post({ type: "audio", command: { op: "soundLevel", level } }),
        audio_duration: (path) => durations.get(path) ?? -1,
        audio_music: (path, start, end, volume, fade) => post({ type: "audio", command: { op: "music", path, start, end, volume, fade } }),
        audio_suspend: (suspended) => post({ type: "audio", command: { op: "suspend", suspended: !!suspended } }),
        fetch_start: (id, url, method, headers, body, idle, deadline, cache) =>
            network.start(id, url, method, headers, body as Uint8Array<ArrayBuffer>, idle, deadline, cache),
        fetch_cancel: (id) => network.cancel(id),
    };

    let finished = false;
    const fail = (message: string) => {
        if (finished) return;
        finished = true;
        post({ type: "failed", message });
        for (const worker of threadWorkers) worker.terminate();
    };
    const end = () => {
        if (finished) return;
        finished = true;
        persist();
        post({ type: "ended" });
    };
    const helperMessage = (event: MessageEvent<HelperMessage>) => {
        const message = event.data;
        if (message.type === "log") post(message);
        else if (message.type === "call") answer(calls, message);
        else if (message.type === "failed") fail(message.message);
        else if (message.type === "exit") end();
        else if (message.type === "file") post(message, message.bytes ? [message.bytes.buffer] : []);
        else if (message.type === "saved") post(message);
    };

    if (threaded) {
        if (!start.memory || !imported) throw new Error("a threaded module imports its memory");
        shared = new WebAssembly.Memory({ initial: start.memory.initial, maximum: start.memory.maximum, shared: true });
        pool = new ThreadPool(undefined, (line) => log("error", line));
        pool.setCanvas(canvas.width, canvas.height, scale);

        // The file worker, with a line to it for this thread and each of the pool's.
        const lines = Array.from({ length: pool.size + 1 }, () => new MessageChannel());
        filesWorker = new Worker(workerURL(), { type: "module", name: "files" });
        const filesReady = ready(filesWorker, helperMessage);
        const filesMessage: FilesMessage = { type: "files", saved: start.saved, pack: start.pack, memory: shared, ports: lines.map((line) => line.port2) };
        filesWorker.postMessage(filesMessage, [start.pack, ...lines.map((line) => line.port2)]);
        await filesReady;

        const started: Promise<void>[] = [];
        for (let slot = 0; slot < pool.size; slot++) {
            const worker = new Worker(workerURL(), { type: "module", name: `thread ${slot + 1}` });
            threadWorkers.push(worker);
            started.push(ready(worker, helperMessage));
            const message: ThreadMessage = {
                type: "thread", module: start.module, memory: shared, pool: pool.buffer, slot,
                files: lines[slot + 1].port1, args: [start.name, ...start.args], env: start.env,
            };
            worker.postMessage(message, [lines[slot + 1].port1]);
        }
        await Promise.all(started);
        wasi = remoteWASI([start.name, ...start.args], start.env, log, new RemoteFiles(lines[0].port1));
    } else {
        localFiles = GameFiles.open(new Uint8Array(start.pack), start.saved);
        wasi = localWASI([start.name, ...start.args], start.env, localFiles.descriptors(log));
    }

    const glImports = makeGL(gl, memory);
    const imports: Imports = {
        wasi_snapshot_preview1: wasi.imports,
        webgl: glImports.imports,
        spritekit: gameImports({
            memory,
            canvas: () => ({ width: canvas.width, height: canvas.height, scale }),
            voice: (() => { let next = 1; return () => (pool ? pool.voice() : next++); })(),
        }, calls),
    };
    if (shared && imported && pool) {
        imports[imported.module] = { [imported.name]: shared };
        const spawning = pool;
        imports.wasi = { "thread-spawn": (argument: number) => spawning.spawn(argument) };
    }
    const instance = await WebAssembly.instantiate(start.module, imports as WebAssembly.Imports);
    const instanceExports = instance.exports as unknown as Exports;
    const moduleMemory = shared ?? instanceExports.memory;
    exports = { ...instanceExports, memory: moduleMemory } as Exports;
    memory.attach(exports);
    wasi.wasi.initialize({ exports: { memory: moduleMemory, _initialize: instanceExports._initialize } } as never);
    const module = exports;

    try {
        module.__main_argc_argv(0, 0);
    } catch (error) {
        if (!(error instanceof WASIProcExit)) throw error;
        end();
    }
    post({ type: "started", threads: threaded });

    const handle = (message: PageMessage) => {
        // A finished game's files can still be read (a capture).
        if (finished && message.type !== "readFile") return;
        try {
            switch (message.type) {
                case "frame": {
                    const running = module.ska_web_frame() !== 0;
                    post({ type: "framed", running });
                    if (!running) end();
                    break;
                }
                case "resize":
                    canvas.width = message.width;
                    canvas.height = message.height;
                    scale = message.scale;
                    pool?.setCanvas(message.width, message.height, message.scale);
                    module.ska_web_resize(message.width, message.height);
                    break;
                case "visibility":
                    module.ska_web_visibility(message.visible ? 1 : 0);
                    break;
                case "pagehide":
                    module.ska_web_page_hide();
                    break;
                case "pointer":
                    module.ska_web_pointer(message.phase, message.id, message.x, message.y);
                    break;
                case "key":
                    module.ska_web_key(message.usage, message.modifiers);
                    break;
                case "back":
                    module.ska_web_back();
                    break;
                case "text": {
                    const bytes = new TextEncoder().encode(message.text);
                    const pointer = memory.allocBytes(bytes);
                    module.ska_web_text(pointer, bytes.length);
                    memory.free(pointer);
                    break;
                }
                case "gamepad":
                    module.ska_web_gamepad(message.kind, message.pad, message.button, message.x, message.y);
                    break;
                case "services": {
                    if (!module.ska_web_services) break;
                    const bytes = new TextEncoder().encode(JSON.stringify(message.events));
                    const pointer = memory.allocBytes(bytes);
                    module.ska_web_services(pointer, bytes.length);
                    memory.free(pointer);
                    break;
                }
                case "audioDecoded":
                    durations.set(message.path, message.duration);
                    break;
                case "readFile":
                    if (filesWorker) {
                        filesWorker.postMessage({ type: "readFile", id: message.id, path: message.path });
                    } else {
                        const bytes = localFiles?.read(message.path)?.slice() ?? null;
                        post({ type: "file", id: message.id, bytes }, bytes ? [bytes.buffer] : []);
                    }
                    break;
            }
        } catch (error) {
            if (error instanceof WASIProcExit) {
                if (message.type === "frame") post({ type: "framed", running: false });
                end();
                return;
            }
            fail(describe(error));
        }
    };
    self.onmessage = (event: MessageEvent<PageMessage>) => handle(event.data);
    for (const message of pending.splice(0)) handle(message);
}

/** Settles once `worker` says it's ready, and hands its later messages to `listen`. */
function ready(worker: Worker, listen: (event: MessageEvent<HelperMessage>) => void): Promise<void> {
    return new Promise((resolve, reject) => {
        worker.onmessage = (event: MessageEvent<HelperMessage>) => {
            if (event.data.type === "ready") resolve();
            else if (event.data.type === "failed") reject(new Error(event.data.message));
            else listen(event);
        };
        worker.onerror = (event) => {
            event.preventDefault();
            reject(new Error(event.message || "a worker of the game's failed to start"));
        };
    });
}

// MARK: - The file worker

async function files(message: FilesMessage): Promise<void> {
    const log: Log = (level, line) => post({ type: "log", level, line });
    try {
        const files = GameFiles.open(new Uint8Array(message.pack), message.saved);
        const { wasi, imports } = localWASI([], [], files.descriptors(log));
        (wasi as unknown as { inst: unknown }).inst = { exports: { memory: message.memory } };
        for (const port of message.ports) serveFiles(port, imports, log);
        self.onmessage = (event: MessageEvent<{ type: "persist" } | { type: "readFile"; id: number; path: string }>) => {
            const request = event.data;
            if (request.type === "persist") post({ type: "saved", files: files.saved() });
            else {
                const bytes = files.read(request.path)?.slice() ?? null;
                post({ type: "file", id: request.id, bytes }, bytes ? [bytes.buffer] : []);
            }
        };
        post({ type: "ready" });
    } catch (error) {
        post({ type: "failed", message: `the game's files: ${describe(error)}` });
    }
}

// MARK: - A pool's worker

interface ThreadExports { wasi_thread_start(id: number, argument: number): void }

async function thread(message: ThreadMessage): Promise<void> {
    const log: Log = (level, line) => post({ type: "log", level, line });
    try {
        const pool = new ThreadPool(message.pool, (line) => log("error", line));
        const memory = new Memory();
        const { wasi, imports: wasiImports } = remoteWASI(message.args, message.env, log, new RemoteFiles(message.files));
        const imported = memoryImport(message.module);
        if (!imported) throw new Error("a threaded module imports its memory");
        const imports: Imports = {
            [imported.module]: { [imported.name]: message.memory },
            wasi_snapshot_preview1: wasiImports,
            wasi: { "thread-spawn": (argument: number) => pool.spawn(argument) },
            spritekit: threadImports({ memory, canvas: () => pool.canvas(), voice: () => pool.voice() }, (call) => post(call)),
        };
        // GL is current on the game's thread alone: the renderer draws there.
        refuseTheRest(message.module, imports, (name) => `${name} was called on a thread that isn't the game's, which alone draws`);
        const instance = await WebAssembly.instantiate(message.module, imports as WebAssembly.Imports);
        const exports = instance.exports as unknown as ThreadExports;
        memory.attach({ memory: message.memory } as ModuleExports);
        (wasi as unknown as { inst: unknown }).inst = { exports: { memory: message.memory } };
        post({ type: "ready" });
        pool.serve(message.slot, (id, argument) => {
            try {
                exports.wasi_thread_start(id, argument);
            } catch (error) {
                if (error instanceof WASIProcExit) post({ type: "exit" });
                else post({ type: "failed", message: `thread ${id}: ${describe(error)}` });
            }
        });
    } catch (error) {
        post({ type: "failed", message: `a thread's worker: ${describe(error)}` });
    }
}
