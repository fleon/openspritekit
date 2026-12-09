import CAndroidShell
import Foundation
import GLESBackend
import PlatformServices
import ShellCore
import SpriteKitShim

/// The desktop shell: an SDL3 window with a GLES 3 context (ANGLE's, over
/// Direct3D, on Windows), the frame loop, and the mouse and keyboard as the
/// game's touches and keys. The renderer is the Android shell's
/// (`GLESBackend`), unchanged.
///
/// A game's `main` calls `start`:
///
///     Desktop.start(app: AppIdentity(name: "My Game", bundleIdentifier: "com.example.mygame", key: "mygame"),
///                   fonts: ["MyFont-Regular"],
///                   game: MyGameController.self)
///
/// It reads its art and fonts from the folders beside the executable, laid
/// out as the APK's assets are (`fonts/`, the asset index and its pages).
public enum Desktop {
    /// Ends the frame loop after the frame in hand.
    public static func quit() { running = false }

    private static var running = true

    /// The window's size, in points, when it opens (`-WindowSize 1280x800`).
    public static var windowSize = (width: 1280, height: 800)

    @discardableResult
    public static func start(
        app: AppIdentity,
        fonts: [String],
        game: any GameHost.Type,
        configure: (@MainActor () -> Void)? = nil
    ) -> Int32 {
        AppIdentity.current = app
        // The art, fonts and strings are read relative to the working
        // directory, as the APK's are relative to its assets.
        if let base = SDL_GetBasePath() {
            FileManager.default.changeCurrentDirectoryPath(String(cString: base))
        }
        // `main` runs on the process's first thread, Foundation's main
        // thread already; this only records it.
        _ = MainThread.claim()
        let executor = MainActorJobs.executorReference
        if ska_set_main_executor(executor.identity, UInt(executor.implementation)) == 0 || !MainActorJobs.isInstalled {
            Log.warning("main actor: the runtime's executor hook isn't there; jobs go through the main queue")
        }
        ShellArguments.install(argc: CommandLine.argc, argv: CommandLine.unsafeArgv)
        if let size = ShellArguments.value(after: "-WindowSize")?.split(separator: "x").compactMap({ Int($0) }), size.count == 2 {
            windowSize = (size[0], size[1])
        }
        AssetBundle.fontFiles = fonts
        GLESBackend.game = game
        GLESBackend.configureGame = configure
        GLESBackend.prepare()
        return run()
    }

    private static func run() -> Int32 {
        Log.info("\(AppIdentity.current.name) desktop shell starting (SDL \(SDL_MAJOR_VERSION).\(SDL_MINOR_VERSION).\(SDL_MICRO_VERSION))")
        let ownsMainQueue = ska_owns_main_queue()
        if !ownsMainQueue { Log.warning("libdispatch's main queue isn't this thread's: DispatchQueue.main won't run") }
        MediaTime.source = { TimeInterval(SDL_GetTicksNS()) / 1_000_000_000 }

        SDL_SetMainReady()
        // GLES through EGL (ANGLE's libEGL and libGLESv2, beside the
        // executable), not the driver's desktop GL.
        SDL_SetHint(SDL_HINT_OPENGL_ES_DRIVER, "1")
        // A click is a touch, as the game expects; no mouse events made
        // from touches on a touch screen, which would come twice.
        SDL_SetHint(SDL_HINT_MOUSE_TOUCH_EVENTS, "1")
        SDL_SetHint(SDL_HINT_TOUCH_MOUSE_EVENTS, "0")
        guard SDL_Init(SKA_DESKTOP_INIT_FLAGS) else {
            Log.error("SDL_Init failed: \(sdlError)")
            return 1
        }
        defer { SDL_Quit() }

        SDL_GL_SetAttribute(SDL_GL_CONTEXT_MAJOR_VERSION, 3)
        SDL_GL_SetAttribute(SDL_GL_CONTEXT_MINOR_VERSION, 0)
        SDL_GL_SetAttribute(SDL_GL_CONTEXT_PROFILE_MASK, Int32(SDL_GL_CONTEXT_PROFILE_ES))
        SDL_GL_SetAttribute(SDL_GL_DEPTH_SIZE, 0)
        SDL_GL_SetAttribute(SDL_GL_STENCIL_SIZE, 8)

        let flags = ShellArguments.has("-Hidden") ? SKA_DESKTOP_WINDOW_FLAGS | SKA_DESKTOP_HIDDEN : SKA_DESKTOP_WINDOW_FLAGS
        guard let window = SDL_CreateWindow(AppIdentity.current.name, Int32(windowSize.width), Int32(windowSize.height), flags) else {
            Log.error("SDL_CreateWindow failed: \(sdlError)")
            return 1
        }
        defer { SDL_DestroyWindow(window) }
        guard let context = SDL_GL_CreateContext(window) else {
            Log.error("SDL_GL_CreateContext failed: \(sdlError)")
            return 1
        }
        defer { SDL_GL_DestroyContext(context) }
        guard SDL_GL_MakeCurrent(window, context) else {
            Log.error("SDL_GL_MakeCurrent failed: \(sdlError)")
            return 1
        }
        SDL_GL_SetSwapInterval(1)

        var size = drawableSize(of: window)
        var info = RenderContext(
            vendor: glString(GLenum(GL_VENDOR)),
            renderer: glString(GLenum(GL_RENDERER)),
            version: glString(GLenum(GL_VERSION)),
            shadingLanguageVersion: glString(GLenum(GL_SHADING_LANGUAGE_VERSION)),
            size: size
        )
        info.displayScale = CGFloat(SDL_GetWindowDisplayScale(window))
        Log.info("GL_VENDOR   \(info.vendor)")
        Log.info("GL_RENDERER \(info.renderer)")
        Log.info("GL_VERSION  \(info.version)")
        Log.info("GL_SHADING_LANGUAGE_VERSION \(info.shadingLanguageVersion)")
        Log.info("drawable \(Int(size.width)) x \(Int(size.height)) px, display scale \(info.displayScale)")

        let renderer = GLESBackend.makeRenderer(info)
        renderer.rendererDidStart(info)
        renderer.drawableSizeDidChange(to: size)
        var metrics = windowMetrics(of: window)
        renderer.windowMetricsDidChange(metrics)
        defer { renderer.rendererWillStop() }

        var index: UInt64 = 0
        var previous = now
        var previousStart = previous
        var lastReport = previous
        // `-QuitAfter <seconds>`: a run that ends by itself (CI).
        let quitAfter = ShellArguments.value(after: "-QuitAfter").flatMap(Double.init)
        running = true

        while running {
            if ownsMainQueue { ska_drain_main_queue() }

            var event = SDL_Event()
            while SDL_PollEvent(&event) {
                // SDL's event types are a C enum, `Int32` under MSVC.
                switch SDL_EventType(rawValue: SDL_EventType.RawValue(truncatingIfNeeded: event.type)) {
                case SDL_EVENT_QUIT, SDL_EVENT_TERMINATING:
                    Log.info("shutting down")
                    running = false
                case SDL_EVENT_KEY_DOWN:
                    let key = event.key
                    // Escape is the game's Back, as Android's back button is.
                    if key.scancode == SDL_SCANCODE_ESCAPE {
                        _ = renderer.receive(.back)
                    } else if !key.repeat {
                        // SDL's scancodes are HID usages, as UIKit's are.
                        _ = renderer.receive(.key(usage: Int(key.scancode.rawValue), modifiers: modifierFlags(key.mod)))
                    }
                case SDL_EVENT_TEXT_INPUT:
                    if let text = event.text.text { _ = renderer.receive(.text(String(cString: text))) }
                case SDL_EVENT_FINGER_DOWN,
                     SDL_EVENT_FINGER_MOTION,
                     SDL_EVENT_FINGER_UP,
                     SDL_EVENT_FINGER_CANCELED:
                    renderer.receive(touchEvent(event.tfinger))
                case SDL_EVENT_WINDOW_PIXEL_SIZE_CHANGED,
                     SDL_EVENT_WINDOW_DISPLAY_CHANGED,
                     SDL_EVENT_WINDOW_DISPLAY_SCALE_CHANGED:
                    let updated = drawableSize(of: window)
                    if updated != size {
                        size = updated
                        Log.info("drawable \(Int(size.width)) x \(Int(size.height)) px")
                        renderer.drawableSizeDidChange(to: size)
                    }
                    let updatedMetrics = windowMetrics(of: window)
                    if updatedMetrics != metrics {
                        metrics = updatedMetrics
                        renderer.windowMetricsDidChange(metrics)
                    }
                case SDL_EVENT_WINDOW_MINIMIZED:
                    renderer.applicationStateDidChange(active: false)
                case SDL_EVENT_WINDOW_RESTORED:
                    renderer.applicationStateDidChange(active: true)
                default:
                    break
                }
            }

            MainActorJobs.drain()

            let time = now
            let frame = Frame(
                time: time,
                delta: index == 0 ? 0 : max(0, time - previous),
                size: size,
                index: index,
                interval: index == 0 ? 0 : time - previousStart
            )
            guard renderer.shouldDraw(frame) else {
                SDL_Delay(2)
                continue
            }
            previous = time
            previousStart = time
            renderer.drawFrame(frame)
            SDL_GL_SwapWindow(window)
            index += 1

            if time - lastReport >= 5 {
                Log.info("\(index) frames, \(String(format: "%.1f", Double(index) / time)) fps average")
                lastReport = time
            }
            if let quitAfter, time >= quitAfter {
                Log.info("quitting after \(quitAfter) s, as asked")
                running = false
            }
        }
        Log.info("desktop shell stopped after \(index) frames")
        return 0
    }

    // MARK: - Odds and ends

    private static var now: TimeInterval { TimeInterval(SDL_GetTicksNS()) / 1_000_000_000 }

    private static var sdlError: String { String(cString: SDL_GetError()) }

    private static func drawableSize(of window: OpaquePointer) -> CGSize {
        var w: Int32 = 0, h: Int32 = 0
        SDL_GetWindowSizeInPixels(window, &w, &h)
        return CGSize(width: CGFloat(w), height: CGFloat(h))
    }

    /// A desktop window has no safe area to keep clear and is always
    /// landscape as far as the game is concerned.
    private static func windowMetrics(of window: OpaquePointer) -> WindowMetrics {
        let display = SDL_GetDisplayForWindow(window)
        let refresh = SDL_GetCurrentDisplayMode(display).map { Int($0.pointee.refresh_rate.rounded()) } ?? 60
        return WindowMetrics(
            safeArea: (top: 0, left: 0, bottom: 0, right: 0),
            orientation: Int(SDL_ORIENTATION_LANDSCAPE.rawValue),
            refreshRate: max(refresh, 1),
            displayScale: CGFloat(SDL_GetWindowDisplayScale(window))
        )
    }

    private static func modifierFlags(_ mod: SDL_Keymod) -> Int {
        var flags = 0
        if mod & SDL_Keymod(SDL_KMOD_CAPS) != 0 { flags |= 1 << 16 }
        if mod & SDL_Keymod(SDL_KMOD_SHIFT) != 0 { flags |= 1 << 17 }
        if mod & SDL_Keymod(SDL_KMOD_CTRL) != 0 { flags |= 1 << 18 }
        if mod & SDL_Keymod(SDL_KMOD_ALT) != 0 { flags |= 1 << 19 }
        if mod & SDL_Keymod(SDL_KMOD_GUI) != 0 { flags |= 1 << 20 }
        return flags
    }

    private static func glString(_ name: GLenum) -> String {
        guard let bytes = glGetString(name) else { return "(null)" }
        return String(cString: UnsafeRawPointer(bytes).assumingMemoryBound(to: CChar.self))
    }

    private static func touchEvent(_ finger: SDL_TouchFingerEvent) -> TouchEvent {
        let phase: TouchEvent.Phase
        switch finger.type {
        case SDL_EVENT_FINGER_DOWN: phase = .began
        case SDL_EVENT_FINGER_MOTION: phase = .moved
        case SDL_EVENT_FINGER_UP: phase = .ended
        default: phase = .cancelled
        }
        return TouchEvent(
            phase: phase,
            location: CGPoint(x: CGFloat(finger.x), y: CGFloat(finger.y)),
            finger: Int(truncatingIfNeeded: finger.fingerID),
            time: TimeInterval(finger.timestamp) / 1_000_000_000
        )
    }
}
