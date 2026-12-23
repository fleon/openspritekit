#if os(Windows)
import DesktopShell
import Foundation
import RealityDemo
import ShellDemo
import SpriteKitShim

RealityDemo.install(subtitle: "RealityKit and SpriteKit, through SDL3 and ANGLE") { Desktop.quit() }

// The demo's fonts are staged beside the executable in `fonts/`.
exit(Desktop.start(
    app: AppIdentity(name: "Reality Desktop", bundleIdentifier: "com.example.realitydesktop", key: "realitydesktop"),
    fonts: ["Montserrat"],
    game: DemoController.self
))
#endif
