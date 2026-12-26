import CAndroidShell
import Foundation
import GLESBackend
import PlatformServices
import PlatformShim
import ShellCore
import SpriteKitShim

/// The web shell: the game as WebAssembly in a page, drawing into the page's
/// canvas through WebGL 2. The renderer and its GL calls are the Android
/// shell's (`GLESBackend`); the page makes each call on its WebGL 2 context
/// (`Host/src/webgl.ts`).
///
/// A browser gives a page one thread and wants it back between frames, so
/// the page drives the loop: it calls the game's `main`, where the game calls
/// `start` as its desktop `main` calls `Desktop.start`,
///
///     Web.start(app: AppIdentity(name: "My Game", bundleIdentifier: "com.example.mygame", key: "mygame"),
///               fonts: ["MyFont-Regular"],
///               game: MyGameController.self)
///
/// and `start` returns; then the page calls `ska_web_frame` once an
/// animation frame, and the input exports below as its events come. Work
/// sent to other threads elsewhere (`DispatchQueue`, `Task`) runs on the
/// one thread between frames (`WASIDispatch`).
///
/// The game's files (art, fonts, audio, resources, laid out as the APK's
/// assets are) are the page's, at the root of its WASI file system; what the
/// game saves is in `/data`, which the page keeps in the browser's storage.
///
/// Arguments come from the page's URL: `?args=-Capture,/tmp/frame.png`.
public enum Web {
    /// Ends the run after the frame in hand: the page stops calling.
    public static func quit() { running = false }

    private static var running = true

    /// The audio the game plays through.
    public private(set) static var audio: AudioBackend = NullAudioBackend()

    fileprivate static var renderer: FrameRenderer?
    fileprivate static var size = CGSize.zero
    fileprivate static var metrics: WindowMetrics?
    fileprivate static var index: UInt64 = 0
    fileprivate static var previous: TimeInterval = 0
    fileprivate static var lastSave: TimeInterval = 0
    fileprivate static var active = true

    public static func start(
        app: AppIdentity,
        fonts: [String],
        launchDefaults: LaunchDefaults = .none,
        resourceFolder: @escaping ResourceBundle.FolderRule = ResourceBundle.defaultFolder,
        game: any GameHost.Type,
        configure: (@MainActor () -> Void)? = nil
    ) {
        AppIdentity.current = app
        _ = MainThread.claim()
        let executor = MainActorJobs.executorReference
        if ska_set_main_executor(executor.identity, UInt(executor.implementation)) == 0 || !MainActorJobs.isInstalled {
            Log.warning("main actor: the runtime's executor hook isn't there")
        }
        #if !_runtime(_multithreaded)
        GlobalExecutor.install()
        #endif
        // The page passes the URL's `args` as the process's.
        ShellArguments.install(argc: CommandLine.argc, argv: CommandLine.unsafeArgv)
        MediaTime.source = { TimeInterval(SDL_GetTicksNS()) / 1_000_000_000 }

        var storage: String?
        if let path = SDL_GetPrefPath(nil, app.name) {
            storage = String(cString: path)
            SDL_free(path)
        }
        GameEnvironment.install(defaults: launchDefaults, storage: storage)

        // Before the game launches (`GLESBackend.prepare`), which hands its
        // managers the page's services.
        installPageServices()

        AssetBundle.fontFiles = fonts
        GLESBackend.resourceFolder = resourceFolder
        GLESBackend.game = game
        GLESBackend.configureGame = configure
        GLESBackend.prepare()
        installSystemServices()
        // Web Audio, unless the run asks for none.
        if !ShellArguments.has("-NoAudio") { useAudio(WebAudioBackend()) }

        // The page made the WebGL 2 context before calling `main`, and the
        // canvas has its size.
        var width: Int32 = 0, height: Int32 = 0
        ska_web_canvas_size(&width, &height)
        size = CGSize(width: CGFloat(max(width, 1)), height: CGFloat(max(height, 1)))
        var info = RenderContext(
            vendor: glString(GLenum(GL_VENDOR)),
            renderer: glString(GLenum(GL_RENDERER)),
            version: glString(GLenum(GL_VERSION)),
            shadingLanguageVersion: glString(GLenum(GL_SHADING_LANGUAGE_VERSION)),
            size: size
        )
        info.displayScale = CGFloat(SDL_GetWindowDisplayScale(nil))
        Log.info("\(app.name) web shell starting")
        Log.info("GL_VENDOR   \(info.vendor)")
        Log.info("GL_RENDERER \(info.renderer)")
        Log.info("GL_VERSION  \(info.version)")
        Log.info("GL_SHADING_LANGUAGE_VERSION \(info.shadingLanguageVersion)")
        Log.info("drawable \(Int(size.width)) x \(Int(size.height)) px, display scale \(info.displayScale)")

        let renderer = GLESBackend.makeRenderer(info)
        renderer.rendererDidStart(info)
        renderer.drawableSizeDidChange(to: size)
        let metrics = windowMetrics()
        renderer.windowMetricsDidChange(metrics)
        self.metrics = metrics
        self.renderer = renderer
        running = true
    }

    /// The audio the game plays through: the page's Web Audio
    /// (`WebAudioBackend`) unless the game hands its own.
    public static func useAudio(_ backend: AudioBackend) {
        audio = backend
        GLESBackend.useAudio(backend)
    }

    // MARK: - The frame

    fileprivate static func frame() -> Bool {
        guard running, let renderer else { return false }
        Cooperative.drain()
        _ = ska_web_run_jobs()
        MainActorJobs.drain()
        guard running else { return stop() }
        guard active else { return true }

        let time = now
        let frame = Frame(
            time: time,
            delta: index == 0 ? 0 : max(0, time - previous),
            size: size,
            index: index,
            interval: index == 0 ? 0 : time - previous
        )
        guard renderer.shouldDraw(frame) else { return running }
        previous = time
        renderer.drawFrame(frame)
        index += 1

        // Saved data goes to the page's storage on the same beat as Android's,
        // when it changed.
        if time - lastSave >= 5 {
            save(always: false)
            lastSave = time
        }
        return running ? true : stop()
    }

    /// The game quit: what it saved is kept, and the page stops calling.
    private static func stop() -> Bool {
        save()
        renderer?.rendererWillStop()
        renderer = nil
        Log.info("web shell stopped after \(index) frames")
        return false
    }

    fileprivate static func resize(width: Int32, height: Int32) {
        guard let renderer else { return }
        let updated = CGSize(width: CGFloat(max(width, 1)), height: CGFloat(max(height, 1)))
        if updated != size {
            size = updated
            Log.info("drawable \(Int(size.width)) x \(Int(size.height)) px")
            renderer.drawableSizeDidChange(to: size)
        }
        let updatedMetrics = windowMetrics()
        if updatedMetrics != metrics {
            metrics = updatedMetrics
            renderer.windowMetricsDidChange(updatedMetrics)
        }
    }

    /// Hidden (another tab, a minimised window) or shown again: nothing
    /// plays or draws meanwhile, as on Apple when the app goes to the
    /// background.
    fileprivate static func setVisible(_ visible: Bool) {
        guard let renderer, visible != active else { return }
        active = visible
        if visible {
            previous = now
            audio.resume()
            UIApplication.shared.becomeActive()
            renderer.applicationStateDidChange(active: true)
        } else {
            audio.suspend()
            UIApplication.shared.resignActive()
            save()
            renderer.applicationStateDidChange(active: false)
        }
    }

    /// Writes the saved data, and tells the page to keep `/data`: only when
    /// the defaults changed, or `always`, as the page hides or the game quits,
    /// when files the game wrote itself under `/data` go too.
    fileprivate static func save(always: Bool = true) {
        if GameEnvironment.save() || always { ska_web_persist() }
    }

    // MARK: - The page

    private static func installSystemServices() {
        SystemServices.openURL = { url in
            withUTF8(url.absoluteString) { ska_web_open_url($0, $1) }
            return true
        }
        SystemServices.clipboard = (
            // A page reads the clipboard only from a paste the player makes,
            // which comes in as text.
            get: { nil },
            set: { text in withUTF8(text ?? "") { ska_web_set_clipboard($0, $1) } }
        )
        SystemShare.pasteboard = { text in withUTF8(text) { ska_web_set_clipboard($0, $1) } }
        SystemServices.keepAwake = { awake in ska_web_keep_awake(awake ? 1 : 0) }
        TextInput.show = { frame in
            // The page raises the keyboard (a phone's) over the field, in
            // points from the top left, and sends back what's typed.
            guard let frame else {
                ska_web_text_input(0, 0, 0, 0, 0)
                return
            }
            ska_web_text_input(1, Float(frame.minX), Float(frame.minY), Float(frame.width), Float(frame.height))
        }
    }

    /// The page's services, where it offers any (`SKA_WEB_SERVICES`, the
    /// names it answers, comma-separated): a store's purchases and
    /// achievements, which the game's managers reach through
    /// `PlatformChannel.page`. Its calls go out as they're made; its
    /// answers come back as events (`ska_web_services`).
    private static func installPageServices() {
        guard let listed = getenv("SKA_WEB_SERVICES") else { return }
        let services = Set(String(cString: listed).split(separator: ",").map(String.init).filter { !$0.isEmpty })
        guard !services.isEmpty else { return }
        PlatformChannel.page = PlatformChannel(services: services) { name, arguments in
            withUTF8(name) { name, nameLength in
                withUTF8(String(decoding: arguments, as: UTF8.self)) { ska_web_services_call(name, nameLength, $0, $1) }
            }
            return nil
        }
        // A consumable delivered is saved before the page fulfills it.
        PageBilling.saveNow = { MainActor.assumeIsolated { save() } }
        Log.info("page services: \(services.sorted().joined(separator: ", "))")
    }

    private static var now: TimeInterval { TimeInterval(SDL_GetTicksNS()) / 1_000_000_000 }

    /// A page has no safe area of its own (the host page lays the canvas out
    /// clear of a phone's), and is landscape when it's wider than tall.
    private static func windowMetrics() -> WindowMetrics {
        WindowMetrics(
            safeArea: (top: 0, left: 0, bottom: 0, right: 0),
            orientation: Int(size.width >= size.height ? SDL_ORIENTATION_LANDSCAPE.rawValue : SDL_ORIENTATION_PORTRAIT.rawValue),
            refreshRate: 60,
            displayScale: CGFloat(SDL_GetWindowDisplayScale(nil))
        )
    }

    private static func glString(_ name: GLenum) -> String {
        guard let bytes = glGetString(name) else { return "(null)" }
        return String(cString: UnsafeRawPointer(bytes).assumingMemoryBound(to: CChar.self))
    }

    private static func withUTF8(_ text: String, _ body: (UnsafePointer<CChar>, Int32) -> Void) {
        var text = text
        text.withUTF8 { bytes in
            bytes.withMemoryRebound(to: CChar.self) { chars in
                guard let base = chars.baseAddress else {
                    var empty: CChar = 0
                    body(&empty, 0)
                    return
                }
                body(base, Int32(chars.count))
            }
        }
    }
}

// MARK: - What the page calls

/// Runs one frame; 0 once the game has quit, when the page stops calling.
@_expose(wasm, "ska_web_frame")
@_cdecl("ska_web_frame")
public func skaWebFrame() -> Int32 {
    MainActor.assumeIsolated { Web.frame() ? 1 : 0 }
}

/// The canvas's size in pixels changed (a resize, a rotation, a zoom).
@_expose(wasm, "ska_web_resize")
@_cdecl("ska_web_resize")
public func skaWebResize(_ width: Int32, _ height: Int32) {
    MainActor.assumeIsolated { Web.resize(width: width, height: height) }
}

/// The page was hidden (0) or shown again (1).
@_expose(wasm, "ska_web_visibility")
@_cdecl("ska_web_visibility")
public func skaWebVisibility(_ visible: Int32) {
    MainActor.assumeIsolated { Web.setVisible(visible != 0) }
}

/// A pointer (a finger, the mouse's button, a pen): phase 0 began, 1 moved,
/// 2 ended, 3 cancelled; where, from 0 to 1 across the canvas from its top
/// left, as SDL's fingers are.
@_expose(wasm, "ska_web_pointer")
@_cdecl("ska_web_pointer")
public func skaWebPointer(_ phase: Int32, _ id: Int32, _ x: Float, _ y: Float) {
    MainActor.assumeIsolated {
        let phases: [TouchEvent.Phase] = [.began, .moved, .ended, .cancelled]
        guard phases.indices.contains(Int(phase)) else { return }
        Web.renderer?.receive(TouchEvent(
            phase: phases[Int(phase)],
            location: CGPoint(x: CGFloat(x), y: CGFloat(y)),
            finger: Int(id),
            time: TimeInterval(SDL_GetTicksNS()) / 1_000_000_000
        ))
    }
}

/// A key went down, by its USB HID usage, with UIKit's modifier bits.
@_expose(wasm, "ska_web_key")
@_cdecl("ska_web_key")
public func skaWebKey(_ usage: Int32, _ modifiers: Int32) {
    MainActor.assumeIsolated { _ = Web.renderer?.receive(.key(usage: Int(usage), modifiers: Int(modifiers))) }
}

/// Escape, or the browser's Back while the game holds the history: the
/// game's Back, as Android's back button is.
@_expose(wasm, "ska_web_back")
@_cdecl("ska_web_back")
public func skaWebBack() -> Int32 {
    MainActor.assumeIsolated { Web.renderer?.receive(.back) == true ? 1 : 0 }
}

/// Text typed or pasted while a text field takes typing: `length` bytes of
/// UTF-8 the page wrote at `bytes` (and frees).
@_expose(wasm, "ska_web_text")
@_cdecl("ska_web_text")
public func skaWebText(_ bytes: UnsafePointer<UInt8>?, _ length: Int32) {
    guard let bytes, length > 0 else { return }
    let text = String(decoding: UnsafeBufferPointer(start: bytes, count: Int(length)), as: UTF8.self)
    MainActor.assumeIsolated { _ = Web.renderer?.receive(.text(text)) }
}

/// A gamepad, from the page's Gamepad API in GameController's terms: kind 0
/// connected, 1 disconnected, 2 the d-pad (x, y), 3 the left stick (x, y,
/// up positive), 4 a button (`button`, 0 a, 1 b, 2 x, 3 y, 4 left shoulder,
/// 5 right shoulder, 6 menu; `x` 1 pressed).
@_expose(wasm, "ska_web_gamepad")
@_cdecl("ska_web_gamepad")
public func skaWebGamepad(_ kind: Int32, _ pad: Int32, _ button: Int32, _ x: Float, _ y: Float) {
    let id = UInt32(bitPattern: pad)
    let event: GamepadEvent
    switch kind {
    case 0: event = .connected(id: id)
    case 1: event = .disconnected(id: id)
    case 2: event = .dpad(id: id, x: x, y: y)
    case 3: event = .stick(id: id, x: x, y: y)
    case 4:
        let buttons: [GamepadEvent.Button] = [.a, .b, .x, .y, .leftShoulder, .rightShoulder, .menu]
        guard buttons.indices.contains(Int(button)) else { return }
        event = .button(id: id, buttons[Int(button)], pressed: x != 0)
    default:
        return
    }
    MainActor.assumeIsolated { _ = Web.renderer?.receive(.gamepad(event)) }
}

/// Memory for the page to write into the module's (text, a string GL
/// returns), freed with `ska_web_free`.
@_expose(wasm, "ska_web_malloc")
@_cdecl("ska_web_malloc")
public func skaWebMalloc(_ size: Int32) -> UnsafeMutableRawPointer? {
    malloc(Int(max(size, 1)))
}

@_expose(wasm, "ska_web_free")
@_cdecl("ska_web_free")
public func skaWebFree(_ pointer: UnsafeMutableRawPointer?) {
    free(pointer)
}

/// The page's services answered: `length` bytes of a JSON array of events,
/// each `{"service": …, "event": …, …}`, that the page wrote at `bytes`
/// (and frees). They reach the game's managers on its thread.
@_expose(wasm, "ska_web_services")
@_cdecl("ska_web_services")
public func skaWebServices(_ bytes: UnsafePointer<UInt8>?, _ length: Int32) {
    guard let bytes, length > 0 else { return }
    let batch = Data(bytes: bytes, count: Int(length))
    MainActor.assumeIsolated { PlatformChannel.page?.deliver(batch) }
}

/// The page is going away: what the game saved is written now.
@_expose(wasm, "ska_web_page_hide")
@_cdecl("ska_web_page_hide")
public func skaWebPageHide() {
    MainActor.assumeIsolated { Web.save() }
}
