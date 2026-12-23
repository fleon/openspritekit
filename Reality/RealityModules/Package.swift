// swift-tools-version: 6.2
import PackageDescription

// `import RealityKit` off Apple, as `Modules/` is for the 2D modules' names,
// and a package of its own for the same reasons: a Mac has the real one. Only
// a game that draws in 3D depends on it.
let shimDefine = SwiftSetting.define("SPRITEKIT_SHIM")
let v5 = SwiftSetting.swiftLanguageMode(.v5)

let package = Package(
    name: "OpenSpriteKitRealityModules",
    products: [
        .library(name: "RealityKit", targets: ["RealityKit"]),
    ],
    dependencies: [
        .package(path: ".."),
        .package(path: "../../Modules"),
    ],
    targets: [
        .target(
            name: "RealityKit",
            dependencies: [.product(name: "RealityKitShim", package: "Reality")],
            path: "Sources/RealityKit",
            swiftSettings: [v5, shimDefine]
        ),
        // A compile-only check, built by Scripts/check-android.sh: a game's
        // file, as it is written for Apple.
        .target(
            name: "GameRealityKit",
            dependencies: [
                "RealityKit",
                .product(name: "Metal", package: "Modules"),
                .product(name: "simd", package: "Modules"),
                .product(name: "UIKit", package: "Modules"),
            ],
            path: "Checks/GameRealityKit",
            swiftSettings: [v5]
        ),
    ]
)
