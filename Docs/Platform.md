# The toolkit: shared platform code

`Platform/` is a package of its own, for Apple builds as much as Android's.
On iPhone, iPad, Apple TV and the Mac (Catalyst) it builds against Apple's
SpriteKit, UIKit and services; on Android, and on a Mac host for its tests,
against the shim, which `SPRITEKIT_SHIM` selects there. Its sources import

```swift
import SpriteKitShim
```

which on Apple platforms is the shim's passthrough (it re-exports SpriteKit,
CoreGraphics and UIKit, and compiles nothing else), and never `Modules/`,
whose targets collide with Apple's frameworks. `#if SPRITEKIT_SHIM` is kept
for what really differs between the two. It
reaches this package as `..`, so a game's graph holds one
`openspritekit`.

A game adds `<submodule>/Platform` to its Xcode project as a local package
and links the products it uses (in place of its own `Macros` package, which
it deletes: two targets named `Macros` can't share a graph), and its Android
package depends on it by path. Code moved here is public and keeps its
names, so a game deletes its own copy and imports the module (`import
PlatformCore`) in the files that use it.

What belongs here: code a game's helpers and managers would otherwise copy
that carries nothing of any one game. What a game configures (its sounds,
products, achievements, constants) it passes in.

## Game Center (`PlatformGameCenter`)

`GameCenterManager` signs the player in at launch, reports achievements,
sends scores and opens the dashboard and leaderboards, over
`AchievementsBackend` and `LeaderboardsBackend`: GameKit on Apple
(`GameKitAchievements`, `GameKitLeaderboards`), Play Games on Android
(`usePlayGames(channel:mapping:)`, with `PlayGamesMapping(resource:)` reading
the mapping the APK carries), the web page's store where it keeps
achievements (`PageAchievements`, `Web/README.md`, "Stores and game
services"), `LocalAchievements` and `LocalLeaderboards` otherwise. On the
web the service is `.page`, which has no dashboard for the game to open
(`GameService.hasDashboard`): a game leaves its Game Center button out there.
A game configures it with:

- `progress`: each achievement's percentage by its ID, from the game's saved
  data and the moments recorded so far (`percent(_:of:)` and
  `percent(when:)` round as the services count);
- moments (`record(_:)`): firsts saved progress can't tell, kept under
  `momentsKey`, or saved by the game itself (`saveMoments`,
  `resetMoments`) when its synced saved data carries them;
- `banners`: `.whenEarnedHere` (the default: not for what a sign-in catches
  up or another device earned), `.always` or `.never`;
- `logSubsystem`, and `resetsOnSignIn` for a debug reset.

At each sign-in it loads what the service holds and sends only what has
moved past it; a report that doesn't arrive is sent again next time.
`start(presentSignIn:answered:)` hands GameKit's sheet to the game (or the
top view controller) and runs `answered` at the first answer, which a launch
screen may wait on. `player` (`GamePlayer`: the service's ID, name and
GameKit's legacy `playerID`) and `signInChanged`/`playerChanged` are for a
server or a credit; `submitScore(_:context:to:)`, `standing(on:)` and
`showLeaderboards(_:)` for leaderboards.

Where the service is Play Games, a game's Game Center button wears Google
Play Games' mark in its own greens (`PlayGamesMark`: the path data and
colours, and `node(size:manager:isButton:)` drawing it on the button's
centre). Where Play Games can't run (no Google Play services, a build
without it) the button hides itself (`hidesButton(for:)`); Game Center's
button on Apple is never hidden by it. Where the service is Game Center, it
wears Game Center's four bubbles (`GameCenterMark`: their geometry and
gradients, `draw(in:rect:)`, and `texture(size:)` and `node(size:)` drawn
once a size into `DrawnTexture`'s cache). Both marks stand on a 24-unit grid
centred on the button, so `GameServiceMark.node(size:manager:isButton:)`
gives the platform's own with no platform check in the game. Each game keeps
its own button.

## Sharing (`PlatformShare`)

`ShareSheet.present(_:from:)` opens the system's share sheet with strings,
web links and files, from a node: `UIActivityViewController` on Apple
platforms, as a popover pointed at the node (its `RestingBounds`) on iPad
and the Mac; on Android the items are sorted into a `ShareRequest` for the
shell's `SystemShare.sheet`, an App Store link becoming the game's Google
Play page in `storePageLanguage()`. `copy(_:)` puts text on the pasteboard,
`didPresent` is told each time a sheet opens (a recording's marker).
`StoreReviewPage.open(appStoreID:language:)` opens the App Store's
write-a-review page, or the game's Play page on Android;
`FeedbackMail.compose(to:subject:body:over:)` writes a mail in
`MFMailComposeViewController` where mail is set up, else through its
`mailto:` link. Links leave the game through `SystemLinks.open`. Apple TV has
no sheet, pasteboard, review page or mail. Every address, ID and word is the
game's own.

## Store (`PlatformStore`)

`StoreManager` keeps what's owned, prices and purchase dates over a
`BillingBackend`: `StoreKitBilling` (StoreKit 2) on Apple,
`PlayBilling(channel:products:)` on Android, `PageBilling` on the web where
the page's store sells the game's products (`Web/README.md`, "Stores and game
services"), `SimulatedBilling` for a debug build's simulated purchases,
`NoBilling` with no store. A game lists its
products (`StoreProduct`: `.nonConsumable` or `.consumable`), with
`deliver` for consumables, and an optional preview price. What's owned
(bought, or free where the player shops) is cached, so locks are right
before the store answers: the cache stands until the backend says it knows
(`knowsOwnedProducts` after StoreKit's entitlements or Play's first query,
`knowsFreeProducts` once prices have loaded), and simulated purchases never
reach it. The earliest purchase date and when the device
first saw each product owned are kept, so `owned(_:by:)` grants an offer to
whoever owned a product by a deadline. `StoreManager.didChange` is posted
whenever anything moves.

`StoreKitBilling` listens to `Transaction.updates`, finishes unfinished
transactions, buys promoted purchases started on the App Store
(`PurchaseIntent`), hides a promotion on a device that owns its product
(`promoted`), and, with `confirm`, lets a server credit each transaction
before it is finished.

## Audio (`PlatformAudio`)

One `AudioManager` plays a game's sound effects and soundtrack on every
platform, over `AudioBackend`: on Apple platforms `AppleAudioBackend`
(sounds on the shared voices of one `AVAudioEngine`, off the main thread,
decoded as they're first played or ahead while there's room, so hundreds can
be prepared; another engine streaming each track, its intro once and then
its loop section seamlessly, crossfading tracks on player nodes of their
own, and picking the soundtrack up again after an interruption, a route
change or the background), on Android the shell's, which the game hands over
as it opens:

```swift
// At launch
AudioManager.configure(AudioConfiguration(
    sounds: AudioConfiguration.sounds(Sound.self) { sound in
        sound == .step ? AudioConfiguration.Sound(sound.rawValue, rateVariation: 0.9...1.1) : nil
    },
    soundVolume: 0.8, musicVolume: 0.4,
    crossfadeDuration: 2, musicFadeDuration: 0.25,
    musicLoops: loops,                        // [track: MusicLoop]
    settings: .init(write: { cloud.set($0, forKey: $1) })
))
// Android only, in the game's shell wiring
Shell.audioDidOpen = { AudioManager.shared.use($0) }
```

Then `AudioManager.shared.play(_:)` (a name or a `String` enum; returns the
sound's duration; `skipIfPlaying`, `variants`), `playEffect(_:repeats:
variants:level:onFinish:)` and `stopEffect(_:fadeDuration:)` for sounds on
voices of their own, `playMusic(_:loop:)` (the track already playing keeps going,
another crossfades in, nil fades out), `stopMusic`, `pauseMusic`,
`resumeMusic`, `duckMusicForJingle()` and `restoreMusicAfterJingle(duration:)`
(the free functions `playSound`, `playMusic`, `stopMusic`, `pauseMusic` and
`resumeMusic` are the same calls on `shared`, for a scene's one-liners);
`AudioManager.isSoundEnabled` and `isMusicEnabled` are the settings'
switches, saved under `settings.soundEnabled` and `settings.musicEnabled`
unless the configuration says otherwise, and `savedDataDidSync(_:)` follows
another device's. `AudioManager.soundLevel`, from 0 to 1, turns every sound
up or down on top of its own volume, those playing too, for a game with a
volume slider; the game saves it. An effect played at a `level` keeps to that
instead: a narrator with a slider of its own. A play's own `volume` and `pan` (-1 left,
1 right) are for a sound from somewhere in a scene; Android and the desktop
shell play it in the middle. Only the music switch silences the
soundtrack: it mixes with other apps' audio, the player's own music
included, which plays on (an ambient session on Apple platforms, no audio
focus on Android). On Apple platforms the system still silences every app for a call, Siri or an alarm;
the soundtrack comes back as it ends, or at the latest as the app is next
active. Whatever a backend can't do (a voice of
its own, on a backend without them) falls back to playing the sound once.

## Sprites, text and scenes (`PlatformSprite`)

The SpriteKit infrastructure with no game in it. What each game's content
decides, it hands in:

- **Sprites** (`txtr`, `sprite`, `tinted`, `sliced`, `textures(in:)`,
  `forgetTextures(where:)`, `restingFrame(in:)`): a texture cache safe on
  any thread. `SpriteArt.capInsets` gives `sliced` its caps (a generated
  slice table), `SpriteArt.scale` sizes art drawn at a scale of its own
  (`SpriteArt.size` gives the exact size of art resampled to it), and `SpriteArt.whenForgetting` hooks a game's own caches of assets'
  textures (lit shaders' normal maps) onto `forgetTextures`.
- **Nodes and actions** (in `PlatformCore`): `addChild(_:z:at:)` sets a
  node's z-position (and position) as it adds it, and returns it.
  `run(_:withKey:)`, `action(forKey:)`, `removeAction(forKey:)` and
  `hasAction(forKey:)` take an owner's `enum ActionKey: String`, whose raw
  values are the keys (`case pulse = "logo.pulse"`: a prefix still keeps
  two owners apart on one node), at no cost over a string.
  `xConstraint`/`yConstraint` hold a node's x or y.
- **Observers** (`ObserverBag`, in `PlatformServices`, which `PlatformCore`
  re-exports): `observers.observe(name, object:, queue:) { … }` adds a
  block observer and keeps its token; the bag removes them all on
  `removeAll()` or when it goes, so an owner keeps one as a property and
  writes no `deinit`. Foundation's `NotificationCenter` on every platform.
- **Builders**: `path(.moveTo(…), .lineTo(…), .roundedRect(…), …)` makes a
  `CGPath` for `ShapeSprite`, a crop mask or a route (`ArcDirection` as
  UIKit names it: `.clockwise` is a rising angle; `.roundedRect` has
  CoreGraphics' circular corners, `.continuousRoundedRect` UIKit's
  continuous ones, UIKit's own on Apple and elsewhere the shim's
  `ContinuousCorners`, which its `UIBezierPath` draws with too); `label(.font(weight,
  size), .text(…), …)` makes an `SKLabelNode` in `Typography`'s face, or a
  named one (`.fontNamed`); its `.vAlign(.center)`, `.top` and `.bottom`
  make an `AlignedLabelNode`, which aligns the font's text band at its
  `position` by its metrics (`.band(…)` to choose one), the text on its
  baseline. `position` stays the alignment point (the band's centre for
  `.center`) however it's set: in the builder, by `label.position = …`
  afterwards, or by actions (`move`, `scale`, which pivots at that point).
  A font or size change moves the text to stay aligned; a text change never
  moves it. Its `verticalAlignmentMode` names the band's alignment, its
  text draws in a child label, and `colorize` actions don't reach the text
  (set `fontColor`). `rectInScene(for:scene:)` is what a node draws,
  in the scene's space, and holds through rotation (`boundingRect(_:in:)`).
- **Colours** (`hex`, `rgb`, `rgba`, `UIColor(hex:)` from a number or a
  string, `withOpacity`, `blended`, `brightness`, `toVec3`, `cacheKey`).
- **Text** (`wrappedLines`, CoreText's breaks on both platforms): labels
  are aligned by their font's metrics, never by their ink. SpriteKit's
  `.center`, `.top` and `.bottom` place the box round the glyphs in the
  string, so "pqyg" sits higher than "MAP" and a Thai line with marks moves
  again. `label.centerVertically(on:)` (or `align(.top, at:)`, `.bottom`)
  sets the label on `.baseline` and moves it so a band of its font is
  centred on the point, the same baseline for every string in that font
  and size. On a plain `SKLabelNode` that is one-shot, baked into
  `position` from the font and scale of the moment: call it after the
  last `position`, font or scale change. On an `AlignedLabelNode` it sets
  the alignment and moves the label to the point, and the label stays
  aligned. `TextBand.capitals` (baseline to cap height) suits scripts
  with capitals; `.line` (descender to ascender) suits Thai, Lao, Khmer
  and Burmese, whose marks stack above and below and whose typical line's
  ink centres on it. SpriteKit draws a one-line `.baseline` label's
  baseline a point above its `position`, in the label's own points (it
  pads the line's box by one and stands the box on the origin;
  `SKLabelNode.baselinePadding`, measured by `Tools/BaselineProbe`), and
  every one of these takes it off, so the text is drawn where the font's
  metrics put it. `UIFont.baseline(_:at:band:)` gives the baseline's y
  for layout code, and `UIFont.labelY(_:at:band:)` the `position.y` that
  draws a `.baseline` label there. `capitalsOffset` and `centerCapitals`, which measured each
  string's ink, are deprecated. `TextBlockNode` sets every line on its
  baseline, evenly spaced: hung from its first line's top (each line's
  band centred in its height) or, with `anchor: .firstBaseline`, from its
  first baseline, lines spaced by `Typography` or by the font's own
  ascender and descender. `Typography` holds the game's font, line height
  and text band, and `Typography.follow(_:base:)` sets them by the current
  language (`ScriptedLanguage`: a script's own face, line height and
  `textBand`, by default `TextBand.forLanguage` of its code). `FontRegistry.register(fontFiles:)` registers the game's
  font files once each.
- **Icons** (`SVGPath`, `IconDrawing`, `IconPart`): a game's enum of icons
  lists each one's path data, stroked or filled, on a grid; `node(size:color:)`
  draws it once a size into `DrawnTexture`'s cache and tints it.
  `ShapeSprite` draws rings, pills, discs and outlines the same way, never
  as shape nodes.
- **Gradients** (`DrawnTexture.linearGradient`, `radialGradient`,
  `GradientStop`): linear and radial gradients through any number of stops
  (or two colours, or a glow fading to clear), drawn by CoreGraphics on
  Apple and the shim's bitmap context on Android into `DrawnTexture`'s
  cache, keyed by everything they draw, at the screen's density. Colours
  mix as CoreGraphics mixes them (in sRGB), not in linear light as Core
  Image's gradient filters do.
- **Loading spinner** (`LoadingSpinner`): an arc of a ring that reaches all
  the way round and back every period while it turns, its ends round, in
  any colour (`color`, which can change while it shows) at the game's
  `radius` and `thickness`. A shader draws it on one sprite, so it builds
  no path or texture per frame and looks alike on Apple and Android.
  `LoadingSpinnerSweep` is its curve alone.
- **Scenes** (`LoadableScene`, `TransitionManager.show`/`present`,
  `offMainActor`, `BuildGate`): `TransitionManager.sceneSize`, `scaleMode`
  and `duration` are the game's, and `present` takes the game's loading
  scene. `SceneLayout` is the safe area, the display's rounded corners
  (`DisplayCorners`), a camera's occlusion (iOS 27.1's `reservedRegions`)
  and where round buttons stand in the corners or a rail, by the game's
  `SceneLayout.Metrics`.
- **Launch splash** (`StudioSplashScene`): a studio's logo over a footer
  line or two, held at least a minimum time and until the game reports
  what it waits for `ready` (a game service's first answer, a feed), never
  past a maximum, then `onReady`; `present(_:in:)` crossfades into the
  game's first scene. The logo's asset, the footer's text and font, the
  colours and the timings are the game's (`StudioSplashScene.Style`), so
  nothing here names a studio. Its sizes are for an iPhone 16 Pro (393 ×
  852 points, turned for landscape) and scale to fit the view, so the
  splash keeps its proportions on a phone, a tablet, a window, a TV and
  Android. `StudioSplashGate` is its timing alone.
  `StudioSplashScene.launch(in:style:waitingFor:firstScene:)`
  (`StudioSplashLaunch`) is the whole launch, the same from an iOS view
  controller and an Android controller: it presents the splash on the
  view's first real size, fits it in `layout(_:)` (true while it holds the
  view) and starts its clock in `start()`. Its waits are named conditions
  run as the view appears (`.until` an async call returns, `.callback`,
  `.reported` by the game through `ready(_:)`, and `PlatformGameCenter`'s
  `.gameCenter(manager)`, the sign-in's first answer), every one bounded by
  the style's `maximumDuration`. The first scene is `.built` behind the
  splash, made `.whenReady`, or the game's own `.handOff`;
  `preloadsLogo` holds the splash until its logo's texture is in.
  `StudioSplashLaunchSteps` is its order alone.
- **Localization** (`Localizer`): the player's pick, else the device's
  language among the game's (`LocalizationLanguage`), its strings read from
  the bundle's `.lproj` with a content table keyed by its text; on Android
  from the APK's `lproj/`, through the shim's `.strings` parser, so the
  player's pick holds there too.
- **The strings layer** (`@LocalizedStrings` and `@L`, in `Macros`): an
  enum whose cases each carry their key, English fallback and translator
  comment (`@L("levels.completed", "%d of %d", comment: "…") case
  completed(Int, Int)`) gets `key`, `fallback`, `comment` and `localized`,
  one switch apiece. `localized` is `NSLocalizedString` (with a `table:`
  and `bundle:`), or the enum's own `lookup` (`lookup: .custom`, for a
  `Localizer`), then `String(format:)` or `localizedStringWithFormat`
  (`formatting:`, per enum or per case) with the associated values in
  order. A key built at run time is `@L(.custom)`, read from the enum's
  `customKey` and `customFallback`; `formatting: .custom` hands the looked-up
  string to its `customLocalized(_:)`. `finishing: .custom` hands every
  string with values in it to the enum's own `finish(_:format:)`, for what a
  translation settles once it knows the value (another form of a name after
  "of", a Korean particle after a vowel), but for a case that is
  `formatting: .custom`, whose string is its own to finish. The compiler flags a case without
  `@L`, a fallback whose placeholders don't match the associated values, and
  a key used twice; generated members carry the enum's `nonisolated`.
- **Debugging** (`Markers`, `FrameLog`; `LaunchArgumentReader` in
  `PlatformCore`): the arguments are the game's; the reader answers fixed
  values in a release build. `@LaunchArgument("Key")` (`Macros`) writes a
  `var`'s getter as one read: the declared type picks the method (`Bool`,
  `String?`, `Int?`, `Double?`, `CGFloat?`, `CGSize?`, `[String]?`,
  `[Double]?`, a `String`-backed enum), `as:` another (`.fraction`), and
  `unset:`, `release:` and `separator:` pass through; a non-optional reads
  as its zero when the key isn't given. It reads the enclosing type's static
  `reader`, or the expression `reader:` names, and diagnoses a type it can't
  read, which keeps a hand-written getter.
## Haptics, ratings and play time (`PlatformDevice`)

`HapticsManager` plays UIKit's kinds of feedback (`lightImpact()`,
`mediumImpact()`, `softImpact()`, `selectionChanged()`, `success()`,
`warning()`, `error()`, …) where the device has haptics and the player
hasn't turned them off: an iPhone's generators (prepared again after each
use), an Android device's vibrator wherever it has one (`VibrationSupport`,
`-Vibrator NO` in a debug build), never Apple TV or an iPad. The switch
(`isHapticsEnabled`, on by default) is kept in `storage` under `settingKey`
(`settings.hapticsEnabled`); a game that syncs its settings hands in a
`ValueStorage` that saves through its sync manager and lists
`HapticsManager.syncedKeys`.

`ReviewPrompt` is one rule for asking for a rating (`.milestones` reached,
`.playTime` past a minimum, or `.once` when a condition first holds) and
the record of what it asked, in a `ValueStorage` under its key: the
milestones asked at as `[Int]`, `true` once a one-off asked, and a snooze's
end as `<key>.snoozedUntil`. `requestIfDue()` asks the store (the App
Store through the foreground window scene; Play In-App Review on Android)
and records it; a game with its own "enjoying the game?" flow reads
`isDue` and calls `markRequested()` or `snooze(for:)`.

`AppUsageTracker` counts play time on every device: each device adds its
own seconds under `<keyPrefix><device id>` while the game is in front, and
the total sums every device's, so syncing the prefix (`.latest`) loses
nothing.

## Synced saved data (`PlatformSync`)

`ICloudSyncManager` keeps saved data the same on the player's devices over
`SyncEngine`: user defaults stay the store here, `set` saves a value where
the latest change wins (nil removes it), `insert` and `resetSet` keep a set
every device adds to, and the keys another device changed are posted as
`didUpdateLocalData`: `observeUpdates { keys in }` hears them (keep its
token), and `updatedKeys(in:)` reads them from a notification. `start(syncing:prefixes:)` names what syncs: each
owner's `syncedKeys`, and prefixes for keys made as play goes on. The
cloud is `ICloudKeyValueStore` on Apple platforms (over
`NSUbiquitousKeyValueStore`, one record a key, or `.flat`: values under
their keys and times beside them, as games kept them before records), Play
Games Saved Games on Android once the wiring hands it in, or
`LocalOnlyCloud`, which keeps everything on the device (a test run kept
off iCloud). `Configuration` names where each key's time is kept
(`sync.<key>`, or an older build's layout, read alongside). Set
`ICloudSyncManager.configuration` and `cloud` before `start`: a game whose
iCloud data is flat that started on the default `.records` cloud would
replace its values with records its earlier builds can't read.

## Android's wiring (`PlatformAndroid`)

`AndroidPlatformServices.install(_:)` puts a game's managers on Google Play
and the device, once, before its launch work starts them. It makes each
backend the configuration asks for and hands it to the receiver the game
names: Play Games' achievements and leaderboards to its Game Center
manager (`.toolkit(gameCenter:)`, or `GKLeaderboard.backend` for a game
that calls GameKit's leaderboards itself: see [Leaderboards](HowItWorks.md#leaderboards)), the
signed-in player to `GKLocalPlayer.local`, Saved Games to its sync manager (flushed as the game
leaves the front, synchronized as it comes back), Play Billing or simulated
purchases to its store. Play Games needs the mapping packed in the APK
(`PlayGamesMapping.bundled()`); without it achievements and saved data stay
on the device. It also sets the device's hooks (haptics, battery saver as
Low Power Mode, and on request the status bar, battery,
connection and image codecs). Its sources are all `SPRITEKIT_SHIM`, so Apple
builds compile it empty.

`PlatformAndroidHost` is what a game's controller stands on, likewise
Android's alone. `GameHostSurface` owns the view, the window, its window
scene (kept: the window's reference is weak) and the screen, and copies each
layout into them, the idiom and `DisplaySettings.screenMaximum`, with
`-SafeAreaInsets` in a debug build; its `launch` (a `StudioSplashLaunch`)
holds the view until the first scene. `AndroidGameHost` answers the
`GameHost` members every game answers alike from the surface (layout, the
scene sized to `sceneSize(for:)` then `didLayout(_:)`, `didAppear`,
`captureFrame`, `debugSummary`), `AudioManager.shared` (`useAudio`),
`-FixedFrameStep` in a debug build (`0.0333` or `1/30`), and `DisplaySettingsHost`; Back, keys
and links go untaken until the game writes its own.
`AndroidPlatformServices.Configuration.toolkit(gameCenter:syncsSavedData:store:statusBar:)`
hands the toolkit's managers their Play backends (achievements and
leaderboards, Saved Games under `ICloudSyncManager`, Play Billing for the
store's products, the status bar), and `DisplaySettings.Configuration
.withLaunchSplash` keeps Auto from measuring the splash and reads
`-RenderScale`.
## Input: focus, gamepads, keys (`PlatformInput`)

Focus is how the Apple TV remote, gamepads and the Mac's pointer reach a
scene's controls. A control adopts `Focusable` (where it sits, whether it
takes focus now, showing focus its own way, `fadeFocusRing` for a ring that
glows), and a control that takes some moves itself `FocusSteering`.
`SceneControls` collects what's on screen in reading order, only a popup's
while one is open (a direct child of the scene adopting `FocusOverlay`),
skipping hidden, faint and `hidesFocus` subtrees; a scrolling list adopts
`FocusScrollArea` so its controls out of view still take focus and scroll
in. `FocusNavigator` moves focus to the nearest control each way
(`nearest(from:among:_:)`), presses it, starts where the scene or popup
says (`FocusDefaulting`) and comes back where it was when a popup closes.

`FocusDriver` is what a view controller holds: on Apple TV focus always
shows; elsewhere a gamepad's first press brings it up where the screen
starts it, and a touch (`TouchWatcher` on iOS, `watchTouches(in:)` on
Android), the Mac's pointer moving (`HoverFocus`, which shows focus under
the pointer meanwhile) or the last gamepad going hide it again.

`GamepadInput` reads extended gamepads: GameController on Apple, the
shell's `GamepadEvents` on Android. The d-pad or left stick points a way
(with press and release thresholds on the stick), the pad that last
pointed holds it and a held way repeats; each button sends one press
(`Action.move`, `Action.press`). `FocusDriver.connect` has the d-pad and A
drive focus and hands the other buttons to the game. On Apple TV, which
turns a gamepad's presses into the remote's too, `routeRemotePress` holds
the remote's back for the echo window and drops the echoes; Menu stays the
remote's way back. `playScript` plays `GamepadScript` steps on a pretend
pad for test runs, and `showVirtualGamepad` puts up Apple's on-screen one.
Timings and thresholds are `GamepadConfiguration`'s and
`FocusConfiguration`'s (`FocusNavigator.configuration`).

`PressableNode` is the base for a game's buttons, switches and tiles. It
follows one touch from down to up (pressed while the finger is on its
`hitFrame`, grown by `touchSlop`; let go while it strays off; firing as it
lifts on it, or as it lands with `trigger = .touchDown`), ignores a second
finger, drops a cancelled touch, takes no press or focus while disabled
(still swallowing its touches), and is `Focusable`: the remote's click, a
gamepad's A or a key fire it through `activate`, with the press flashed
(`flashPress()`, for the control's `flashDuration` or the configuration's;
a subclass may override it).
Its look is the subclass's: by default a press shrinks `pressScaleNode`, a
disabled control fades and focus fades `focusRing`, and `showPressed`,
`showEnabled` and `showFocused` replace those. Firing runs `onTap`, or a
subclass's `perform(_:)` (a switch flips there; `PressSource` says where a
touch let go); sounds and haptics go in `playFeedback`, or once for every
control in `PressableNode.feedback`. Defaults are `PressConfiguration`'s.
A control that can't subclass it (a sprite, or one a game hands touches its
own way) holds a `PressTracker`, the same state machine, or calls
`pressBegan(at:)`, `pressMoved(to:)` and `pressEnded(at:)` itself. A game
whose scene hands touches out sets `handlesTouches = false` on its controls
(or `PressConfiguration.handlesTouches` for all of them), so SpriteKit gives
the touches to the scene rather than the control. A touch's end that
arrives before its late start (handed out a frame after touch-down)
completes the tap as the start comes, within `lateBeganWindow`, with no
`cancelPress()` needed. Every tap that fires, by touch or activation, calls
`showTap(_:pressShown:)` once before `perform`; by default it flashes the
press where `showPressed` never showed it (an activation, or a tap completed
late), and a control whose press look is a one-shot effect (a bounce) puts
it there.

`KeyboardControllable` (keys by HID usage; the remote's Back and Android's
back arrive as Escape) and `MenuToggling` (a gamepad's Menu) are the scene
protocols the controllers route to, and `TouchOrigin` (with
`TouchOriginWindow`) remembers where the player last touched or pressed.

`PlatformPointer` gives the pointer a picture on the Mac (Catalyst):
`attach(to:)` once with the game's view, then `cursor`, a `PointerCursor`
of a `UIImage` and its hot spot (from the top left, in points), or
`.arrow`. The image draws at its own scale, so a 2x one is sharp on a
Retina screen. It changes under a resting pointer too, and the system's
arrow comes back while the pointer is outside the view or another app is in
front. Make each cursor once and keep it: setting the one already up does
nothing, so a scene may set it every frame. On iOS, tvOS, Android, Windows
and the web both calls compile and do nothing yet.

## Display: frame rate and graphics (`PlatformDisplay`)

`DisplaySettings` holds the player's frame rate (Auto, or one of
`Configuration.frameRates` the screen can draw) and graphics tier (Auto, or
one of five shares of the pixels, `Graphics`, which a game names in its own
strings), kept on the device under `keyPrefix`. Auto draws at 60 (50 on a
50 Hz screen), never slower, and between Highest and Medium as
`RenderScaleGovernor` chooses once for the device (`noteAutoChosen`); a
pinned scale or a simulator leaves Auto nothing to choose. `choices` is
what the renderer applies, `running` what it draws at now. A game
configures the store, the scenes that measure (`isMeasured`: not a loading
screen), a pinned scale, a logger and a save hook for syncing
(`didSave`, `pickKeys`, `savedDataDidSync`).

On Apple, `RenderScaleController` applies them to the game's `SKView`
(rate, `contentScaleFactor` and the Metal drawable), timing frames as the
view's delegate; the game calls `apply()` as each scene change starts,
`fitDrawable()` after layout, and hears density changes through
`onDensityChange`. A game with a 3D picture behind the view
(`Docs/RealityKit.md`) sets `onPictureScale`: the scale is then that
picture's, chosen by the frames it says it drew (`pictureWasDrawn`), and the
view keeps all the screen's pixels. On Android the shell's renderer applies them through
`GameHost`: a controller that also adopts `DisplaySettingsHost` gets its
display members (`displayChoices`, `observeDisplayChoices`, `isMeasured`,
`setRunning`, `noteAutoChosen`, `pinnedRenderScale`) from
`DisplaySettings`, so it needn't write them.

`StatusBarSetting` is the settings' status bar switch: `isVisible`, saved
on the device under `settings.statusBarVisible` (the key, the default of
hidden and a save hook for syncing are its `Configuration`'s), posting
`didChange`. On Apple the game's view controller answers
`prefersStatusBarHidden` with `StatusBarSetting.isHidden` and calls
`StatusBarSetting.follow(self)` once; on Android
`.toolkit(..., statusBar: true)` shows and hides the bar as it changes.

## Spine rigs (`PlatformRigs`)

A port of spine-core 4.2's runtime, played and drawn in SpriteKit. Use of
the Spine Runtimes is subject to the Spine Runtimes License: a game that
ships it needs a Spine license.

- `RigData` reads a skeleton Spine 4.2 exported as JSON, its images packed
  into one texture whose places a top-level `atlas` table gives (`[x, y,
  width, height]` in pixels, y down, by image name). It reads bones in every
  inherit mode, shear, slot colours, the default skin's regions, meshes
  (weighted or not), clips and paths, IK, transform, path and physics
  constraints, and bone, colour, two-colour (its light colour), attachment,
  deform and draw order keys; a JSON's other top-level fields are kept in `extras`.
  `RigData.named(_:)` reads a rig once and keeps it; by default it reads
  `Rig<name>.json` and `.png` from the bundle, and a game that packs rigs
  its own way sets `RigData.loader`.
- `RigPose` is AnimationState and Skeleton: tracks played, queued and
  cleared (`setAnimation`, `addAnimation(delay:)`, `clearTrack`), crossfades
  (`defaultMix`, `setMix(from:to:duration:)`, an entry's `mixDuration`),
  listeners (`onStart`, `onInterrupt`, `onEnd`, `onComplete`), `timeScale`,
  `skeletonColor`, the slots' `drawOrder`, and
  `play(_:loop:rate:from:until:then:rise:mix:track:)`,
  which plays at a rate (backwards down to `until`), from a time, then hands
  over to another animation, and scales how high `riseBone` lifts. `origin`
  is where the skeleton stands: physics trails behind as it moves, and every
  position read back (`boneTransform`, `worldVertices`) is relative to it,
  with weighted vertices taken relative to it before weighting.
- `RigNode` plays one: each mesh, and each region as its quad, draws as its
  own triangles (`RigMeshNode`), tinted, in the pose's draw order; clips
  mask what they hold (the slots after them in the setup order). A rig
  whose art never tints makes its meshes untinted, and makes them again
  tinted the first time its `skeletonColor` does (a rig greyed out). It ticks itself, trails physics behind its moves through the scene
  (`feelsMoves`), holds still while hidden, carries nodes on bones
  (`carry(_:on:)`), and caches its parts as one texture while it stands
  still (`caching:`, or a subclass's `mayCache`). Subclass it for what a
  game draws on a rig (`didRender()`).
- `RigMeshNode`: on Apple platforms, sprites whose shader tests each pixel
  against a few triangles; on the shim, one sprite carrying its triangles
  (`SKTriangleMesh`). A game shades meshes its own way (a light, a normal
  map) with `RigMeshNode.Shading`: GLSL run on each texel and on the
  result, with its uniforms. Shaders with attributes are primed before they
  draw (`AttributeShaders`, `RigMeshNode.primePending`, `primingGate`,
  `forgetShaders(where:)`); `ShaderPrimer` primes a screen's other shaders a
  few a frame.

```swift
// At launch, for rigs packed as a deflated skeleton plus a places JSON
RigData.loader = { name in MyRigs.read(name) }   // returns RigData(json:textureURL:)
// A rig
let rig = RigNode(name: "Hero", unit: 0.5, slotZ: 0.001)
rig?.pose.defaultMix = 0.15
rig?.pose.riseBone = rig?.data.bone(named: "move")
rig?.play("jump", loop: false, then: "idle", rise: 40)
```

`Platform/Tools/Rig/verify-pose.js` checks the runtime against spine-core
4.2, frame by frame: it plays every animation of a folder of rigs (looping,
crossfading, travelling) and any schedules given through `RigPose` and
spine-core alike, and prints the largest differences in bone transforms,
vertices and colours, and any attachments and listener events that differ
(`node Platform/Tools/Rig/verify-pose.js --rigs <dir> --spine-core <dir of
@esotericsoftware/spine-core>`). The tests' synthetic skeleton
(`Tests/PlatformRigsTests/Fixtures/RigTest.json`) uses every feature, and its
frames as spine-core posed them are checked in the tests.

Checks: `swift test --package-path Platform` on the host, the Apple builds
(`xcodebuild -scheme <product> -destination 'generic/platform=iOS
Simulator'`, and tvOS and Mac Catalyst), and `Scripts/check-android.sh`,
which builds it for Android.
