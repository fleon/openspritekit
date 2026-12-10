// The module's linear memory, seen from the page: typed views that follow it
// as it grows, its C strings, and its allocator (`ska_web_malloc` and
// `ska_web_free`, which the web shell exports for this).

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

    /** Called once the module is instantiated; imports reach memory only after. */
    attach(exports: ModuleExports): void {
        this.exports = exports;
    }

    private refresh(): void {
        const buffer = this.module.memory.buffer;
        if (buffer === this.buffer) return;
        this.buffer = buffer;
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
        return this.decoder.decode(bytes.subarray(pointer, end));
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
