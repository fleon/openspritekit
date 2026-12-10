#!/usr/bin/env node
// Packs a folder of the game's files (laid out as an APK's assets are: the
// asset index and its pages, fonts/, audio/, the resource folders) into the
// one file the page fetches, `files.pack`: `OSKP`, a little-endian u32
// manifest length, the manifest (JSON: [path, offset, length] each), then
// the files' bytes. The page unpacks it into the module's file system
// (`Host/src/files.ts`).
//
//   node Web/Scripts/pack.mjs <folder> <out.pack>

import { readdirSync, readFileSync, statSync, writeFileSync } from "node:fs";
import { join, relative, sep } from "node:path";

const [folder, out] = process.argv.slice(2);
if (!folder || !out) {
    console.error("usage: pack.mjs <folder> <out.pack>");
    process.exit(2);
}

function walk(directory) {
    return readdirSync(directory).sort().flatMap((name) => {
        if (name.startsWith(".")) return [];
        const path = join(directory, name);
        return statSync(path).isDirectory() ? walk(path) : [path];
    });
}

const paths = walk(folder);
const manifest = [];
const blobs = [];
let offset = 0;
for (const path of paths) {
    const data = readFileSync(path);
    manifest.push([relative(folder, path).split(sep).join("/"), offset, data.length]);
    blobs.push(data);
    offset += data.length;
}
const header = Buffer.from(JSON.stringify(manifest));
const length = Buffer.alloc(4);
length.writeUInt32LE(header.length);
writeFileSync(out, Buffer.concat([Buffer.from("OSKP"), length, header, ...blobs]));
console.log(`packed ${paths.length} files, ${(offset / 1048576).toFixed(1)} MB, into ${out}`);
