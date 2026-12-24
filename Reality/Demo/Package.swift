// swift-tools-version: 6.2
import PackageDescription

// A SpriteKit scene over a RealityKit one, in each shell: the port drawing in
// the 2D renderer's own context. Not for a Mac, whose shells there are none of
// (`Scripts/parity.sh` is what draws there).
//
//   Reality/Scripts/demo-files.sh /tmp/files                               # its font and shaders
//   Web/Scripts/build.sh --package-path Reality/Demo --product RealityWebDemo --files /tmp/files
//   swift build --package-path Reality/Demo --product RealityDesktopDemo   # Windows, as Desktop/ is built
//   Reality/Scripts/demo-android.sh                                        # an APK
let shimDefine = SwiftSetting.define("SPRITEKIT_SHIM")
let v5 = SwiftSetting.swiftLanguageMode(.v5)
let mainActor = SwiftSetting.defaultIsolation(MainActor.self)
let shim = Target.Dependency.product(name: "SpriteKitShim", package: "openspritekit")

let package = Package(
    name: "RealityDemo",
    products: [
        .executable(name: "RealityWebDemo", targets: ["RealityWebDemo"]),
        .executable(name: "RealityDesktopDemo", targets: ["RealityDesktopDemo"]),
        // What the APK loads, by the name it loads it by.
        .library(name: "AndroidShell", type: .dynamic, targets: ["RealityAndroidDemo"]),
    ],
    dependencies: [
        .package(path: "../.."),
        .package(path: ".."),
        .package(path: "../../Shell"),
        .package(path: "../../Web"),
        .package(path: "../../Desktop"),
    ],
    targets: [
        .target(
            name: "RealityDemo",
            dependencies: [
                shim,
                .product(name: "RealityKitShim", package: "Reality"),
                .product(name: "RealityGLES", package: "Reality"),
                .product(name: "ShellDemo", package: "Shell"),
            ],
            path: "Sources/RealityDemo",
            swiftSettings: [v5, shimDefine, mainActor]
        ),
        .executableTarget(
            name: "RealityWebDemo",
            dependencies: ["RealityDemo", shim, .product(name: "ShellDemo", package: "Shell"), .product(name: "WebShell", package: "Web", condition: .when(platforms: [.wasi]))],
            path: "Sources/RealityWebDemo",
            swiftSettings: [v5, shimDefine, mainActor]
        ),
        .executableTarget(
            name: "RealityDesktopDemo",
            dependencies: ["RealityDemo", shim, .product(name: "ShellDemo", package: "Shell"), .product(name: "DesktopShell", package: "Desktop", condition: .when(platforms: [.windows]))],
            path: "Sources/RealityDesktopDemo",
            swiftSettings: [v5, shimDefine, mainActor]
        ),
        .target(
            name: "RealityAndroidDemo",
            dependencies: ["RealityDemo", shim, .product(name: "ShellDemo", package: "Shell"), .product(name: "AndroidShellKit", package: "Shell", condition: .when(platforms: [.android]))],
            path: "Sources/RealityAndroidDemo",
            swiftSettings: [v5, shimDefine, mainActor]
        ),
    ]
)
