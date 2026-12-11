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

I make SpriteKit games, and I wanted them on Android without rewriting them
in another engine. OpenSpriteKit is how I got there: a Swift runtime that
answers `import SpriteKit`, `import UIKit` and `import CoreGraphics` with its
own implementation, so a game's sources compile for Android (and now Windows
and the web) as they are. It draws with OpenGL ES 3 through SDL3 (WebGL 2 in
a browser, `Web/`), and puts Google Play's billing, games services and saved
games behind the same Apple-shaped APIs your managers already call.

To be clear about what that means: this isn't all of SpriteKit or UIKit
redone. It's a thin layer over the parts my games use. Where Apple leans on
a huge framework, I reached for the platform's own equivalent instead: AAC
and MP3 music decode through the NDK's MediaCodec on Android and WebAudio in
a browser, and video on the web is still a work in progress. The goal was
to get my games running everywhere, not parity with Apple. If your game
leans on something mine don't, you'll probably hit a gap
([what isn't here](Docs/HowItWorks.md#what-isnt-here)), and filling it is
part of the deal.

Next to the runtime sits a toolkit (`Platform/`): the boilerplate every one
of my games ended up writing for itself (audio, in-app purchases, Game
Center, synced saves, focus and gamepads, display settings, sprite and text
helpers), as small libraries you link one at a time. They build against
Apple's own frameworks on iPhone, iPad, Apple TV and the Mac, and against
the runtime everywhere else, so a game gets its purchases, achievements and
saves on both stores from one set of calls. They're useful in a game that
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
