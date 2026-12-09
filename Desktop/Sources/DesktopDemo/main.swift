import DesktopShell
import Foundation
import SpriteKitShim

// The demo's fonts are staged beside the executable in `fonts/`.
exit(Desktop.start(
    app: AppIdentity(name: "SpriteKit Desktop", bundleIdentifier: "com.example.spritekitdesktop", key: "spritekitdesktop"),
    fonts: ["Montserrat"],
    game: DemoController.self
))
