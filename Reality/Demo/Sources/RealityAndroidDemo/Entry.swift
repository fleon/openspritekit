#if os(Android)
import AndroidShell
import RealityDemo
import ShellDemo
import SpriteKitShim

@_cdecl("SDL_main")
nonisolated public func SDL_main(_ argc: Int32, _ argv: UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>?) -> Int32 {
    MainActor.assumeIsolated { RealityDemo.install(subtitle: "RealityKit and SpriteKit, through GLES 3") {} }
    return Shell.start(
        argc: argc, argv: argv,
        app: AppIdentity(name: "Reality Demo", bundleIdentifier: "com.example.realitydemo", key: "realitydemo"),
        fonts: ["Montserrat"],
        game: DemoController.self
    )
}
#endif
