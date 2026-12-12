// What the game saves (`/data`) kept between visits, in IndexedDB under the
// game's key: read by the page before the game starts, and written by the
// page whenever the game's worker sends it `/data` (the shell's `persist`:
// when its user defaults changed, and as the page hides or the game quits).
// The page writes it, not a worker: a closing tab throws its workers' queued
// work away, and a write the page starts as it hides still runs.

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

export class SavedData {
    private database: Promise<IDBDatabase> | null = null;
    private writing: Promise<void> = Promise.resolve();

    constructor(private readonly key: string) {}

    private db(): Promise<IDBDatabase> {
        this.database ??= open();
        return this.database;
    }

    /** The files saved last time, by path under `/data`; none if storage is off. */
    async load(): Promise<Map<string, Uint8Array>> {
        try {
            const database = await this.db();
            return await new Promise((resolve, reject) => {
                const request = database.transaction(storeName, "readonly").objectStore(storeName).get(this.key);
                request.onsuccess = () => resolve(request.result instanceof Map ? request.result : new Map());
                request.onerror = () => reject(request.error);
            });
        } catch (error) {
            console.warn("saved data: none read back", error);
            return new Map();
        }
    }

    /** Keeps `files`, after any write already under way. */
    save(files: Map<string, Uint8Array>): Promise<void> {
        // Copied now: the module's buffers may change before the write runs.
        const copy = new Map([...files].map(([path, data]) => [path, data.slice()]));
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
