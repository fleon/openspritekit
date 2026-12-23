# Contributing

Using an AI coding agent? `AGENTS.md` has the conventions every game on this
runtime shares; point your game's own agent file at it.

Thanks for helping. Bug reports, missing APIs, fixes and docs are all
welcome, from a one-line typo fix to a new node type.

## Reporting a problem

Open an issue with:

- the SpriteKit, UIKit or CoreGraphics call involved;
- what Apple does (a screenshot from iOS or a Mac helps) and what you see
  on Android;
- the device or emulator and Android version;
- ideally, a small scene that shows it.

## Making a change

1. **Match Apple exactly.** Fill a gap with SpriteKit's or Apple's exact
   signatures, so a game's code compiles unchanged. Measure the behaviour
   against Apple's on a Mac where the API runs there, and pin it in a host
   test.
2. **Keep it about SpriteKit, not about a game.** Nothing here is specific
   to any game: no game's names, identifiers, content or reasons in code,
   tests, fixtures or descriptions. Describe a change by what SpriteKit or
   Apple does, and test it with neutral fixtures. A game's own Android code
   (its controller, its managers' bodies, its Gradle app) lives in the
   game's repository. The one exception is the README's list of games built
   with the runtime: a shipped game adds its name, icon and store links
   there.
3. **Run the checks** before you open a pull request:

   ```bash
   swift test                              # host tests
   Scripts/check-android.sh arm64-v8a      # the runtime, cross-compiled for Android
   ```

   If you touch `Platform/`, also build it for iOS, tvOS and Mac Catalyst,
   since games use it on Apple platforms too, and run its tests on Mac
   Catalyst, against Apple's own SpriteKit rather than the shim:

   ```bash
   cd Platform && xcodebuild test -scheme SpriteKitPlatform-Package \
       -destination 'platform=macOS,variant=Mac Catalyst' \
       -skipMacroValidation -skipPackagePluginValidation CODE_SIGNING_ALLOWED=NO
   ```

   If you touch `Reality/`, run its tests and, on a Mac whose GPU runs
   Apple's RealityKit, the parity run (`Docs/RealityKit.md`, "Parity"):

   ```bash
   swift test --package-path Reality       # needs the same folder name as Platform's
   Reality/Scripts/parity.sh --record      # Apple's pictures drawn again, and compared
   ```

   A test that only the shim can run (one that reads its draw list or
   delivers its touches, say) goes inside `#if SPRITEKIT_SHIM`; one that pins
   Apple's behaviour runs on both.

   Host tests take their scratch defaults (`scratchDefaults`,
   `scratchSuite`) and tolerances (`near`) from `RuntimeTestSupport`, or
   `PlatformTestSupport` in `Platform/`, rather than a copy of their own.

   `swift test --package-path Platform` needs the checkout's folder to be
   named `openspritekit`: SwiftPM takes the package's name from it. From
   a worktree with another name, run it in
   `git worktree add --detach <dir>/openspritekit HEAD`, and remove that
   worktree afterwards.

   The pull request's checks (`.github/workflows/checks.yml`) run these and
   more, each only when its files change: Platform's tests on Mac Catalyst,
   both Android ABIs, the Android library's Gradle build, `shellcheck`, the
   tools' tests, and
   `Scripts/check-template.sh`, which builds the game templates into an APK
   around a stand-in game (`Templates/Check`) and launches it on an
   emulator, and `Scripts/check-template-apple.sh`, which builds that game's
   `Source/` for iOS. `Checks passed` must be green to merge.

4. **Explain the why** in the pull request: what Apple does, what was
   wrong, and how you checked it.

## Licensing

By contributing, you agree that your contributions are licensed under the
MIT License in `LICENSE`. `Platform/Sources/PlatformRigs` is the exception: it
ports the Spine Runtimes and stays under the Spine Runtimes License.
