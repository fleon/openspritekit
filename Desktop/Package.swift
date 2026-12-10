// swift-tools-version: 6.2
import PackageDescription

// The desktop shell: the runtime on Windows (and, later, the other desktops),
// through SDL3 and ANGLE (GLES 3 over Direct3D). The renderer is the
// Android shell's own (`ShellRenderer`, from ../Shell); what's here is the
// window, the context and the frame loop that Android's `AndroidShell` is
// for a phone.
//
// Built on Windows with vcpkg's SDL3, ANGLE and zlib and the text stack's
// FreeType and HarfBuzz (`Vendor/build.sh windows`):
//
//   swift build --package-path Desktop -Xcc -I<vcpkg>/include -Xlinker -L<vcpkg>/lib
//
// `.github/workflows/desktop.yml` builds it and runs `DesktopDemo`, which
// draws a scene and saves its frame as a PNG.
let shimDefine = SwiftSetting.define("SPRITEKIT_SHIM")
let v5 = SwiftSetting.swiftLanguageMode(.v5)
let mainActor = SwiftSetting.defaultIsolation(MainActor.self)

let package = Package(
    name: "SpriteKitDesktop",
    products: [
        .library(name: "DesktopShell", targets: ["DesktopShell"]),
        .executable(name: "DesktopDemo", targets: ["DesktopDemo"]),
    ],
    dependencies: [
        .package(path: ".."),
        .package(path: "../Shell"),
    ],
    targets: [
        .target(
            name: "DesktopShell",
            dependencies: [
                .product(name: "ShellRenderer", package: "Shell"),
                .product(name: "ShellAudio", package: "Shell"),
                .product(name: "SpriteKitShim", package: "openspritekit"),
                .product(name: "PlatformShim", package: "openspritekit"),
                .product(name: "PlatformServices", package: "openspritekit"),
            ],
            path: "Sources/DesktopShell",
            swiftSettings: [v5, shimDefine, mainActor]
        ),
        // A scene with no game behind it, drawn through the desktop shell:
        // shapes, a crop, a label and an action, saved as a PNG with
        // `-Capture <file>`. `-DecodeCheck <file>` decodes a music file
        // through the shell's decoder instead (`Fixtures/tone.m4a`).
        .executableTarget(
            name: "DesktopDemo",
            dependencies: [
                "DesktopShell",
                .product(name: "ShellDemo", package: "Shell"),
                .product(name: "ShellRenderer", package: "Shell"),
                .product(name: "ShellAudio", package: "Shell"),
                .product(name: "SpriteKitShim", package: "openspritekit"),
                .product(name: "PlatformServices", package: "openspritekit"),
            ],
            path: "Sources/DesktopDemo",
            swiftSettings: [v5, shimDefine, mainActor]
        ),
    ]
)
