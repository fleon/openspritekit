# OpenSpriteKit

**Your SpriteKit game on Android, Windows and the web, from the same Swift
sources, without rewriting it.**

OpenSpriteKit answers `import SpriteKit`, `import UIKit` and
`import CoreGraphics` with its own Swift implementation, so the code you
ship on iPhone, iPad, Apple TV and the Mac builds for every other platform
as it is: no engine to port to, no second codebase to keep in step.

| Platform | Draws with | Stores and game services | Where it stands |
| --- | --- | --- | --- |
| **Android** | OpenGL ES 3 through SDL3 | Play Billing, Play Games, Saved Games | Shipping: every game below is on Google Play |
| **Windows** | OpenGL ES 3 through SDL3 and ANGLE (Direct3D 11) | None yet: local achievements, no purchases | New: a game's art, text, music and sound, saves, mouse, keyboard, gamepads and full screen |
| **Web** | WebGL 2 in a worker, the game as WebAssembly | A store's page around the game (Wavedash's first) | New: a game in any current browser, on any static host, with threads where the page allows them |
| **iPhone, iPad, Apple TV, Mac** | Apple's own SpriteKit | StoreKit, GameKit, iCloud | Untouched: the toolkit builds against Apple's frameworks |

## Games built using OpenSpriteKit

<table>
  <tr>
    <td><img src="Docs/Games/switchlings.png" width="64" height="64" alt="Switchlings icon"></td>
    <td><b>Switchlings</b><br>Sokoban with a Swap<br><a href="https://apps.apple.com/app/id6818995219">App Store</a> · <a href="https://play.google.com/store/apps/details?id=com.fleon.switchlings">Google Play</a></td>
    <td><img src="Docs/Games/phantom-words.png" width="64" height="64" alt="Phantom Words icon"></td>
    <td><b>Phantom Words</b><br>Sliding Word Puzzle Game<br><a href="https://apps.apple.com/app/id6789995017">App Store</a> · <a href="https://play.google.com/store/apps/details?id=com.fleon.phantomwords">Google Play</a></td>
  </tr>
  <tr>
    <td><img src="Docs/Games/zyl.png" width="64" height="64" alt="Zyl icon"></td>
    <td><b>Zyl</b><br>A minimal puzzle<br><a href="https://apps.apple.com/app/id6759285712">App Store</a> · <a href="https://play.google.com/store/apps/details?id=com.fleon.zyl">Google Play</a></td>
    <td><img src="Docs/Games/hue-rings.png" width="64" height="64" alt="Hue Rings icon"></td>
    <td><b>Hue Rings</b><br>Beautifully minimal puzzles<br><a href="https://apps.apple.com/app/id6758245846">App Store</a> · <a href="https://play.google.com/store/apps/details?id=com.fleon.huerings">Google Play</a></td>
  </tr>
  <tr>
    <td><img src="Docs/Games/curse-of-the-cards.png" width="64" height="64" alt="Curse of the Cards icon"></td>
    <td><b>Curse of the Cards</b><br>Roguelike Dungeon Crawler<br><a href="https://apps.apple.com/app/id1525614601">App Store</a> · <a href="https://play.google.com/store/apps/details?id=com.fleon.curseofthecards">Google Play</a></td>
    <td><img src="Docs/Games/sheeping-around.png" width="64" height="64" alt="Sheeping Around icon"></td>
    <td><b>Sheeping Around</b><br>Strategy Card Game<br><a href="https://apps.apple.com/app/id1369538992">App Store</a> · <a href="https://play.google.com/store/apps/details?id=com.fleonlabs.sheepingaround">Google Play</a></td>
  </tr>
  <tr>
    <td colspan="4" align="center">Shipped a game with OpenSpriteKit? Open a pull request to add it here.</td>
  </tr>
</table>

I make SpriteKit games, and I wanted them everywhere players are without
rewriting them in another engine. OpenSpriteKit is how I got there. It
started with Android; Windows and the web came next, and they came cheaply,
because the runtime was never about Android. One renderer, written against
OpenGL ES 3, draws every platform: SDL3's context on a phone, ANGLE's over
Direct3D on Windows, and WebGL 2 (which is GLES 3 under another name) in a
browser. Around it, each platform gets a thin shell of its own (`Shell/`
for Android, `Desktop/` for Windows, `Web/` for the browser) that opens the
window, runs the frames and hands the game its input, and the same
Apple-shaped APIs your managers already call reach whatever store the
platform has.

To be clear about what that means: this isn't all of SpriteKit or UIKit
redone. It's a thin layer over the parts my games use. Where Apple leans on
a huge framework, I reached for the platform's own equivalent instead: music
decodes through MediaCodec on Android, Media Foundation on Windows and Web
Audio in a browser, and video on the web is still a work in progress. The
goal was to get my games running everywhere, not parity with Apple. If your
game leans on something mine don't, you'll probably hit a gap
([what isn't here](Docs/HowItWorks.md#what-isnt-here)), and filling it is
part of the deal.

Next to the runtime sits a toolkit (`Platform/`): the boilerplate every one
of my games ended up writing for itself (audio, in-app purchases, Game
Center, synced saves, focus and gamepads, display settings, sprite and text
helpers), as small libraries you link one at a time. They build against
Apple's own frameworks on Apple's platforms and against the runtime
everywhere else, so a game gets its purchases, achievements and saves from
one set of calls on every store it's in. They're useful in a game that
never leaves Apple's platforms, too.

It's open source under the MIT license, and contributions are very welcome.

## Should you use this, or build your own?

Build your own, honestly, and take what helps from here. With an AI agent,
writing code is cheap now; what's still expensive is the hard parts, the
ones that take years of someone's expertise or a mountain of tokens to get
right. Don't write those. Borrow them from open-source projects that already
solved them. That's what I did:

- **Rendering:** [SDL3](https://www.libsdl.org) for the window, input, audio
  and the GL context.
- **Text:** [FreeType](https://freetype.org) to draw glyphs and
  [HarfBuzz](https://harfbuzz.github.io) to shape them, tuned until labels
  sit where Core Text puts them.
- **Skeletal animation:** the [Spine](https://github.com/EsotericSoftware/spine-runtimes)
  runtime, ported to Swift.
- **Shapes:** `SKShapeNode` borrows its tessellation from
  [Axmol](https://github.com/axmolengine/axmol)'s `DrawNode` (cocos2d-x's
  successor), which is what keeps it fast on Android.

That's also why the repository is modular and written for AI agents to
read. Each toolkit module is its own library product, linked on its own,
[`AGENTS.md`](AGENTS.md) spells out the conventions, and the docs explain
how each piece works and why it's that way. Take the pieces you need (the text stack, the Play
Billing bridge, the looping soundtrack) and let your agent build the rest
your way.

## Why not wrap an existing engine?

I looked at it. A SpriteKit game is mostly subclasses of `SKNode`, `SKScene`
and `SKSpriteNode`, often dozens of them, and Swift can't override a C++
virtual method, so wrapping a C++ engine like Axmol or cocos2d-x would have
meant a hand-written C++ bridge for every one. The slice of SpriteKit a game
actually uses turned out to be much smaller than SpriteKit: a few node types,
a handful of actions, shaders, crop and effect nodes, warps and emitters.
Writing that in Swift kept every subclass compiling as it was.

## What the runtime covers

- **Your scenes, nodes and actions as they are.** `SKNode`, `SKScene`,
  `SKSpriteNode` and your subclasses of them, actions, shaders (GLSL, as
  SpriteKit takes them), crop and effect nodes, warps, emitters, labels,
  transitions and cameras.
- **Text that looks like Apple's.** HarfBuzz shaping and FreeType
  rasterising, matched to Core Text's metrics: bidirectional text, Arabic,
  Thai, CJK, emoji and attributed strings.
- **One renderer everywhere.** The same GLES 3 renderer draws on Android,
  on Windows (through ANGLE) and in a browser (WebGL 2), so a scene that
  looks right on one looks right on all of them.
- **Each platform's stores behind Apple's APIs.** StoreKit-shaped purchases,
  GameKit-shaped achievements and leaderboards, and
  `NSUbiquitousKeyValueStore`: on Play Billing, Play Games and Saved Games
  on Android, and on a store's page around the game on the web. Sharing,
  haptics and in-app review where the platform has them.
- **Input for every kind of device.** Touches on a phone; the mouse,
  keyboard and gamepads on a desktop and in a browser, as the touches, keys
  and controllers your game already handles.
- **Measured against Apple.** Behaviour is checked against SpriteKit on a
  Mac and pinned in host tests, so every build looks and moves like the iOS
  one.
- **One build number, one product ID.** The Gradle app template reads the
  Xcode project's version and uses the iOS bundle ID, so the stores stay in
  step.

## The toolkit (`Platform/`)

Each module is its own library product in `Platform/Package.swift`; link
only the ones you need. A game passes in what's its own (its sounds, product
IDs, achievement IDs, constants), and the module does the rest.

| Module | What it saves you writing |
| --- | --- |
| `PlatformCore` | Geometry shorthands, timing curves and eased `SKAction`s, a node added at its z-position in one line, action keys as an enum, seeded randomness you can replay, a launch-argument reader for debug switches, notification observers removed together (`ObserverBag`), stepping through an enum's cases (`index`, `next()`, `previous()`) |
| `PlatformSprite` | A texture cache and sprite helpers, path and label builders, colours, text and font handling, SVG paths drawn as icons, shape sprites without `SKShapeNode`, scenes built off the main thread behind a loading screen, a studio's launch splash, safe-area layout, localization, debug markers |
| `PlatformAudio` | Sound effects, and a soundtrack that loops seamlessly, crossfades between tracks, ducks for a jingle, and follows only the game's music switch, whatever other apps play |
| `PlatformStore` | In-app purchases (StoreKit 2, Play Billing, or a web store's page): products, entitlements, restores, promoted purchases |
| `PlatformGameCenter` | Sign-in, achievements and leaderboards that catch up from saved progress (GameKit, Play Games, or a web store's page) |
| `PlatformSync` | Saved data synced across a player's devices (iCloud's key-value store, Play's Saved Games, or a web store's cloud), with sets that merge instead of overwrite |
| `PlatformInput` | Focus for the Apple TV remote, gamepads and a desktop's pointer; a pressable control base that follows a tap and takes focus; keyboard and Menu handling; the Mac pointer's picture |
| `PlatformDisplay` | Frame-rate and graphics settings, with an Auto mode that picks a render scale for the device |
| `PlatformDevice` | Haptics, rating prompts at the right moment, play time |
| `PlatformShare` | The share sheet, pasteboard, the App Store review page, feedback mail |
| `PlatformRigs` | Spine 4.2 skeletons posed and drawn in SpriteKit (Spine Runtimes License, see below) |
| `Macros` | `@NSCodingUnsupported` for node subclasses (`inherit:` for pass-through inits, `.requiredPlain` where the base's `init()` is required); `@LocalizedStrings` for the type-safe strings layer; `@LaunchArgument` for debug switches; `@Stored`, `@Synced` and `@SyncedKeys` for saved values; `@DecodableDefaults` for `Codable` types with defaults; `@Singleton` for a type's one `shared` instance |

[`Docs/Platform.md`](Docs/Platform.md) describes each one in detail.

## Getting started

Every platform starts from the same place: the runtime's host tests on a Mac
(they compare against Apple's frameworks), with Swift 6.4.2 from
[swift.org](https://www.swift.org/install/) via `swiftly` (Xcode's Swift
can't cross-compile).

```bash
git clone https://github.com/fleon/openspritekit.git
cd openspritekit
swift test                                  # host tests: no device needed
```

A game then adds this repository as a submodule at `<game>/openspritekit`,
and gives each platform a small Swift package of its own that links the
game's `Source/` folders whole, plus a controller adopting `GameHost`. The
controller is the same one on every platform; only the few lines that start
the shell differ.

### Android

You'll need the `swift-6.4.2-RELEASE_android` SDK, Android NDK r30 at
`$ANDROID_NDK_HOME`, JDK 17, cmake and ninja.

```bash
Scripts/check-android.sh arm64-v8a          # cross-compiles the runtime (building SDL, FreeType and HarfBuzz the first time)
```

For a game:

1. Copy `Templates/App/base` to `<game>/Android/App` and fill in its
   placeholders (`Templates/App/README.md` walks through them).
2. Make a Swift package at `<game>/Android/Game` that links your game's
   `Source/`, adds your `GameHost` controller, and exports `SDL_main`.
3. Build your game's shell library (the first build in a checkout builds
   SDL, FreeType and HarfBuzz for it), then the app:

   ```bash
   openspritekit/Scripts/build-shell.sh --debug arm64-v8a
   (cd Android/App && ./gradlew installDebug)
   ```

[`Docs/UsingInAGame.md`](Docs/UsingInAGame.md) has each step in detail.

### Web

You'll need the Swift SDK for WebAssembly (the command is in
[`Web/README.md`](Web/README.md#building)) and Node.

```bash
Web/Scripts/build.sh                        # the demo, into Web/out
python3 -m http.server -d Web/out           # then open it in a browser
```

A game's web package is an executable that calls `Web.start(app:fonts:game:)`
with its `GameHost` controller; `Web/Scripts/build.sh --release` builds it
into one folder any static host can serve, with a loading screen while it
downloads. [`Web/README.md`](Web/README.md) has the page, its options, the
stores and threads.

### Windows

Built on Windows with Swift for Windows, in Git Bash, with vcpkg's `sdl3`,
`angle` and `zlib` for `x64-windows`:

```bash
Vendor/build.sh windows                     # FreeType and HarfBuzz, and their pkg-config file
prefix=<vcpkg root>/x64-windows
cp "$prefix/lib/libz.lib" "$prefix/lib/z.lib"   # zlib under the name the runtime links
PKG_CONFIG_PATH="$(cygpath -m "$PWD/Vendor/out/windows/lib/pkgconfig")" \
  swift build --package-path Desktop --product DesktopDemo \
    -Xcc -I"$prefix/include" -Xswiftc -L"$prefix/lib"
```

Copy vcpkg's DLLs from `$prefix/bin` beside the executable to run it.

A game's `main` calls `Desktop.start(app:fonts:game:)` with its `GameHost`
controller, and finds its art, fonts and audio beside the executable, laid
out as the APK's assets are. `Desktop/Package.swift` and
[`.github/workflows/desktop.yml`](.github/workflows/desktop.yml) show the
whole build.

### Use just the toolkit in an Apple game

1. Add this repository to your game as a git submodule, for example at
   `openspritekit` (the path the runtime expects, so it's
   ready if you port later).
2. In Xcode, add `<submodule>/Platform` as a local package (File → Add
   Package Dependencies → Add Local…) and link the products you want to
   your app target.
3. `import PlatformCore` (or `PlatformStore`, `PlatformAudio`, …) where you
   use them, and delete your own copies of what they replace.

## Documentation

| Page | What's in it |
| --- | --- |
| [Shared platform code](Docs/Platform.md) | Each toolkit module: Game Center, sharing, the store, audio, sprites and text, haptics, synced saved data, Android's wiring, input and focus, display settings, Spine rigs |
| [Using it in a game](Docs/UsingInAGame.md) | The submodule, the game's platform package and controller, the `GameHost` contract, the build scripts, the toolchain |
| [How it works](Docs/HowItWorks.md) | The repository's layout, the draw list, SpriteKit's measured behaviour, the renderer, art and its packing, text and fonts, UIKit around the scene, the platform layer (Play Billing, Play Games, Saved Games, leaderboards), the shell, and what isn't here |
| [RealityKit off Apple](Docs/RealityKit.md) | The design of the 3D port, in progress: the subset, the layout, shaders in pairs, Apple's measured lighting and how the port is held to it |
| [Tooling](Docs/Tooling.md) | Emulators, devices, the memory guard, and the Google Play, strings, asset names, soundtrack loops, prices, Game Center definitions, screen captures, releases and signing tools |
| [Testing](Docs/Testing.md) | Recipes for devices, simulators and emulators: recording, profiling, SpriteKit's quirks on Apple's GPU |
| [`Web/README.md`](Web/README.md) | The runtime in a browser: building a game for the web, the page, stores, threads, size |
| [`Desktop/Package.swift`](Desktop/Package.swift) | The runtime on Windows: the desktop shell and how it builds |
| [`AGENTS.md`](AGENTS.md) | Conventions for games built on the runtime |
| [`CONTRIBUTING.md`](CONTRIBUTING.md) | Working on this repository |

## Getting help and contributing

- **Found a bug or a missing API?** Open an issue with the call involved
  and what you expected (for the runtime, what Apple does and what you see
  on Android, Windows or the web). A small scene that shows it is the best report.
- **Writing the same helper in every game?** It may belong in the toolkit:
  open an issue describing it.
- **Want to fix it?** Pull requests are welcome; `CONTRIBUTING.md` has the
  few house rules (above all: match Apple's exact signatures and behaviour,
  and keep the runtime free of any one game's code).
- **Not sure where to start?** [What isn't here](Docs/HowItWorks.md#what-isnt-here)
  lists SpriteKit features the runtime doesn't cover yet.

## License

MIT, in `LICENSE`, except `Platform/Sources/PlatformRigs`, a port of the
Spine Runtimes, which stays under the Spine Runtimes License (see
`LICENSE`). Dependencies fetched at build time (SDL, ANGLE, FreeType, HarfBuzz)
keep their own licenses, and the test fonts carry theirs beside them.
