# OpenSpriteKit

**Take your SpriteKit game beyond Apple's platforms without rewriting it.**

## Games built using OpenSpriteKit

<table>
  <tr>
    <td align="center" valign="top">
      <img src="Docs/Games/switchlings.png" width="80" height="80" alt="Switchlings icon"><br>
      <b>Switchlings</b><br>
      <a href="https://apps.apple.com/app/id6818995219">App Store</a><br>
      <a href="https://play.google.com/store/apps/details?id=com.fleon.switchlings">Google Play</a>
    </td>
    <td align="center" valign="top">
      <img src="Docs/Games/phantom-words.png" width="80" height="80" alt="Phantom Words icon"><br>
      <b>Phantom&nbsp;Words</b><br>
      <a href="https://apps.apple.com/app/id6789995017">App Store</a><br>
      <a href="https://play.google.com/store/apps/details?id=com.fleon.phantomwords">Google Play</a>
    </td>
    <td align="center" valign="top">
      <img src="Docs/Games/zyl.png" width="80" height="80" alt="Zyl icon"><br>
      <b>Zyl</b><br>
      <a href="https://apps.apple.com/app/id6759285712">App Store</a><br>
      <a href="https://play.google.com/store/apps/details?id=com.fleon.zyl">Google Play</a>
    </td>
    <td align="center" valign="top">
      <img src="Docs/Games/hue-rings.png" width="80" height="80" alt="Hue Rings icon"><br>
      <b>Hue&nbsp;Rings</b><br>
      <a href="https://apps.apple.com/app/id6758245846">App Store</a><br>
      <a href="https://play.google.com/store/apps/details?id=com.fleon.huerings">Google Play</a>
    </td>
    <td align="center" valign="top">
      <img src="Docs/Games/sheeping-around.png" width="80" height="80" alt="Sheeping Around icon"><br>
      <b>Sheeping&nbsp;Around</b><br>
      <a href="https://apps.apple.com/app/id1369538992">App Store</a><br>
      <a href="https://play.google.com/store/apps/details?id=com.fleonlabs.sheepingaround">Google Play</a>
    </td>
  </tr>
</table>

Shipped a game with OpenSpriteKit? Open a pull request to add it here.

OpenSpriteKit is a Swift runtime that lets a SpriteKit game's own sources
compile and run on Android, Windows and the web, unedited. Your code keeps
`import SpriteKit`, `import UIKit`, `import CoreGraphics` and the rest; this
runtime answers those imports with its own implementation of the SpriteKit,
UIKit, CoreGraphics and CoreText surface a game uses, draws with OpenGL ES 3
through SDL3 (WebGL 2 in a browser, `Web/`), and puts Google Play's billing,
games services and saved games behind the same Apple-shaped APIs your
managers already call.

Alongside it is a toolkit (`Platform/`): the boilerplate nearly every
SpriteKit game ends up writing for itself (audio, in-app purchases, Game
Center, synced saved data, focus and gamepads, display settings, sprite and
text helpers), as small Swift packages that build against Apple's own
frameworks on iPhone, iPad, Apple TV and the Mac and against the runtime on
Android. A game that uses it gets its purchases, achievements and saves on
both stores from one set of calls, and it's useful on its own in a game that
only ships on Apple platforms.

It grew out of building and porting real, shipping SpriteKit games. It's
open source under the MIT license, and contributions are very welcome.

## What the runtime covers

- **Your scenes, nodes and actions as they are.** `SKNode`, `SKScene`,
  `SKSpriteNode` and your subclasses of them, actions, shaders (GLSL, as
  SpriteKit takes them), crop and effect nodes, warps, emitters, labels,
  transitions and cameras.
- **Text that looks like Apple's.** HarfBuzz shaping and FreeType
  rasterising, matched to Core Text's metrics: bidirectional text, Arabic,
  Thai, CJK, emoji and attributed strings.
- **Google Play behind Apple's APIs.** StoreKit-shaped purchases on Play
  Billing, GameKit-shaped achievements and leaderboards on Play Games,
  `NSUbiquitousKeyValueStore` on Saved Games, sharing, haptics and in-app
  review.
- **Measured against Apple.** Behaviour is checked against SpriteKit on a
  Mac and pinned in host tests, so the Android build looks and moves like
  the iOS one.
- **One build number, one product ID.** The Gradle app template reads the
  Xcode project's version and uses the iOS bundle ID, so both stores stay in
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
| `PlatformStore` | In-app purchases (StoreKit 2, or Play Billing): products, entitlements, restores, promoted purchases |
| `PlatformGameCenter` | Sign-in, achievements and leaderboards that catch up from saved progress (GameKit, or Play Games) |
| `PlatformSync` | Saved data synced across a player's devices (iCloud's key-value store, or Play's Saved Games), with sets that merge instead of overwrite |
| `PlatformInput` | Focus for the Apple TV remote, gamepads and the Mac's pointer; a pressable control base that follows a tap and takes focus; keyboard and Menu handling |
| `PlatformDisplay` | Frame-rate and graphics settings, with an Auto mode that picks a render scale for the device |
| `PlatformDevice` | Haptics, rating prompts at the right moment, play time |
| `PlatformShare` | The share sheet, pasteboard, the App Store review page, feedback mail |
| `PlatformRigs` | Spine 4.2 skeletons posed and drawn in SpriteKit (Spine Runtimes License, see below) |
| `Macros` | `@NSCodingUnsupported` for node subclasses (`inherit:` for pass-through inits, `.requiredPlain` where the base's `init()` is required); `@LocalizedStrings` for the type-safe strings layer; `@LaunchArgument` for debug switches; `@Stored`, `@Synced` and `@SyncedKeys` for saved values; `@DecodableDefaults` for `Codable` types with defaults; `@Singleton` for a type's one `shared` instance |

[`Docs/Platform.md`](Docs/Platform.md) describes each one in detail.

## Getting started

### Try the Android runtime

You'll need a Mac (the host tests compare against Apple's frameworks) and:

- Swift 6.4.2 from [swift.org](https://www.swift.org/install/) via
  `swiftly` (Xcode's Swift can't cross-compile for Android), and the
  `swift-6.4.2-RELEASE_android` SDK;
- Android NDK r30 at `$ANDROID_NDK_HOME`, JDK 17, cmake and ninja.

```bash
git clone https://github.com/fleon/openspritekit.git
cd openspritekit
swift test                                  # host tests: no device needed
Scripts/check-android.sh arm64-v8a          # cross-compiles the runtime (building SDL, FreeType and HarfBuzz the first time)
```

### Bring your game to Android

1. Add this repository as a submodule at `<game>/openspritekit`.
2. Copy `Templates/App/base` to `<game>/Android/App` and fill in its
   placeholders (`Templates/App/README.md` walks through them).
3. Make a Swift package at `<game>/Android/Game` that links your game's
   `Source/` folder, adds a controller adopting `GameHost`, and exports
   `SDL_main`.
4. Build your game's shell library (the first build in a checkout builds
   SDL, FreeType and HarfBuzz for it), then the app:

   ```bash
   openspritekit/Scripts/build-shell.sh --debug arm64-v8a
   (cd Android/App && ./gradlew installDebug)
   ```

[`Docs/UsingInAGame.md`](Docs/UsingInAGame.md) has each step in detail.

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
| [Using it in a game](Docs/UsingInAGame.md) | The submodule, the game's Android package and controller, the `GameHost` contract, the build scripts, the toolchain |
| [How it works](Docs/HowItWorks.md) | The repository's layout, the draw list, SpriteKit's measured behaviour, the renderer, art and its packing, text and fonts, UIKit around the scene, the platform layer (Play Billing, Play Games, Saved Games, leaderboards), the shell, and what isn't here |
| [Tooling](Docs/Tooling.md) | Emulators, devices, the memory guard, and the Google Play, strings, asset names, soundtrack loops, prices, Game Center definitions, screen captures, releases and signing tools |
| [Testing](Docs/Testing.md) | Recipes for devices, simulators and emulators: recording, profiling, SpriteKit's quirks on Apple's GPU |
| [`Web/README.md`](Web/README.md) | The runtime in a browser, on WebGL 2 |
| [`AGENTS.md`](AGENTS.md) | Conventions for games built on the runtime |
| [`CONTRIBUTING.md`](CONTRIBUTING.md) | Working on this repository |

## Why a SpriteKit runtime rather than an engine

A SpriteKit game is mostly code written against SpriteKit: its nodes are
subclasses of `SKNode`, `SKScene` and `SKSpriteNode`, often dozens of them.
Wrapping a C++ engine (Axmol, Cocos2d-x) would mean a hand-written C++
subclass bridging back into Swift for every one, since Swift cannot override
a C++ virtual method. A Swift-native SpriteKit keeps them compiling as they
are, and the surface a game uses is narrower than SpriteKit's: a few node
types, a handful of action primitives, shaders, crop and effect nodes, warps
and emitters.

## Getting help and contributing

- **Found a bug or a missing API?** Open an issue with the call involved
  and what you expected (for the runtime, what Apple does and what you see
  on Android). A small scene that shows it is the best report.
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
`LICENSE`). Dependencies fetched at build time (SDL, FreeType, HarfBuzz)
keep their own licenses, and the test fonts carry theirs beside them.
