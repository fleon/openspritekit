# Tooling

The scripts and tools every game built on the runtime shares: test devices,
the memory guard, and the store, strings, art, audio, pricing, capture,
release and signing tools.

## Emulators

`Scripts/emulators.sh` lends emulators from a pool of four that every game on
the machine shares, one session to a slot:

```bash
eval "$(Scripts/emulators.sh acquire <session>)"   # exports ANDROID_SERIAL
Scripts/emulators.sh release <session>
Scripts/emulators.sh status
```

Slots boot on the host GPU and lapse after their lease. Each new owner gets
the slot as its AVD defines it: screen size and density, rotation (unlocked,
upright), font and animation scales and the games' debug properties are
reset. A machine names its
pool's AVDs, state and the debug properties cleared for each new owner in
`~/.config/spritekit-android/pool.env` (see the script's header). Emulator
frame times describe the host's GPU, not a phone's: measure performance on a
device.

## Devices

`Scripts/device-lock.sh` shares the machine's physical test devices between
sessions, worktrees and games, one run at a time:

```bash
Scripts/device-lock.sh run <device> <session> [--wait] -- <command...>
Scripts/device-lock.sh status
```

`run` takes the device (or waits for it with `--wait`), renews the lock while
the command runs, and releases it when the command ends; when the device is
busy it exits 1 without running anything. `acquire`, `wait`, `renew` and
`release` hold a device by hand. A lock not renewed for 30 minutes is stale.
The machine lists its devices (`SKA_DEVICES`) and where the locks live
(`SKA_DEVICE_LOCKS`) in `~/.config/spritekit-android/devices.env`, which is
also the place for what a session needs to reach each one: device IDs,
addresses and adb servers stay on the machine, never in a repository.
[`Docs/Testing.md`](Testing.md) has the recipes for testing on devices,
simulators and emulators.

## Memory guard

`Tools/guard.js` runs a command and kills it, with everything it started, once
their resident memory together passes a limit in GB, so a runaway script can't
take the machine down (Node's own heap limit misses typed arrays and native
libraries). It prints the peak, and exits with the command's code, 137 when it
killed it, 2 on a bad command line and 127 when the command can't start.

```bash
node Tools/guard.js 12 -- <command> [args...]
node --test Tools/guard.test.js
```

A game keeps a shim at its own `Tools/guard.js`, so `node Tools/guard.js …` in
its scripts and docs runs this one. The shim requires
`../openspritekit/Tools/guard.js`, and when the submodule isn't
checked out (a fresh worktree) it says so and exits 2 rather than run the
command unguarded.

## Google Play

`Tools/Play/play.js` is every game's Google Play tool: the store listing,
images, managed product, Data Safety and releases, the nightly testing build
among them (to internal testing, copied to closed testing and sent for
review). Each game runs it through a two-line `play.js` in its own Play
directory, beside its `listing.json` and `play.json`;
[`Tools/Play/README.md`](../Tools/Play/README.md) has the layout, the steps and
the rules it keeps.

## Strings

`Tools/Strings/strings.js` is every game's strings tool: it checks that each
language's `.strings` tables have the base's keys, order and placeholders and
that the type-safe strings layer names only keys the base has, exports
strings for translators (JSON, CSV or XLIFF) and imports their work back,
lays translations out as the base, and builds tables from JSON. Each game
runs it through a two-line `Tools/Strings/strings.js` beside its
`strings.json`; [`Tools/Strings/README.md`](../Tools/Strings/README.md) has the
settings and commands.

## Asset names

`Tools/Assets/assets.js` checks the image and sound names a game's Swift
passes (`txtr`, `sprite`, `UIImage(named:)`, `playSound`, a sound enum's
cases, ...) against its asset catalogs and sound files, and lists the
assets nothing names and the names built at run time it can't check. Each
game runs it through a two-line `Tools/Assets/assets.js` beside its
`assets.json`; [`Tools/Assets/README.md`](../Tools/Assets/README.md) has the
settings.

## Soundtrack loops

`Tools/Audio/music.js` makes every game's soundtrack loop on the beat: it
finds where each master repeats musically (after its intro, before its
ending, on matching bars), cuts and encodes the `.m4a` files the game bundles
with the seam crossfaded in, writes the loop points as Swift for
`AudioConfiguration.musicLoops`, and checks every seam as the player renders
it. Each game runs it through a two-line `Tools/Audio/music.js` beside its
`music.json`; [`Tools/Audio/README.md`](../Tools/Audio/README.md) has the
settings and commands.

## Prices

`Tools/Pricing/` prices every game's app or in-app purchases by purchasing
power: `ppp.py` turns World Bank price levels and live exchange rates into a
target per storefront, `appstore.py` plans (and with `--send` sets) the App
Store schedule at the nearest price points, `play.py` prices each Google Play
region as the App Store prices it, and `product.js` creates the one-time
product on Play. A game runs each through a two-line shim beside its
`pricing.json`; [`Tools/Pricing/README.md`](../Tools/Pricing/README.md) has the
settings and the rules it keeps.

## Game Center definitions

`Tools/GameCenter/gamecenter.js` keeps a game's Game Center achievements and
leaderboards in App Store Connect in step with a definitions file in the
game's repository, through `asc`: it prints a plan, and creates or corrects
only with `--send`. `Tools/GameCenter/generate-art.js` paints the achievement
images with Codex. A game runs each through a two-line script in its own Game
Center directory, beside its `achievements.json`;
[`Tools/GameCenter/README.md`](../Tools/GameCenter/README.md) has the layout and
the rules it keeps. A game that keeps its achievements only in App Store
Connect needs neither.

## Screen captures

`Tools/Capture` films games for their store pages. `capture.js` shoots a
game's screens on an emulator or a simulator, in every language, from the
game's `capture.json` and its own hooks (a patch script that wires launch
arguments into a scratch copy, never the repository), checks a set against
Play's and the App Store's rules and draws contact sheets. `apple.js` is the
simulator, Mac and session plumbing a game's own recording tools bind to it
(previews, trailers, laid-out screenshots), with `mac-record.swift` for the
Mac app's window, and `parity-pair.sh` compares one state on an emulator and
a simulator. Games run them through shims at their old paths;
[`Tools/Capture/README.md`](../Tools/Capture/README.md) has the settings and
commands.

## Releases

`Tools/Release/` holds every game's nightly release and its build number.
`nightly.js` ships one build, when PRs were merged since the last, with one
build number to TestFlight and to Play's internal and closed testing (through
`Tools/Play/play.js`); `version.js` works out that number, one past the
highest the project, App Store Connect and Play have taken, and bumps the
version once it's in production on the App Store. Each game runs them through small
shims with its settings in `Tools/Release/release.json`;
[`Tools/Release/README.md`](../Tools/Release/README.md) has the settings, the
steps and the rules.

## Signing

Keystores live in 1Password, never in a repository or a loose file. Each is
one item in the `Game Signing` vault (`SIGNING_VAULT` names another): the
keystore file (`keystore`), its password (`password`), alias (`alias`) and
certificate SHA-1 (`sha1`, what Google's consoles ask for).
`Scripts/signing.sh` reads and writes them through the 1Password CLI, which
signs in through the 1Password app (Settings → Developer → Integrate with
1Password CLI). So that builds never stop for Touch ID, reads go through a
service account that can only read that vault, when there is one: its token
in `OP_SERVICE_ACCOUNT_TOKEN`, or in the macOS Keychain under the service
`op-service-account-game-signing` (`SIGNING_TOKEN_SERVICE` names another).
`store` always signs in through the app, as it writes:

```bash
Scripts/signing.sh store "<Game> Android Upload Key" upload.jks   # password from SIGNING_PASSWORD, or asked
Scripts/signing.sh sha1 "<Game> Android Upload Key"
Scripts/signing.sh fetch "<Game> Android Upload Key" build/signing/upload.jks   # checks the SHA-1
Scripts/signing.sh debug   # ~/.android/debug.keystore from "Android Debug Keystore", only when missing
```

A game's `build.gradle.kts` (as `Templates/App` has it) fetches its key only
when a release build runs and deletes it when the build ends, failed or not
(a build service closing); a build killed before then leaves it for the next
non-release build to delete. Debug builds ask 1Password only when the shared
debug keystore is missing, so they don't stop for Touch ID:

```kotlin
val uploadItem = "<Game> Android Upload Key"
val signingScript = file("../../../openspritekit/Scripts/signing.sh").path
fun signing(vararg args: String): String =
    providers.exec { commandLine(signingScript, *args) }.standardOutput.asText.get().trim()
val signsRelease = gradle.startParameter.taskNames.any { "Release" in it }
val uploadKeystore = layout.buildDirectory.file("signing/upload.jks").get().asFile
if (!signsRelease) {
    uploadKeystore.delete()   // left by a release build that was killed
    signing("debug")
}

abstract class ForgetUploadKey : org.gradle.api.services.BuildService<ForgetUploadKey.Params>, AutoCloseable {
    interface Params : org.gradle.api.services.BuildServiceParameters {
        val key: RegularFileProperty
    }
    override fun close() {
        parameters.key.get().asFile.delete()
    }
}
if (signsRelease) {
    gradle.sharedServices.registerIfAbsent("forgetUploadKey", ForgetUploadKey::class) {
        parameters.key.set(uploadKeystore)
    }.get()
}

android {
    signingConfigs {
        if (signsRelease) create("upload") {
            signing("fetch", uploadItem, uploadKeystore.path)
            storeFile = uploadKeystore
            keyAlias = signing("alias", uploadItem)
            storePassword = signing("password", uploadItem)
            keyPassword = storePassword
        }
    }
    buildTypes { release { signingConfig = signingConfigs.findByName("upload") } }
}
```
