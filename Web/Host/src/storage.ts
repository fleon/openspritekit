// What the game saves (`/data`) kept between visits, in IndexedDB under the
// game's key: read by the page before the game starts, and written by the
// page whenever the game's worker sends it `/data` (the shell's `persist`:
// when its user defaults changed, and as the page hides or the game quits).
// The page writes it, not a worker: a closing tab throws its workers' queued
// work away, and a write the page starts as it hides still runs. A store's
// page that keeps saves in its cloud (`PageServices.cloud`) is handed the same
// files as one (`encodeSaved`), and the newer of the two copies wins as the
// game starts.

const databaseName = "openspritekit";
const storeName = "data";

function open(): Promise<IDBDatabase> {
    return new Promise((resolve, reject) => {
        const request = indexedDB.open(databaseName, 1);
        request.onupgradeneeded = () => request.result.createObjectStore(storeName);
        request.onsuccess = () => resolve(request.result);
        request.onerror = () => reject(request.error ?? new Error("IndexedDB wouldn't open"));
    });
}

/** What the game saved, and when it was kept (milliseconds since 1970; 0 unknown). */
export interface Saved {
    files: Map<string, Uint8Array>;
    savedAt: number;
}

const magic = new TextEncoder().encode("OSKSAVE1");

/** `saved` as one file, for a store's cloud (`PageServices.cloud`): the
 *  magic, a header's length (4 bytes, little-endian), the header (JSON: when
 *  it was kept, and each file's path and size), then the files' bytes. */
export function encodeSaved(saved: Saved): Uint8Array {
    const files = [...saved.files];
    const header = new TextEncoder().encode(JSON.stringify({
        savedAt: saved.savedAt,
        files: files.map(([path, data]) => ({ path, size: data.length })),
    }));
    const size = files.reduce((total, [, data]) => total + data.length, magic.length + 4 + header.length);
    const bytes = new Uint8Array(size);
    bytes.set(magic, 0);
    new DataView(bytes.buffer).setUint32(magic.length, header.length, true);
    bytes.set(header, magic.length + 4);
    let at = magic.length + 4 + header.length;
    for (const [, data] of files) {
        bytes.set(data, at);
        at += data.length;
    }
    return bytes;
}

/** A file `encodeSaved` wrote; null if it isn't one. */
export function decodeSaved(bytes: Uint8Array): Saved | null {
    try {
        if (bytes.length < magic.length + 4 || magic.some((byte, index) => bytes[index] !== byte)) return null;
        const length = new DataView(bytes.buffer, bytes.byteOffset, bytes.byteLength).getUint32(magic.length, true);
        let at = magic.length + 4;
        const header = JSON.parse(new TextDecoder().decode(bytes.subarray(at, at + length))) as {
            savedAt?: number; files?: { path: string; size: number }[];
        };
        at += length;
        const files = new Map<string, Uint8Array>();
        for (const { path, size } of header.files ?? []) {
            if (at + size > bytes.length) return null;
            files.set(path, bytes.slice(at, at + size));
            at += size;
        }
        return { files, savedAt: typeof header.savedAt === "number" ? header.savedAt : 0 };
    } catch {
        return null;
    }
}

/** A digest of `files` (FNV-1a over each path and its bytes), to tell a
 *  save that changed nothing from one that did. */
export function savedDigest(files: Map<string, Uint8Array>): string {
    let hash = 0x811c9dc5;
    const mix = (byte: number) => { hash = Math.imul(hash ^ byte, 0x01000193); };
    const encoder = new TextEncoder();
    for (const [path, data] of [...files].sort(([a], [b]) => (a < b ? -1 : 1))) {
        for (const byte of encoder.encode(path)) mix(byte);
        mix(0);
        for (let index = 0; index < data.length; index++) mix(data[index]);
        mix(0);
    }
    return `${files.size}:${(hash >>> 0).toString(16)}`;
}

export class SavedData {
    private database: Promise<IDBDatabase> | null = null;
    private writing: Promise<void> = Promise.resolve();

    constructor(private readonly key: string) {}

    private db(): Promise<IDBDatabase> {
        this.database ??= open();
        return this.database;
    }

    /** The files saved last time, by path under `/data`, and when; none if
     *  storage is off. (A copy kept before the time was kept says 0.) */
    async load(): Promise<Saved> {
        try {
            const database = await this.db();
            return await new Promise((resolve, reject) => {
                const request = database.transaction(storeName, "readonly").objectStore(storeName).get(this.key);
                request.onsuccess = () => {
                    const kept = request.result as unknown;
                    if (kept instanceof Map) resolve({ files: kept, savedAt: 0 });
                    else if (kept && typeof kept === "object" && (kept as Saved).files instanceof Map) resolve(kept as Saved);
                    else resolve({ files: new Map(), savedAt: 0 });
                };
                request.onerror = () => reject(request.error);
            });
        } catch (error) {
            console.warn("saved data: none read back", error);
            return { files: new Map(), savedAt: 0 };
        }
    }

    /** Keeps `files`, saved at `savedAt` (now), after any write already under way. */
    save(files: Map<string, Uint8Array>, savedAt = Date.now()): Promise<void> {
        // Copied now: the module's buffers may change before the write runs.
        const copy: Saved = { files: new Map([...files].map(([path, data]) => [path, data.slice()])), savedAt };
        this.writing = this.writing.then(async () => {
            try {
                const database = await this.db();
                await new Promise<void>((resolve, reject) => {
                    const transaction = database.transaction(storeName, "readwrite");
                    transaction.objectStore(storeName).put(copy, this.key);
                    transaction.oncomplete = () => resolve();
                    transaction.onerror = () => reject(transaction.error);
                });
            } catch (error) {
                console.warn("saved data: not kept", error);
            }
        });
        return this.writing;
    }
}
