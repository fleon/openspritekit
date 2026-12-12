#!/usr/bin/env node
// Opens a web build in headless Chrome and saves what it drew: the frame the
// renderer captured (`-Capture`, read back from the module's file system),
// a screenshot of the page, and the console. What CI runs on the demo, and a
// quick look at a build without a browser of your own.
//
//   node Web/Scripts/capture.mjs <build folder> <out folder> [-- <launch args...>]
//
// `{origin}` in an argument is the server's own address, which also answers
// `/echo`: the request's method and body, as JSON (`-Fetch {origin}/echo`).
//
// The page is 1280 × 800 CSS pixels at a device pixel ratio of
// CAPTURE_SCALE (1 by default; 2 for a high-density display). It's served
// cross-origin isolated (COOP and COEP), so a build with threads runs them;
// CAPTURE_ISOLATED=0 serves it without, as a host that can't would.
//
// Serves the folder on a free port of its own. Uses Playwright's Chromium
// in its new headless mode (`npx playwright-core install chromium`), with
// WebGL on SwiftShader where
// there's no GPU.

import { createServer } from "node:http";
import { mkdirSync, readFileSync, statSync, writeFileSync } from "node:fs";
import { extname, join, normalize } from "node:path";
import { createRequire } from "node:module";

const require = createRequire(new URL("../Host/package.json", import.meta.url));
const { chromium } = require("playwright-core");

const [folder, out, separator, ...rest] = process.argv.slice(2);
if (!folder || !out || (separator !== undefined && separator !== "--")) {
    console.error("usage: capture.mjs <build folder> <out folder> [-- <launch args...>]");
    process.exit(2);
}
mkdirSync(out, { recursive: true });

// The headers that let the page share memory between its workers.
const isolation = process.env.CAPTURE_ISOLATED === "0" ? {} : {
    "cross-origin-opener-policy": "same-origin",
    "cross-origin-embedder-policy": "require-corp",
};
const types = { ".html": "text/html", ".js": "text/javascript", ".json": "application/json", ".wasm": "application/wasm", ".map": "application/json" };
const server = createServer((request, response) => {
    if (request.url === "/echo") {
        const chunks = [];
        request.on("data", (chunk) => chunks.push(chunk));
        request.on("end", () => {
            response.writeHead(200, { "content-type": "application/json", ...isolation });
            response.end(JSON.stringify({ method: request.method, body: Buffer.concat(chunks).toString() }));
        });
        return;
    }
    const path = normalize(decodeURIComponent(new URL(request.url, "http://x").pathname)).replace(/^(\.\.[/\\])+/, "");
    const file = join(folder, path.endsWith("/") ? `${path}index.html` : path);
    try {
        if (!statSync(file).isFile()) throw new Error("not a file");
        response.writeHead(200, { "content-type": types[extname(file)] ?? "application/octet-stream", ...isolation });
        response.end(readFileSync(file));
    } catch {
        response.writeHead(404);
        response.end();
    }
});
await new Promise((resolve) => server.listen(0, "127.0.0.1", resolve));
const origin = `http://127.0.0.1:${server.address().port}`;
const args = ["-Capture", "/tmp/frame.png", ...rest.map((arg) => arg.replaceAll("{origin}", origin))];
const url = `${origin}/?args=${encodeURIComponent(args.join(","))}`;

const browser = await chromium.launch({
    channel: "chromium",
    // No player to touch the page first: let it make sound at once.
    args: ["--enable-unsafe-swiftshader", "--ignore-gpu-blocklist", "--autoplay-policy=no-user-gesture-required"],
});
const page = await browser.newPage({ viewport: { width: 1280, height: 800 }, deviceScaleFactor: Number(process.env.CAPTURE_SCALE ?? 1) });
const log = [];
page.on("console", (message) => log.push(`[${message.type()}] ${message.text()}`));
page.on("pageerror", (error) => log.push(`[pageerror] ${error.message}`));
let status = 0;
try {
    await page.goto(url);
    // The loading screen, mid-way: what a player sees first.
    await page.waitForSelector(".osk-loading", { timeout: 30_000 });
    await page.screenshot({ path: join(out, "loading.png") });
    // Once the game shows, a click: the demo rings where it's touched.
    await page.waitForSelector(".osk-loading", { state: "detached", timeout: 180_000 });
    await page.mouse.click(1280 * 0.75, 800 * 0.3);
    await page.waitForFunction(() => document.body.dataset.state === "ended" || document.querySelector(".osk-error"), null, { timeout: 180_000 });
    const threads = await page.evaluate(() => window.openspritekit?.threads);
    console.log(`the game ran ${threads ? "with" : "without"} threads`);
    const failed = await page.$(".osk-error");
    if (failed) throw new Error(`the page says: ${await failed.innerText()}`);
    const frame = await page.evaluate(async () => {
        const bytes = await window.openspritekit?.readFile("/tmp/frame.png");
        return bytes ? btoa(Array.from(bytes, (byte) => String.fromCharCode(byte)).join("")) : null;
    });
    if (!frame) throw new Error("the game saved no frame to /tmp/frame.png");
    writeFileSync(join(out, "frame.png"), Buffer.from(frame, "base64"));
    await page.screenshot({ path: join(out, "page.png") });
    console.log(`saved ${join(out, "frame.png")}`);
} catch (error) {
    console.error(`capture failed: ${error.message}`);
    await page.screenshot({ path: join(out, "page.png") }).catch(() => {});
    status = 1;
} finally {
    writeFileSync(join(out, "console.log"), log.join("\n") + "\n");
    await browser.close();
    server.close();
}
process.exit(status);
