// The game's files as the module sees them: its WASI file system, in memory.
//
// The art, fonts, audio and resources come as one pack (`Web/Scripts/
// pack.mjs`), laid out as an APK's assets are, at the root. `/data` is what
// the game saves (`storage.ts` keeps it between visits) and `/tmp` is
// scratch: a capture lands there.

import { Directory, File, type Inode } from "@bjorn3/browser_wasi_shim";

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
