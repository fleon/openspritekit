// Bundles the host into one ES module, `dist/openspritekit.js`, and copies
// the page that boots it (`page/index.html`): what `Web/Scripts/build.sh`
// puts beside the game's module and files.
import { build } from "esbuild";
import { copyFileSync, mkdirSync } from "node:fs";

mkdirSync("dist", { recursive: true });
await build({
    entryPoints: ["src/index.ts"],
    bundle: true,
    format: "esm",
    target: "es2022",
    minify: true,
    sourcemap: true,
    outfile: "dist/openspritekit.js",
    logLevel: "warning",
});
copyFileSync("page/index.html", "dist/index.html");
