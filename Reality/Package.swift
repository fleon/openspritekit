// swift-tools-version: 6.2
import PackageDescription

// RealityKit off Apple (Docs/RealityKit.md). Only a game that draws in 3D
// depends on this package; nothing a 2D game links does.
//
// As with the root package, a Mac builds the port itself, which is how it is
// tested and compared with Apple's; iPhone, iPad, Apple TV and the Mac app
// (Catalyst) build a passthrough to Apple's RealityKit.
let shimPlatforms: [Platform] = [.android, .linux, .macOS, .windows, .wasi]
let onShim = TargetDependencyCondition.when(platforms: shimPlatforms)
let shimDefine = SwiftSetting.define("SPRITEKIT_SHIM", .when(platforms: shimPlatforms))
let v5 = SwiftSetting.swiftLanguageMode(.v5)
let mainActor = SwiftSetting.defaultIsolation(MainActor.self)
let shim = Target.Dependency.product(name: "SpriteKitShim", package: "openspritekit")
let services = Target.Dependency.product(name: "PlatformServices", package: "openspritekit")

let package = Package(
    name: "OpenSpriteKitReality",
    products: [
        .library(name: "RealityKitShim", targets: ["RealityKitShim"]),
        .library(name: "RealityGLES", targets: ["RealityGLES"]),
        .library(name: "PlatformReality", targets: ["PlatformReality"]),
    ],
    dependencies: [
        .package(path: ".."),
    ],
    targets: [
        // Entities, components, meshes, materials, and the frame they make.
        // No GL.
        .target(
            name: "RealityKitShim",
            dependencies: [shim, services],
            path: "Sources/RealityKitShim",
            swiftSettings: [v5, shimDefine]
        ),
        // The GLES 3 calls: the platform's own, or on a Mac ANGLE's, looked
        // up at run time.
        .target(name: "CRealityGL", path: "Sources/CRealityGL"),
        // Every GL call the port makes: consumes a `RealityFrame`.
        .target(
            name: "RealityGLES",
            dependencies: ["RealityKitShim", "CRealityGL", shim],
            path: "Sources/RealityGLES",
            swiftSettings: [v5, shimDefine, mainActor]
        ),
        // What puts a `RealityRenderer`'s picture behind an `SKView`, by one
        // API on both sides: a Metal view of its own on Apple, `RealityGLES` in
        // the shell's context elsewhere. The one module here that is the
        // toolkit's, and here rather than in Platform/ because no 2D game has
        // a use for it.
        .target(
            name: "PlatformReality",
            dependencies: ["RealityKitShim", .target(name: "RealityGLES", condition: onShim), shim],
            path: "Sources/PlatformReality",
            swiftSettings: [v5, shimDefine, mainActor]
        ),
        // The port's half of `Scripts/parity.sh`, and its benchmark; Apple's
        // half is built by the script, against Apple's RealityKit.
        .executableTarget(
            name: "RealityParity",
            dependencies: ["RealityKitShim", "RealityGLES", "CRealityGL", shim],
            path: "Parity",
            exclude: ["Apple", "Copies", "Pictures", "Probes"],
            sources: ["Scenes", "Port"],
            swiftSettings: [v5, shimDefine],
            linkerSettings: [.linkedLibrary("GLESv3", .when(platforms: [.android])), .linkedLibrary("EGL", .when(platforms: [.android]))]
        ),
        .testTarget(
            name: "RealityKitShimTests",
            dependencies: ["RealityKitShim", "PlatformReality", "RealityParity", shim],
            path: "Tests/RealityKitShimTests",
            swiftSettings: [v5, shimDefine, mainActor]
        ),
    ]
)
