// The module's WASI imports (`wasi_snapshot_preview1`), on the WASI shim.
//
// Without threads the game's worker holds the file system (`GameFiles`) and
// the shim answers every call. With threads, WASI's open files are the
// process's, shared by every thread, so one worker holds them (`serveFiles`)
// and each thread's instance asks it for every call on a file or a path,
// waiting for the answer on memory they share (`RemoteFiles`): the file
// worker writes what's read straight into the module's memory. What isn't
// a file (the clock, randomness, sleeping, the arguments and environment,
// standard output and error) is answered where the call is made.

import { ConsoleStdout, OpenFile, File, WASI, type Fd } from "@bjorn3/browser_wasi_shim";
import { lineLevel } from "./protocol.js";

type Log = (level: "log" | "warn" | "error", line: string) => void;
type Imports = Record<string, (...args: never[]) => unknown>;

const ERRNO_SUCCESS = 0;
const ERRNO_INVAL = 28;
const ERRNO_IO = 29;
const ERRNO_NOTSUP = 58;

/** The module's memory, as the shim reads it. */
interface Instance { exports: { memory: WebAssembly.Memory } }

/** A WASI answered whole by the shim, over `descriptors`. */
export function localWASI(args: string[], env: string[], descriptors: Fd[]): { wasi: WASI; imports: Imports } {
    const wasi = new WASI(args, env, descriptors, { debug: false });
    return { wasi, imports: withOwnTiming(wasi) };
}

/** Standard input, output and error, for a thread whose files are another worker's. */
export function consoleDescriptors(log: Log): Fd[] {
    return [
        new OpenFile(new File([])),
        ConsoleStdout.lineBuffered((line) => log("log", line)),
        ConsoleStdout.lineBuffered((line) => log(lineLevel(line), line)),
    ];
}

/**
 * A WASI whose files and paths are the file worker's (`files`), the rest
 * answered here by the shim over standard input, output and error.
 */
export function remoteWASI(args: string[], env: string[], log: Log, files: RemoteFiles): { wasi: WASI; imports: Imports } {
    const { wasi, imports } = localWASI(args, env, consoleDescriptors(log));
    for (const name of Object.keys(imports)) {
        if (name === "path_symlink") {
            imports[name] = ((...args: (number | bigint)[]) => files.call(name, args)) as never;
        } else if (name.startsWith("fd_") || name.startsWith("path_")) {
            const local = imports[name];
            // Standard input, output and error are this thread's own.
            imports[name] = ((...args: (number | bigint)[]) =>
                (args[0] as number) <= 2 ? (local as (...a: unknown[]) => unknown)(...args) : files.call(name, args)) as never;
        }
    }
    return { wasi, imports };
}

/**
 * The shim's imports, with sleeping that sleeps and randomness that reaches
 * shared memory: the shim spins through `poll_oneoff` and fills a shared
 * buffer from `Math.random`.
 */
function withOwnTiming(wasi: WASI): Imports {
    const imports = { ...wasi.wasiImport } as Imports;
    const memory = () => (wasi as unknown as { inst: Instance }).inst.exports.memory;
    // A worker sleeps on memory of its own; without shared memory (a page
    // that isn't cross-origin isolated) it can only spin, as the shim does.
    const sleeper = typeof SharedArrayBuffer === "function" ? new Int32Array(new SharedArrayBuffer(4)) : null;
    const sleep = (milliseconds: number) => {
        if (milliseconds <= 0) return;
        if (sleeper) {
            Atomics.wait(sleeper, 0, 0, milliseconds);
        } else {
            const end = performance.now() + milliseconds;
            while (performance.now() < end) { /* spin */ }
        }
    };
    imports.poll_oneoff = ((input: number, output: number, count: number, eventsOut: number) => {
        if (count === 0) return ERRNO_INVAL;
        const view = new DataView(memory().buffer);
        const now = () => BigInt(Math.round(performance.now() * 1e6));
        const wall = () => BigInt(Date.now()) * 1_000_000n;
        // Clock subscriptions only: the earliest one's deadline, then its event.
        let earliest: { userdata: bigint; wait: bigint } | null = null;
        for (let index = 0; index < count; index++) {
            const at = input + index * 48;
            if (view.getUint8(at + 8) !== 0) return ERRNO_NOTSUP;
            const clock = view.getUint32(at + 16, true);
            const timeout = view.getBigUint64(at + 24, true);
            const absolute = (view.getUint16(at + 40, true) & 1) !== 0;
            const current = clock === 0 ? wall() : now();
            const wait = absolute ? timeout - current : timeout;
            if (!earliest || wait < earliest.wait) earliest = { userdata: view.getBigUint64(at, true), wait };
        }
        if (!earliest) return ERRNO_INVAL;
        sleep(Number(earliest.wait > 0n ? earliest.wait : 0n) / 1e6);
        const after = new DataView(memory().buffer);
        after.setBigUint64(output, earliest.userdata, true);
        after.setUint16(output + 8, ERRNO_SUCCESS, true);
        after.setUint8(output + 10, 0);
        if (eventsOut) after.setUint32(eventsOut, 1, true);
        return ERRNO_SUCCESS;
    }) as never;
    imports.random_get = ((pointer: number, length: number) => {
        const bytes = new Uint8Array(length);
        for (let at = 0; at < length; at += 65536) crypto.getRandomValues(bytes.subarray(at, Math.min(at + 65536, length)));
        new Uint8Array(memory().buffer).set(bytes, pointer);
        return ERRNO_SUCCESS;
    }) as never;
    imports.sched_yield = (() => ERRNO_SUCCESS) as never;
    return imports;
}

// MARK: - Files over threads

/**
 * One thread's line to the file worker: a call goes as a message on its
 * port, and the answer comes back in `reply` (a flag and the errno), which
 * the thread waits on. A worker may wait; the file worker never does.
 */
export class RemoteFiles {
    private readonly reply = new Int32Array(new SharedArrayBuffer(8));

    constructor(private readonly port: MessagePort) {
        port.postMessage({ reply: this.reply });
    }

    call(name: string, args: (number | bigint)[]): number {
        Atomics.store(this.reply, 0, 0);
        this.port.postMessage([name, ...args]);
        while (Atomics.load(this.reply, 0) === 0) Atomics.wait(this.reply, 0, 0);
        return Atomics.load(this.reply, 1);
    }
}

/**
 * Answers the threads' calls on `port`, each on the shim over the one
 * file system, reading and writing the module's shared memory directly.
 */
export function serveFiles(port: MessagePort, imports: Imports, log: Log): void {
    let reply: Int32Array | null = null;
    port.onmessage = (event: MessageEvent<{ reply: Int32Array } | [string, ...(number | bigint)[]]>) => {
        const message = event.data;
        if (!Array.isArray(message)) {
            reply = message.reply;
            return;
        }
        if (!reply) return;
        const [name, ...args] = message;
        let result = ERRNO_IO;
        try {
            result = Number((imports[name] as (...a: unknown[]) => unknown)(...args) ?? ERRNO_SUCCESS);
        } catch (error) {
            log("error", `files: ${name} failed: ${error instanceof Error ? error.message : String(error)}`);
        }
        Atomics.store(reply, 1, result);
        Atomics.store(reply, 0, 1);
        Atomics.notify(reply, 0);
    };
}
