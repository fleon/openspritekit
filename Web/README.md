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
| `Host/src/services.ts` | The page's services: what a store's page around the game offers it (purchases, achievements). |
| `Host/src/wavedash.ts` | Wavedash's, `wavedash()`. |

## Building

Once, the Swift SDK for WebAssembly that matches the toolchain (the name is
`WASM_SWIFT_SDK` in `Vendor/versions.sh`; the checksum is swift.org's):

```
swift sdk install https://download.swift.org/swift-6.4.2-release/wasm-sdk/swift-6.4.2-RELEASE/swift-6.4.2-RELEASE_wasm.artifactbundle.tar.gz \
  --checksum 83baca83553f8c443cda7b84800912e6e709c3acd2e7ebf277794ca5836c0da5
```

and, to build with threads, the runtime's own SDK with them
(`WASM_THREADS_SWIFT_SDK`, [Threads](#threads)):

```
swift sdk install https://github.com/fleon/openspritekit/releases/download/6.4.2-wasm-threads/6.4.2-RELEASE_wasm-threads.artifactbundle.zip \
  --checksum 32478ff2cdad73550c22019a781ef1439b9e5b33786cdfb5e1870023c8d08b34
```

Then:

```
Web/Scripts/build.sh                       # the demo, debug, into Web/out
Web/Scripts/build.sh --release --threads   # what a player would download
node Web/Scripts/capture.mjs Web/out /tmp/capture -- -Music tone
```

The first build runs `Vendor/build.sh wasm` (FreeType, HarfBuzz and zlib
for WebAssembly, and the GLES 3 and SDL3 headers; `wasm-threads` too for
`--threads`) and `npm ci` in `Host/`. Serve the folder over HTTP to play
it: `python3 -m http.server -d Web/out`, any static host, or a game's own
site, with COOP and COEP headers for threads ([Threads](#threads)). A file
URL won't do: the page fetches its files.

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
| `openspritekit-worker.js` | The game's workers: its own, and with threads its files' and its threads'. |
| `game.wasm` | The module. |
| `game-threads.wasm` | The module built with threads (`--threads`). |
| `files.pack` | The game's files. |
| `game.json` | What `boot()` fetches first: the module's and the pack's paths, and their sizes for the progress bar. |

Serve `game.wasm` and `files.pack` compressed (Brotli or gzip) and with long
cache lifetimes: the module is most of what a player downloads (see
[Size](#size)).

`--threads` builds the module a second time with the Swift SDK for
WebAssembly with threads (`WASM_THREADS_SWIFT_SDK` in `Vendor/versions.sh`).
The page downloads one of the two: the threaded one where it's
cross-origin isolated, the other everywhere else ([Threads](#threads)).

## The page

`boot()` fills an element with the game's canvas and puts the loading screen
over it. The loading screen shows the download's progress (from the sizes in
`game.json`, since a compressed response's length isn't the file's), then
*Preparing…* while the browser compiles the module, then *Starting…* until
the game has drawn, and fades out. If anything fails it says so in place,
with the reason and a way to try again; a browser without WebGL 2 in a
worker (OffscreenCanvas: Safari 17, Chrome 69, Firefox 105) or WebAssembly
is told so.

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
- **Sound** is Web Audio, decoding the game's own files: a sound effect
  in `audio/SFX` may be `.wav`, `.mp3`, `.m4a` or `.ogg` (the first found,
  in that order), as a soundtrack may. A browser lets a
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
  as the page hides or the game quits. A store's page may keep it in its
  cloud too ([Stores and game services](#stores-and-game-services)).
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
- **A store's page** around the game hands it its services
  (`boot({ services })`, [Stores and game services](#stores-and-game-services)).

## Stores and game services

A store that sells browser games puts its own page around the game and
offers it purchases, achievements and leaderboards through its SDK. The
page hands them to `boot` as its services (`Host/src/services.ts`), and the
game's managers find them as they find Google Play on Android:
`AndroidPlatformServices.install` (`.toolkit`) gives `StoreManager` a
`PageBilling`, and `GameCenterManager` a `PageAchievements` and a
`PageLeaderboards`, for the services the page offers, and leaves the rest
as they are with no store (`NoBilling`, `LocalAchievements`,
`LocalLeaderboards`). The device's own services aren't offered through a
page.

```html
<script type="module">
  import { boot, wavedash } from "./openspritekit.js";
  await boot({
    container: document.getElementById("game"),
    services: wavedash({
      products: { "com.example.game.fullgame": { content: "full-game", price: "$9.99" } },
      achievements: { "com.example.game.achievement.first": "FIRST" },
    }),
  });
</script>
```

The services run on the page, the game in its worker, so they talk in
messages: the game's managers call `service.method` with JSON arguments
through `PlatformChannel.page` (the module's `services_call` import), and
every answer comes back as an event, `{"service", "event", …}`, delivered
to the channel on the game's thread (`ska_web_services`). The page passes
the services it offers in the module's environment (`SKA_WEB_SERVICES`);
with none the channel isn't there, and a module that doesn't know it ignores
the page's events. The calls and their answers, by service:

| call | answers |
|---|---|
| `store.start {products}`, `store.prices` | `prices {prices}`: each product's price as the game shows it; `owned {ok, owned, dates, bought}`: the products owned and when each was bought (milliseconds since 1970) where the store says, `ok: false` when it can't say (offline, signed out), which changes nothing but what's just `bought` |
| `store.purchase {productId, request}` | `owned` once it's the player's, then `purchased {request, result}`: `purchased`, `pending`, `cancelled` or `failed` |
| `store.restore {request}` | `owned`, then `restored {request}` |
| | `consumable {purchaseId, productId, receipt, purchasedAt}`: a consumable bought (as it's bought, before its `purchased`; from the store's own page; and every one still unfulfilled at `store.start` and `store.restore`) |
| `store.fulfill {purchaseId}` | `fulfilled {purchaseId, ok}`, `ok` once the store won't hand it over again |
| `achievements.start` | `signedIn {signedIn, player: {id, name}}`, and again whenever the player changes |
| `achievements.load {request}` | `loaded {request, achieved}`: the percentage the store holds for each achievement, by the game's IDs |
| `achievements.report {request, progress, banners}` | `reported {request, ok}`, `ok` once the store has kept them all |
| `leaderboards.submit {request, items: [{id, score, context}]}` | `submitted {request, ok, reason?}`, `ok` once every score has arrived |
| `leaderboards.load {request, ids?}` | `loaded {request, ok, items: [{id, title}]}`: the leaderboards the store keeps, by the game's IDs |
| `leaderboards.scores {request, id, timeSpan, collection, count}` | `scores {request, ok, reason?, items, local?, total?}`: the top `count` scores and the signed-in player's, each `{rank, score, context, time, playerId, name}` |

A leaderboard call that fails says why where it can: `reason: "signedOut"`
or `"unknown"` (a leaderboard the store doesn't keep). The store's own pages
show the leaderboards, so the game has none to open.

The page may send `owned` at any time (a purchase made from the store's own
page while the game plays), and `consumable` too. A consumable is never
owned: `PageBilling` hands each purchase to the game's `deliver` once,
writes its ID down and keeps the saved data before it asks the page to
fulfill it, so a game that stops between the two neither loses it (the
store hands it over again at the next start) nor grants it twice. A game
whose server credits purchases sets `confirm`, shown each purchase with its
receipt: nothing is delivered or fulfilled until it says yes.

A store with its own loading screen hears the page's progress
(`progress(fraction)`, the download most of it) and when the game has drawn
or failed (`shown()`), and may open the game's links its own way
(`openURL(url)`).

A store that keeps players' saves in its cloud (`cloud`) gets what the game
saved as one file (`encodeSaved` in `Host/src/storage.ts`: every file in
`/data` and when it was kept) each time the page keeps it with something
changed, and every time as the page hides, and hands it back as the page
starts: the newer of its copy and the browser's is the one the
game starts with. The browser keeps a page's storage by its origin, so this
is what carries a player's progress from one origin to another (a store that
serves each build from its own) and from one device to another, the latest
save winning whole.

**Wavedash** (wavedash.com), `wavedash(options)`: its SDK is the page's
`window.Wavedash`, so the same page served anywhere else runs with no
services (`wavedash()` is undefined there). Its loading screen stands in
front of the page until the game has drawn (`Wavedash.init`). Each product
is an offer, by its content identifier, at the price the game shows
(Wavedash sells in US dollars and its SDK doesn't say): a durable, whose
ownership is its entitlements, asked at the start, on a restore and after
every purchase wherever it's made (`PurchaseCompleted`), or with
`consumable: true` a consumable, handed to the game as `PurchaseCompleted`
says and from `getUnfulfilledPurchases()` at the start and on a restore,
and fulfilled (`fulfillPurchase`) once the game has delivered it. Achievements are Wavedash's by
the identifiers given, unlocked when the game reports 100% (Wavedash's have
no progress); its achievements load a moment after the page and it drops
what it's told until then, so loads and reports wait for them.
The achievements service says who the player is too (`signedIn`,
Wavedash's user ID and username), which a game with no achievements asks
for alone with `player: true`: one that keys its own server's accounts on
its games service's player, as on Game Center and Play Games.
Leaderboards are Wavedash's by the names given (`leaderboards: {id: {name,
title?, ascending?}}`), each made the first time it's asked for
(`getOrCreateLeaderboard`, a number with higher scores first unless
`ascending`), keeping each player's best score (Game Center's context goes
with it as metadata). A batch submits every score whose leaderboard is set
up and then answers `"unknown"` if any wasn't. Wavedash lists all-time
scores only, so a request for a day's or a week's fails. A leaderboard made by the team's own player in a
playtest shows on the game's page; one made by any other player is hidden
until the team shows it, so play the playtest once before publishing. Its frame
opens no new windows, so a link is copied with Wavedash's notice
(`copyLink`) rather than opened. It serves each build from an origin of its
own, so the browser's saved data is gone with the next build: the saves go
to the player's Wavedash cloud saves too (one file,
`openspritekit/saved-data.bin`, at most every 20 seconds and at once as the
page hides, within Wavedash's 30 uploads a minute; `cloudSaves: false` keeps
them in the browser alone), and a player who isn't signed in keeps only the
browser's copy. It serves the page cross-origin isolated,
so the module with threads runs. An offer may lock build files behind
globs, which Wavedash serves only to those who own it; a game that loads
all its files at the start (the pack) locks none it needs.

## How it runs

The game runs in a worker, never on the page's thread. The page
(`Host/src/index.ts`) hands the worker (`Host/src/game.ts`) the compiled
module, the pack and the canvas, as an OffscreenCanvas the worker draws
WebGL 2 on, then asks it for a frame from each of its own animation frames
(a frame at a time: it asks again once the last is drawn), and sends it
the input as it comes. What only a page has stays there: the loading
screen, input, Web Audio (the page keeps the pack's sounds for it), the
text field, links, the clipboard and the wake lock, which the game asks
for in messages. The module is a WASI reactor: the worker calls its
`main`, where the game calls `Web.start` and returns, and then calls
`ska_web_frame` for each frame.

### Without threads

The Swift SDK for WebAssembly (`wasm32-unknown-wasip1`) has no libdispatch,
so Foundation there has no `DispatchQueue`, no `OperationQueue`, and with
them no `NotificationCenter.post` or block observers. `WASIDispatch` (the
runtime's `Sources/WASIDispatch`) puts them back, re-exported where
Foundation is: every queue's work goes on one list the frame loop runs
between frames, as a run loop would. `sync` runs inline, and a wait (a
semaphore, a group, a condition) runs that list until what it waits for has
happened. Swift concurrency's jobs (a `Task`, a `Task.sleep`) run between
frames too (`Shell/Sources/CAndroidShell/web.c`, and for a sleep
`Sources/WebShell/GlobalExecutor.swift`), and the main actor is the frame
loop's, as on Android.

So work a game sends to a background queue, a scene it loads off the main
thread, runs on the one thread before the next frame: a long load is a long
frame, and the game's loading screen stops while it runs. What the runtime
itself does on threads elsewhere (decoding art pages, building shape masks,
linking programs) runs the same way.

### Threads

Built with threads (`wasm32-unknown-wasip1-threads`), the module runs as it
does on Android: the main queue and the main actor are the frame loop's,
and every other queue's work, Swift concurrency's global jobs, the shape
masks and art pages the renderer decodes ahead run on threads of their
own, while the frames go on. Every wait blocks, as on Apple; GL calls stay
on the game's thread, which alone has the context.

The module imports shared memory, which the game's worker makes. Each
thread is a worker with its own instance of the module on that memory
(`Host/src/threads.ts`): wasi-libc's `pthread_create` asks for one through
the `wasi.thread-spawn` import and needs its id at once, while a worker
takes a moment to start, so the game's worker starts a pool of them before
the game runs, each waiting on shared memory for a thread to run. A thread
that ends leaves its worker free for the next. WASI's open files are the
process's, so one more worker holds the game's file system, and every
thread's file calls go to it, each waiting for the answer on shared memory
while the file worker writes what's read straight into the module's memory
(`Host/src/wasi.ts`). A thread's calls to the page (a sound, a request, the
saved data) go through the game's worker.

`WASIDispatch` gives libdispatch's queues real threads there
(`Sources/WASIDispatch/Threads.swift`): the global queues run on a few
workers, a queue of the game's own runs its work in order on them (a
concurrent one too, which keeps a barrier's promise), and work for later
waits on a timer thread. Swift concurrency is the multithreaded runtime
whose global executor is the shell's (`web.c`), which runs its jobs on two
threads of its own.

A page shares memory between its workers only when it's cross-origin
isolated: served with

```
Cross-Origin-Opener-Policy: same-origin
Cross-Origin-Embedder-Policy: require-corp
```

(or `credentialless`, which Safari doesn't take), so that everything the
page loads from elsewhere is CORS or says it may be embedded. Where the
page isn't, it runs the module without threads. itch.io isolates a game's
page when its "SharedArrayBuffer support" option is on. `boot({ threads:
false })` runs the module without threads anywhere, and `game.threads`
says which one runs.

The SDK with threads is the runtime's own: swift.org builds that variant
with every release but ships only the one without, so
`Web/Scripts/threads-sdk.sh` builds it from swift.org's sources at the
toolchain's tag, with Swift concurrency multithreaded, and CI
(`.github/workflows/wasm-threads-sdk.yml`) publishes it as a release of this
repository ([Building](#building) installs it).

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

- **Threads where the page isn't isolated.** Without COOP and COEP headers
  the module runs without threads ([Threads](#threads)).
- **Waiting for a GPU command buffer on the game's thread.** `SKRenderer`'s
  buffer draws in the next frame, which can't come while that thread waits:
  `waitUntilCompleted()` there fails the buffer with an error instead. Read
  the result from `addCompletedHandler` (another thread, with threads, can
  wait).
- **Stores and game services but a page's.** Purchases, achievements and
  leaderboards come
  only from a store's page around the game
  ([Stores and game services](#stores-and-game-services)), and saves reach a
  cloud only through one; elsewhere the managers find no service, as on a
  device without one.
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
