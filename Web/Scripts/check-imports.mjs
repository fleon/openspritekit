#!/usr/bin/env node
// Checks that the page answers every import a linked module has: each GL
// call (`webgl`) in Host/src/webgl.ts and each of the shell's own
// (`spritekit`) in Host/src/index.ts. WASI's are the shim's. Run by
// build.sh after the link, so a GL call the renderer starts making can't
// reach a player as a missing import.
//
//   node Web/Scripts/check-imports.mjs <module.wasm>

import { readFileSync } from "node:fs";

const [path] = process.argv.slice(2);
if (!path) {
    console.error("usage: check-imports.mjs <module.wasm>");
    process.exit(2);
}
const host = new URL("../Host/src/", import.meta.url);
const answered = {
    webgl: new Set([...readFileSync(new URL("webgl.ts", host), "utf8").matchAll(/^ {8}(gl\w+):/gm)].map((match) => match[1])),
    spritekit: new Set([...readFileSync(new URL("index.ts", host), "utf8").matchAll(/^ {12}(\w+):/gm)].map((match) => match[1])),
    wasi_snapshot_preview1: null,
};
const imports = WebAssembly.Module.imports(new WebAssembly.Module(readFileSync(path)));
const missing = imports.filter(({ module, name }) => {
    if (!(module in answered)) return true;
    const names = answered[module];
    return names !== null && !names.has(name);
});
for (const { module, name } of missing) console.error(`error: the module imports ${module}.${name}, which the page doesn't give it`);
const counts = Object.keys(answered).map((module) => `${imports.filter((entry) => entry.module === module).length} ${module}`);
if (missing.length) process.exit(1);
console.log(`imports: ${counts.join(", ")}, all answered`);
