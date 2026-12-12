// The module's linear memory, seen from the host: typed views that follow it
// as it grows, its C strings, and its allocator (`ska_web_malloc` and
// `ska_web_free`, which the web shell exports for this). A threaded build's
// memory is shared between the game's workers (`threads.ts`): text is copied
// out before it's decoded, as a decoder takes no shared bytes.

export interface ModuleExports {
    memory: WebAssembly.Memory;
    ska_web_malloc(size: number): number;
    ska_web_free(pointer: number): void;
}

const GL_UNSIGNED_BYTE = 0x1401;
const GL_UNSIGNED_SHORT = 0x1403;
const GL_UNSIGNED_INT = 0x1405;
const GL_FLOAT = 0x1406;
const GL_HALF_FLOAT = 0x140b;
const GL_UNSIGNED_SHORT_4_4_4_4 = 0x8033;
const GL_UNSIGNED_SHORT_5_5_5_1 = 0x8034;
const GL_UNSIGNED_SHORT_5_6_5 = 0x8363;
const GL_UNSIGNED_INT_2_10_10_10_REV = 0x8368;

export class Memory {
    private exports: ModuleExports | null = null;
    private buffer: ArrayBuffer | null = null;
    private bytes = new Uint8Array(0);
    private ints = new Int32Array(0);
    private floats = new Float32Array(0);
    private shorts = new Uint16Array(0);
    private words = new Uint32Array(0);
    private readonly decoder = new TextDecoder();
    private readonly encoder = new TextEncoder();
    private shared = false;

    /** Called once the module is instantiated; imports reach memory only after. */
    attach(exports: ModuleExports): void {
        this.exports = exports;
    }

    private refresh(): void {
        const buffer = this.module.memory.buffer;
        if (buffer === this.buffer) return;
        this.buffer = buffer;
        this.shared = typeof SharedArrayBuffer !== "undefined" && buffer instanceof SharedArrayBuffer;
        this.bytes = new Uint8Array(buffer);
        this.ints = new Int32Array(buffer);
        this.floats = new Float32Array(buffer);
        this.shorts = new Uint16Array(buffer);
        this.words = new Uint32Array(buffer);
    }

    private get module(): ModuleExports {
        if (!this.exports) throw new Error("the module's memory isn't there yet");
        return this.exports;
    }

    u8(): Uint8Array { this.refresh(); return this.bytes; }
    i32(): Int32Array { this.refresh(); return this.ints; }
    f32(): Float32Array { this.refresh(); return this.floats; }

    /** The view GL reads pixels of `type` through. */
    view(type: number): Uint8Array | Uint16Array | Uint32Array | Float32Array {
        this.refresh();
        switch (type) {
            case GL_FLOAT: return this.floats;
            case GL_UNSIGNED_SHORT:
            case GL_HALF_FLOAT:
            case GL_UNSIGNED_SHORT_4_4_4_4:
            case GL_UNSIGNED_SHORT_5_5_5_1:
            case GL_UNSIGNED_SHORT_5_6_5:
                return this.shorts;
            case GL_UNSIGNED_INT:
            case GL_UNSIGNED_INT_2_10_10_10_REV:
                return this.words;
            case GL_UNSIGNED_BYTE:
            default:
                return this.bytes;
        }
    }

    alloc(size: number): number {
        return this.module.ska_web_malloc(Math.max(size, 1));
    }

    free(pointer: number): void {
        if (pointer) this.module.ska_web_free(pointer);
    }

    /** A C string at `pointer`, to its NUL or for `length` bytes. */
    string(pointer: number, length?: number): string {
        if (!pointer) return "";
        const bytes = this.u8();
        let end = pointer;
        if (length === undefined) {
            while (bytes[end] !== 0) end++;
        } else {
            end = pointer + length;
        }
        return this.decoder.decode(this.shared ? bytes.slice(pointer, end) : bytes.subarray(pointer, end));
    }

    /** `length` bytes at `pointer`, copied out of the module's memory. */
    bytesAt(pointer: number, length: number): Uint8Array<ArrayBuffer> {
        return this.u8().slice(pointer, pointer + length);
    }

    /** `text` as a NUL-terminated string in memory the caller frees. */
    allocString(text: string): number {
        const encoded = this.encoder.encode(text);
        const pointer = this.alloc(encoded.length + 1);
        const bytes = this.u8();
        bytes.set(encoded, pointer);
        bytes[pointer + encoded.length] = 0;
        return pointer;
    }

    /** Bytes in memory the caller frees, with their length. */
    allocBytes(data: Uint8Array): number {
        const pointer = this.alloc(data.length);
        this.u8().set(data, pointer);
        return pointer;
    }

    /**
     * Writes `text` at `out`, NUL-terminated within `capacity` bytes, cut at
     * a character's edge; returns the bytes written before the NUL.
     */
    writeString(text: string, out: number, capacity: number): number {
        if (capacity <= 0) return 0;
        let encoded = this.encoder.encode(text);
        if (encoded.length > capacity - 1) {
            let cut = capacity - 1;
            // Back off a UTF-8 continuation byte, so no character is split.
            while (cut > 0 && (encoded[cut] & 0xc0) === 0x80) cut--;
            encoded = encoded.subarray(0, cut);
        }
        const bytes = this.u8();
        bytes.set(encoded, out);
        bytes[out + encoded.length] = 0;
        return encoded.length;
    }
}

/**
 * The memory a threaded module imports (`env.memory`), its pages as the
 * module declares them, read from its import section: the host makes that
 * memory, shared, for every thread's instance. Null for a module that
 * imports none (a build without threads defines its own).
 */
export function importedMemory(wasm: Uint8Array): { initial: number; maximum: number; shared: boolean } | null {
    let at = 8;
    const byte = () => wasm[at++];
    const leb = () => {
        let result = 0, shift = 0, value: number;
        do {
            value = byte();
            result += (value & 0x7f) * 2 ** shift;
            shift += 7;
        } while (value & 0x80);
        return result;
    };
    const skipName = () => { const length = leb(); at += length; };
    while (at < wasm.length) {
        const id = byte();
        const size = leb();
        const end = at + size;
        if (id === 2) {
            const count = leb();
            for (let index = 0; index < count; index++) {
                skipName();
                skipName();
                const kind = byte();
                if (kind === 0) leb();
                else if (kind === 1) { byte(); const flags = leb(); leb(); if (flags & 1) leb(); }
                else if (kind === 3) { byte(); byte(); }
                else if (kind === 4) { byte(); leb(); }
                else if (kind === 2) {
                    const flags = leb();
                    const initial = leb();
                    const maximum = flags & 1 ? leb() : 65536;
                    return { initial, maximum, shared: (flags & 2) !== 0 };
                }
                else throw new Error(`the module's import section has an import of kind ${kind}`);
            }
            return null;
        }
        at = end;
    }
    return null;
}
