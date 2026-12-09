import DesktopShell
import Foundation
import SpriteKitShim

let arguments = CommandLine.arguments
if let flag = arguments.firstIndex(of: "-DecodeCheck"), flag + 1 < arguments.count {
    exit(DecodeCheck.run(arguments[flag + 1]))
}

// The demo's fonts are staged beside the executable in `fonts/`.
exit(Desktop.start(
    app: AppIdentity(name: "SpriteKit Desktop", bundleIdentifier: "com.example.spritekitdesktop", key: "spritekitdesktop"),
    fonts: ["Montserrat"],
    game: DemoController.self
))
