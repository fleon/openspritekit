// Bundles the host into two ES modules, `dist/openspritekit.js` (the page's)
// and `dist/openspritekit-worker.js` (the game's workers'), and copies the
// page that boots it (`page/index.html`): what `Web/Scripts/build.sh` puts
// beside the game's module and files.
import { build } from "esbuild";
import { copyFileSync, mkdirSync } from "node:fs";

mkdirSync("dist", { recursive: true });
await build({
    entryPoints: { openspritekit: "src/index.ts", "openspritekit-worker": "src/worker.ts" },
    bundle: true,
    format: "esm",
    target: "es2022",
    minify: true,
    sourcemap: true,
    outdir: "dist",
    logLevel: "warning",
});
copyFileSync("page/index.html", "dist/index.html");
