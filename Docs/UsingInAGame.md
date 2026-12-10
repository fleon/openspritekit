# Using it in a game

Add this repository as a git submodule named `openspritekit` at the root
of the game's repository. The name matters: a package's identity is its
directory's name, and the manifests here refer to this package as
`openspritekit`.

```
<game>/
  openspritekit/       this repository (submodule)
  Android/
    Game/              the game's package (GAME_PACKAGE_DIR)
    App/               the game's Gradle project (APP_DIR), copied from
                       Templates/App/base, which builds the runtime's
                       Library/ modules in place
```

The game's package depends on `../../openspritekit`,
`../../openspritekit/Modules` and `../../openspritekit/Shell` by path, and
holds:

- **Its sources**, as symlinks into the game's `Source/` at their own paths,
  leaving out the Apple app's entry (`AppDelegate`, `SceneDelegate`, the view
  controller) and the managers that reach Apple's services. Link whole
  folders, not files one by one, so a file the Apple build adds compiles on
  Android too rather than going missing: what a folder leaves out goes in the
  target's `exclude:` (or an Apple-only subfolder), and a file is linked on
  its own only where its folder can't be.
- **A controller** adopting `GameHost`: the Android counterpart of the game's
  view controller and app delegate (launch work in the Apple order, the
  first scene, layout, Back, keys, links). Over `AndroidGameHost` it writes
  only what's the game's own.
- **The managers' bodies**: the game's audio, store, Game Center, iCloud and
  haptics managers, their public API kept name for name, over
  `PlatformShim`'s backends.
- **An entry target** that exports `SDL_main` and calls `Shell.start`, and a
  dynamic library product named `AndroidShell` (the library SDL loads).
  `Templates/Game` has all three to copy:

```swift
@_cdecl("SDL_main")
nonisolated public func SDL_main(
    _ argc: Int32,
    _ argv: UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>?
) -> Int32 {
    Shell.start(
        argc: argc, argv: argv,
        app: AppIdentity(name: "My Game", bundleIdentifier: "com.example.mygame", key: "mygame"),
        game: MyGameController.self
    )
}
extension MyGameController: GameHost {}  // and AndroidGameHost, in its own file
```

`AppIdentity` names the app wherever the runtime needs a name: `CFBundleName`
and `CFBundleIdentifier`, the logcat tag, the window title, the
`debug.<key>.*` system properties, the Google Play page and the saved game
(`<key>-progress`). Use the iOS bundle ID as the Android package name, so one
product ID serves both stores.

Build the game package with the same concurrency settings as its Xcode
target (Swift 5 mode, main-actor default isolation, Approachable
Concurrency): game code is written against them.

## The contract

`Shell/Sources/GLESBackend/GameHost.swift` is everything the shell asks of a
game: made with the view, it launches, lays out in points with the safe area,
idiom and refresh rate, takes Back, keys and links, gets the audio backend,
reports the scene size for a view size, and answers the frame rate and render
scale questions. Nothing in the shell imports a game.

Back that a game doesn't take (`handleBack()` answering false) sends it to
the background, as Back from any app does. A game that closes itself (Back
pressed again on its title) calls `Shell.finishActivity()`, Android's
`Activity.finish()`, which Apple has no equivalent of.

## Scripts

The scripts find the game's Android directory beside the runtime
(`<game>/Android`), or from
`GAME_ANDROID_DIR`, `GAME_PACKAGE_DIR` (default `Game/`) and `APP_DIR`
(default `App/`), in `Scripts/config.sh`.

```bash
Scripts/build-shell.sh --debug arm64-v8a    # the game's AndroidShell library, staged
Vendor/build.sh android                     # FreeType + HarfBuzz, both ABIs (or one: arm64-v8a, x86_64)
Scripts/build-sdl.sh arm64-v8a              # SDL 3.4.20, staged into the game's App
Scripts/check-android.sh arm64-v8a          # this runtime alone, cross-compiled
Scripts/art.sh                              # the game's asset catalogs, packed (HowItWorks.md, "Packing a game's art")
swift test                                  # host tests, on a Mac
```

`Vendor/` is gitignored, so a fresh clone or worktree has no SDL and no
text stack: `build-shell.sh` and `check-android.sh` build them for the ABI
they're asked for the first time it's missing (`ensure_sdl` and
`ensure_text` in `config.sh`), and `build-shell.sh` also re-stages SDL into
a cleaned App. `Vendor/build.sh` and `build-sdl.sh` rebuild them by hand.

`build-shell.sh --debug` is for every check; an optimised build (no flag) is
for measuring frame times, and `--store` for a store upload (no `DEBUG`, and
symbols kept for the bundle's native debug metadata). `Scripts/launch.js`
starts the app with launch arguments, taking its package and activity from
`SKA_APP_PACKAGE` and `SKA_APP_ACTIVITY`.

## Toolchain

Swift 6.4.2 (open source, via swiftly: Xcode's Swift cannot cross-compile),
the `swift-6.4.2-RELEASE_android` SDK, Android NDK r30 at
`$ANDROID_NDK_HOME`, JDK 17, cmake and ninja. Native code links against API
23; an app may declare a higher `minSdk`.
