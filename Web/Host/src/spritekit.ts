// What the web shell asks of its host (`spritekit`, the shell's own imports:
// `CAndroidShell.h` and `CWASINetworking.h`). The game's worker answers
// them (`GameCalls`), most by asking the page. A thread of a threaded build
// that makes one has it sent to the game's worker, which answers it as its
// own; what it asks for back (the canvas's size, the display's scale) it
// reads from the pool's shared state, and the languages from its own
// navigator.

import type { Memory } from "./memory.js";

/** An argument as the module passes it: a number, or a pointer and a length
 *  that are UTF-8 text, text or none (a null pointer), or raw bytes. */
type Kind = "number" | "text" | "text?" | "bytes";

/** The calls a thread can send to the game's worker, by their arguments. */
const shapes: Record<string, Kind[]> = {
    persist: [],
    open_url: ["text"],
    set_clipboard: ["text"],
    keep_awake: ["number"],
    text_input: ["number", "number", "number", "number", "number"],
    services_call: ["text", "text"],
    audio_load: ["text"],
    audio_play: ["text", "number", "number", "number", "number"],
    audio_stop: ["number", "number"],
    audio_sound_level: ["number"],
    audio_duration: ["text"],
    audio_music: ["text?", "number", "number", "number", "number"],
    audio_suspend: ["number"],
    fetch_start: ["number", "text", "text", "text", "bytes", "number", "number", "number"],
    fetch_cancel: ["number"],
};

export type Value = number | string | null | Uint8Array;

/** The answers, with every argument read out of the module's memory. */
export interface GameCalls {
    persist(): void;
    open_url(url: string): void;
    set_clipboard(text: string): void;
    keep_awake(awake: number): void;
    text_input(show: number, x: number, y: number, width: number, height: number): void;
    /** A call to one of the page's services, its arguments as JSON (`services.ts`). */
    services_call(name: string, json: string): void;
    audio_load(path: string): void;
    /** A looping sound plays on `voice`, the id `audio_play` returned. */
    audio_play(path: string, rate: number, volume: number, pan: number, loop: number, voice: number): void;
    audio_stop(voice: number, fade: number): void;
    audio_sound_level(level: number): void;
    audio_duration(path: string): number;
    audio_music(path: string | null, start: number, end: number, volume: number, fade: number): void;
    audio_suspend(suspended: number): void;
    fetch_start(id: number, url: string, method: string, headers: string, body: Uint8Array, idle: number, deadline: number, cache: number): void;
    fetch_cancel(id: number): void;
}

/** What a thread sends the game's worker for a call it made. */
export interface ThreadCall { type: "call"; name: keyof GameCalls; values: Value[] }

function read(memory: Memory, kinds: Kind[], raw: number[]): Value[] {
    const values: Value[] = [];
    let at = 0;
    for (const kind of kinds) {
        if (kind === "number") {
            values.push(raw[at++]);
            continue;
        }
        const pointer = raw[at++], length = raw[at++];
        if (kind === "bytes") values.push(memory.bytesAt(pointer, length));
        else values.push(kind === "text?" && !pointer ? null : memory.string(pointer, length));
    }
    return values;
}

interface Where {
    memory: Memory;
    /** The canvas's size in pixels and the display's scale. */
    canvas(): { width: number; height: number; scale: number };
    /** A new sound voice's id. */
    voice(): number;
}

/** The imports of the game's own instance, answered by `calls`. */
export function gameImports(where: Where, calls: GameCalls): Record<string, (...args: never[]) => unknown> {
    const imports = common(where);
    for (const [name, kinds] of Object.entries(shapes)) {
        const call = calls[name as keyof GameCalls] as (...values: Value[]) => unknown;
        imports[name] = ((...raw: number[]) => {
            const values = read(where.memory, kinds, raw);
            if (name === "audio_play") {
                const voice = raw[raw.length - 1] ? where.voice() : 0;
                call(...values, voice);
                return voice;
            }
            return call(...values);
        }) as never;
    }
    return imports;
}

/** The imports of a thread's instance: its calls go to the game's worker. */
export function threadImports(where: Where, send: (call: ThreadCall) => void): Record<string, (...args: never[]) => unknown> {
    const imports = common(where);
    for (const [name, kinds] of Object.entries(shapes)) {
        imports[name] = ((...raw: number[]) => {
            const values = read(where.memory, kinds, raw);
            if (name === "audio_play") {
                const voice = raw[raw.length - 1] ? where.voice() : 0;
                send({ type: "call", name, values: [...values, voice] });
                return voice;
            }
            send({ type: "call", name: name as keyof GameCalls, values });
            // A thread can't wait for the game's answer: a duration is unknown to it.
            return name === "audio_duration" ? -1 : undefined;
        }) as never;
    }
    return imports;
}

/** Answers a call a thread sent. */
export function answer(calls: GameCalls, call: ThreadCall): void {
    (calls[call.name] as (...values: Value[]) => unknown)(...call.values);
}

function common(where: Where): Record<string, (...args: never[]) => unknown> {
    return {
        canvas_size: ((width: number, height: number) => {
            const canvas = where.canvas();
            const view = where.memory.i32();
            view[width >> 2] = canvas.width;
            view[height >> 2] = canvas.height;
        }) as never,
        display_scale: (() => where.canvas().scale || 1) as never,
        languages: ((out: number, capacity: number) =>
            where.memory.writeString((navigator.languages ?? [navigator.language]).join(","), out, capacity)) as never,
    };
}

/** Every import name the host answers in `spritekit`, for `check-imports.mjs`. */
export const answeredNames = [...Object.keys(shapes), "canvas_size", "display_scale", "languages"];
