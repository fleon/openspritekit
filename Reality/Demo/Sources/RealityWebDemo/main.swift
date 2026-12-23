#if os(WASI)
import RealityDemo
import ShellDemo
import SpriteKitShim
import WebShell

RealityDemo.install(subtitle: "RealityKit and SpriteKit, as WebAssembly drawing through WebGL 2") { Web.quit() }

Web.start(
    app: AppIdentity(name: "Reality Web", bundleIdentifier: "com.example.realityweb", key: "realityweb"),
    fonts: ["Montserrat"],
    game: DemoController.self
)
#endif
