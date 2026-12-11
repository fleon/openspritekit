# Web

The runtime in a browser: a SpriteKit game's own sources built as
WebAssembly, drawing through WebGL 2, in a page that shows a loading screen
while it fetches the game and then hands it the page's input.

It is the Android shell's renderer (`Shell/Sources/GLESBackend`), unedited,
as the desktop shell's is: its GLES 3 calls are the page's WebGL 2 calls,
which is GLES 3.0 under another name. What's here is what a browser needs
around it:

| | |
|---|---|
| `Sources/WebShell` | `Web.start`, which a game's `main` calls, and the functions the page calls: a frame, a resize, a pointer, a key, typed text, a gamepad, the page hiding. Web Audio as the game's `AudioBackend`. |
| `Sources/WebDemo` | The desktop's demo scene (`Shell/Sources/ShellDemo`) in a browser. |
| `Host/` | The page, in TypeScript: the loading screen, fetching with progress, the WASI file system, WebGL 2, input, Web Audio and saved data. Bundled into one ES module, `openspritekit.js`. |
| `Scripts/build.sh` | Builds a game for the web into one folder any static server can serve. |
| `Scripts/capture.mjs` | Opens a build in headless Chromium and saves what it drew. |
| `Scripts/check-imports.mjs` | Checks the page answers every import a linked module has. |
| `Sources/Dispatch` | `import Dispatch`, for a game whose files say it: the web has no libdispatch. |
| `Host/src/network.ts` | The module's `URLSession` requests, made with `fetch`. |

## Building

Once, the Swift SDK for WebAssembly that matches the toolchain (the name is
`WASM_SWIFT_SDK` in `Vendor/versions.sh`; the checksum is swift.org's):

```
swift sdk install https://download.swift.org/swift-6.4.2-release/wasm-sdk/swift-6.4.2-RELEASE/swift-6.4.2-RELEASE_wasm.artifactbundle.tar.gz \
  --checksum 83baca83553f8c443cda7b84800912e6e709c3acd2e7ebf277794ca5836c0da5
```

Then:

```
Web/Scripts/build.sh                       # the demo, debug, into Web/out
Web/Scripts/build.sh --release             # what a player would download
node Web/Scripts/capture.mjs Web/out /tmp/capture -- -Music tone
```

The first build runs `Vendor/build.sh wasm` (FreeType, HarfBuzz and zlib
for WebAssembly, and the GLES 3 and SDL3 headers) and `npm ci` in `Host/`.
Serve the folder over HTTP to play it: `python3 -m http.server -d Web/out`,
any static host, or a game's own site. A file URL won't do: the page fetches
its files.

## A game on the web

A game's package for the web is a small one, as its Android package is:
an executable target that links the game's `Source/` folders whole, the
`Modules/` products it imports (`SpriteKit`, `UIKit`, …), this package's
`Dispatch` if its files import it, the toolkit's packages it uses, and
`WebShell`, whose `main.swift` starts the shell:

```swift
import WebShell

Web.start(
    app: AppIdentity(name: "My Game", bundleIdentifier: "com.example.mygame", key: "mygame"),
    fonts: ["MyFont-Regular"],
    game: MyGameController.self
)
```

`MyGameController` is the game's `GameHost`, the same one its Android
controller is. Then:

```
openspritekit/Web/Scripts/build.sh --release \
  --package-path Web/Game --product MyGameWeb \
  --files <the game's packed assets> --out Web/out
```

`--define NAME` sets a compilation condition for every target the build
compiles (`#if NAME` in the game's sources), as `-Xswiftc -DNAME` would
without reaching the host build of a package's macros: a demo build, say.

The files folder is laid out as the game's APK's assets are: the packed art
(the asset index and its pages), `fonts/`, `audio/Music` and `audio/SFX`,
and the resource folders. The build packs it into `files.pack`, which the
page unpacks into the module's file system.

The folder it writes:

| file | |
|---|---|
| `index.html` | The page. A game keeps its own once it has one: the build writes this one only where there's none. |
| `openspritekit.js` | The loader and host, `boot()`. |
| `game.wasm` | The module. |
| `files.pack` | The game's files. |
| `game.json` | What `boot()` fetches first: the module's and the pack's paths, and their sizes for the progress bar. |

Serve `game.wasm` and `files.pack` compressed (Brotli or gzip) and with long
cache lifetimes: the module is most of what a player downloads (see
[Size](#size)).

## The page

`boot()` fills an element with the game's canvas and puts the loading screen
over it. The loading screen shows the download's progress (from the sizes in
`game.json`, since a compressed response's length isn't the file's), then
*Preparing…* while the browser compiles the module, then *Starting…* until
the game has drawn, and fades out. If anything fails it says so in place,
with the reason and a way to try again; a browser without WebGL 2 or
WebAssembly is told so.

```html
<div id="game"></div>
<script type="module">
  import { boot } from "./openspritekit.js";
  const game = await boot({
    container: document.getElementById("game"),
    loading: {
      title: "My Game",
      icon: "icon.png",
      background: "#101418", foreground: "#ffffff", accent: "#ffcc00",
      // Every line it shows, for a page in another language.
      text: { downloading: "Chargement…", preparing: "Préparation…" },
    },
  });
</script>
```

The element sets the game's size: the canvas fills it at the display's
pixel density and follows it as it resizes. A point is a CSS pixel.

- **Launch arguments** come from the URL, comma-separated:
  `?args=-Capture,/tmp/frame.png`, or `boot({ args: [...] })`.
- **Input.** Pointers (mouse, touch, pen) are touches; keys go by their HID
  usage, as UIKit's do; Escape is Back. A text field raises a phone's
  keyboard through a hidden field and takes what's typed or pasted.
  Gamepads with the standard mapping are GameController's extended gamepad.
- **Sound** is Web Audio, decoding the game's own files. A browser lets a
  page play sound only after the player's first touch or key: what the game
  asks before then starts on that gesture.
- **Networking.** `URLSession` and `URLRequest` (the runtime's
  `Sources/WASINetworking`, since WASI has no FoundationNetworking) make
  their requests with the page's `fetch`: `data(for:)`, `data(from:)`,
  `upload(for:from:)` and `dataTask(with:)`, with a method, headers, a body
  and a timeout. The browser keeps the cache and cookies, and a server
  answers only a page whose origin it allows (CORS): one that doesn't reads
  to the game as a failed connection.
- **Saved data.** What the game saves goes to `/data`, which the page keeps
  in IndexedDB under the game's key: every few seconds when its user
  defaults changed, and all of it (files the game writes there itself too)
  as the page hides or the game quits.
- **The device.** The module starts with the browser and its system in its
  environment, as Android's `MainActivity` puts the phone's there, so a
  game's diagnostics read them as `AndroidDevice.current`: `model` is the
  browser and its major version (`Chrome 143`, `Safari 26.1`), `osName` the
  system (`macOS`, `Windows`, `Android`, `iOS`, `ChromeOS`, `Linux`) and
  `osVersion` its bare version where it can be known, else empty. User
  agents freeze it (Chrome on Android always says 10), so it comes from
  Chromium's client hints (`navigator.userAgentData`), which the page waits
  for up to half a second, and on iOS from Safari's own version.
- **Hidden pages** stop drawing and silence their sound, as an app in the
  background does.

## How it runs

A browser gives a page one thread and wants it back between frames. The
module is a WASI reactor: the page calls its `main`, where the game calls
`Web.start` and returns, and then calls `ska_web_frame` from
`requestAnimationFrame`.

The Swift SDK for WebAssembly (`wasm32-unknown-wasip1`) has no libdispatch,
so Foundation there has no `DispatchQueue`, no `OperationQueue`, and with
them no `NotificationCenter.post` or block observers. `WASIDispatch` (the
runtime's `Sources/WASIDispatch`) puts them back, re-exported where
Foundation is: every queue's work goes on one list the frame loop runs
between frames, as a run loop would. `sync` runs inline, and a wait (a
semaphore, a group, a condition) runs that list until what it waits for has
happened. Swift concurrency's jobs (a `Task`, a `Task.sleep`) run between
frames too (`Shell/Sources/CAndroidShell/web.c`), and the main actor is the
frame loop's, as on Android.

So work a game sends to a background queue, a scene it loads off the main
thread, runs on the one thread before the next frame: a long load is a long
frame. What the runtime itself does on threads elsewhere (decoding art
pages, building shape masks, linking programs) runs the same way.

Each GL call the module makes is an import from `webgl` (`gl3.h`'s
functions declared again as imports, `Vendor/build.sh wasm`), which the page
answers on its WebGL 2 context (`Host/src/webgl.ts`); after the link the
build checks every import has an answer (`Scripts/check-imports.mjs`). The
flags only the WebAssembly side takes (the reactor, exception handling) go
in a toolset the build writes, since `-Xcc` and `-Xlinker` would reach the
host build of a package's macros too. WebGL keeps no program binaries, so the
renderer's program cache stays off, and maps no buffers, so a mapped range
lives in the module's memory until it's unmapped. Art in ASTC goes to the
GPU as it is where the browser offers `WEBGL_compressed_texture_astc` (Apple
silicon, phones) and is decoded by the renderer elsewhere, as on a GPU
without it.

## Size

The demo's release module is 56 MB: 13 MB with Brotli, 21 MB with gzip.
Most of it is Foundation: ICU's data alone is 36 MB of it
(`lib_FoundationICU.a`), which a game can't leave out while it uses
Foundation, and compresses well. A release build leaves out debug info and
names; the CI job's summary has the demo's sizes for each change.

## What's missing

- **Threads.** One thread, as above. The Swift SDK's threads target needs a
  page served cross-origin isolated (COOP and COEP headers), which many
  hosts can't do.
- **Waiting for a GPU command buffer.** `SKRenderer`'s buffer draws in the
  next frame, which can't come while the one thread waits:
  `waitUntilCompleted()` fails the buffer with an error instead. Read the
  result from `addCompletedHandler`.
- **Stores and game services.** No purchases, achievements, leaderboards or
  cloud saves: their managers find no service, as on a device without one.
- **The clipboard's contents.** A page reads the clipboard only from a
  paste, which a text field takes as typed text.

## Foundation on WASI

WASI has no temporary files, so Foundation there marks `.atomic` writes
unavailable; `WASIDispatch` gives `.atomic` back as a plain write, which is
whole on the one thread, so a game's `write(to:options: .atomic)` compiles.

The Swift SDK's static `libFoundation.a` can leave Foundation's bridging
conformances out of a link (swift-corelibs-foundation#5580): without
`Array`'s, `UserDefaults.set` traps on any value that is or holds an array.
`WASIDispatch` links them in (`FoundationBridging.swift`).
