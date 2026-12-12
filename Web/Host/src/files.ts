// The game's files as the module sees them: its WASI file system, in memory.
//
// The art, fonts, audio and resources come as one pack (`Web/Scripts/
// pack.mjs`), laid out as an APK's assets are, at the root. `/data` is what
// the game saves (`storage.ts` keeps it between visits) and `/tmp` is
// scratch: a capture lands there.

import { ConsoleStdout, Directory, File, OpenFile, PreopenDirectory, type Fd, type Inode } from "@bjorn3/browser_wasi_shim";
import { lineLevel } from "./protocol.js";
import { SavedData } from "./storage.js";

const magic = "OSKP";

/** The files in a pack: `OSKP`, a little-endian u32 manifest length, the
 *  manifest (JSON: path, offset, length), then the files' bytes. */
export function unpack(pack: Uint8Array): Map<string, Uint8Array> {
    const header = new TextDecoder().decode(pack.subarray(0, 4));
    if (header !== magic) throw new Error("the game's files aren't a pack (no OSKP header)");
    const length = new DataView(pack.buffer, pack.byteOffset + 4, 4).getUint32(0, true);
    const manifest = JSON.parse(new TextDecoder().decode(pack.subarray(8, 8 + length))) as [string, number, number][];
    const base = 8 + length;
    const files = new Map<string, Uint8Array>();
    for (const [path, offset, size] of manifest) {
        files.set(path, pack.subarray(base + offset, base + offset + size));
    }
    return files;
}

/** A tree of the shim's directories from flat paths. */
export function tree(files: Map<string, Uint8Array>): Directory {
    const root = new Directory(new Map());
    for (const [path, data] of files) {
        const parts = path.split("/").filter(Boolean);
        let directory = root;
        for (const part of parts.slice(0, -1)) {
            let next = directory.contents.get(part);
            if (!(next instanceof Directory)) {
                next = new Directory(new Map());
                directory.contents.set(part, next);
            }
            directory = next as Directory;
        }
        directory.contents.set(parts[parts.length - 1], new File(data));
    }
    return root;
}

/** Every file under `directory`, by its path from there. */
export function flatten(directory: Directory, prefix = ""): Map<string, Uint8Array> {
    const files = new Map<string, Uint8Array>();
    for (const [name, inode] of directory.contents as Map<string, Inode>) {
        const path = prefix ? `${prefix}/${name}` : name;
        if (inode instanceof File) files.set(path, inode.data);
        else if (inode instanceof Directory) flatten(inode, path).forEach((data, key) => files.set(key, data));
    }
    return files;
}

/** The file at `path` from the root, or null. */
export function read(root: Directory, path: string): Uint8Array | null {
    let inode: Inode | undefined = root;
    for (const part of path.split("/").filter(Boolean)) {
        if (!(inode instanceof Directory)) return null;
        inode = inode.contents.get(part);
    }
    return inode instanceof File ? inode.data : null;
}

/**
 * The game's whole file system: the pack at the root, what it saved in
 * `/data` (kept between visits by `SavedData`) and scratch in `/tmp`. One
 * per game: in the game's worker for a build without threads, and in a
 * worker of its own for one with them, whose threads share its open files
 * as WASI's threads do (`wasi.ts`).
 */
export class GameFiles {
    private constructor(
        readonly root: Directory,
        private readonly data: Directory,
        private readonly saved: SavedData,
    ) {}

    static async open(pack: Uint8Array, key: string): Promise<GameFiles> {
        const saved = new SavedData(key);
        const root = tree(unpack(pack));
        const data = tree(await saved.load());
        root.contents.set("data", data);
        root.contents.set("tmp", new Directory(new Map()));
        return new GameFiles(root, data, saved);
    }

    /** The descriptors a WASI instance starts with: standard input, output
     *  and error, then the root, preopened. */
    descriptors(log: (level: "log" | "warn" | "error", line: string) => void): Fd[] {
        return [
            new OpenFile(new File([])),
            ConsoleStdout.lineBuffered((line) => log("log", line)),
            ConsoleStdout.lineBuffered((line) => log(lineLevel(line), line)),
            new PreopenDirectory("/", this.root.contents),
        ];
    }

    /** Keeps what the game saved. */
    persist(): Promise<void> {
        return this.saved.save(flatten(this.data));
    }

    read(path: string): Uint8Array | null {
        return read(this.root, path);
    }
}
