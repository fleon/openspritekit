import DesktopShell
import Foundation
import ShellDemo
import SpriteKitShim

let arguments = CommandLine.arguments
if let flag = arguments.firstIndex(of: "-DecodeCheck"), flag + 1 < arguments.count {
    exit(DecodeCheck.run(arguments[flag + 1]))
}

DemoController.title = "SpriteKit on Windows"
DemoController.subtitle = "The Android runtime's renderer, through SDL3 and ANGLE; music through Media Foundation"
DemoController.quit = { Desktop.quit() }

// The demo's fonts are staged beside the executable in `fonts/`.
exit(Desktop.start(
    app: AppIdentity(name: "SpriteKit Desktop", bundleIdentifier: "com.example.spritekitdesktop", key: "spritekitdesktop"),
    fonts: ["Montserrat"],
    game: DemoController.self
))
