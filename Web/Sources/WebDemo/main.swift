import ShellDemo
import SpriteKitShim
import WebShell

DemoController.title = "SpriteKit on the web"
DemoController.subtitle = "The Android runtime's renderer, as WebAssembly drawing through WebGL 2"
DemoController.quit = { Web.quit() }

// The demo's fonts are in the page's files under `fonts/`.
Web.start(
    app: AppIdentity(name: "SpriteKit Web", bundleIdentifier: "com.example.spritekitweb", key: "spritekitweb"),
    fonts: ["Montserrat"],
    game: DemoController.self
)
