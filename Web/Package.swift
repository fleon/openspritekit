// swift-tools-version: 6.2
import PackageDescription

// The web shell: the runtime in a browser, as WebAssembly drawing through
// WebGL 2. The renderer is the Android shell's own (`ShellRenderer`, from
// ../Shell), whose GLES 3 calls are WebGL 2's, made by the page
// (`Host/src/webgl.ts`); what's here is the frame loop the page drives and
// its way in for input, as `Desktop/` is SDL's window and loop.
//
// Built with the Swift SDK for WebAssembly (wasm32-unknown-wasip1) and the
// wasm build of the text stack, zlib and the headers (`Vendor/build.sh
// wasm`), as a WASI reactor the page calls into:
//
//   Web/Scripts/build.sh
//
// `.github/workflows/web.yml` builds it and has a headless Chrome load
// `WebDemo` and save the frame it draws as a PNG.
let shimDefine = SwiftSetting.define("SPRITEKIT_SHIM")
let v5 = SwiftSetting.swiftLanguageMode(.v5)
let mainActor = SwiftSetting.defaultIsolation(MainActor.self)

let package = Package(
    name: "SpriteKitWeb",
    products: [
        .library(name: "WebShell", targets: ["WebShell"]),
        // `import Dispatch`, for a game whose files say it (`Sources/Dispatch`).
        .library(name: "Dispatch", targets: ["Dispatch"]),
        .executable(name: "WebDemo", targets: ["WebDemo"]),
    ],
    dependencies: [
        .package(path: ".."),
        .package(path: "../Shell"),
    ],
    targets: [
        .target(
            name: "WebShell",
            dependencies: [
                .product(name: "ShellRenderer", package: "Shell"),
                .product(name: "SpriteKitShim", package: "openspritekit"),
                .product(name: "PlatformShim", package: "openspritekit"),
                .product(name: "PlatformServices", package: "openspritekit"),
            ],
            path: "Sources/WebShell",
            swiftSettings: [v5, shimDefine, mainActor],
            // FreeType's rasteriser recovers with setjmp (Vendor/build.sh).
            linkerSettings: [.linkedLibrary("setjmp")]
        ),
        .target(
            name: "Dispatch",
            dependencies: [.product(name: "WASIDispatch", package: "openspritekit")],
            path: "Sources/Dispatch",
            swiftSettings: [v5]
        ),
        // The desktop's demo scene (`ShellDemo`) in a browser: the page
        // saves its frame with `?args=-Capture,/tmp/frame.png`.
        .executableTarget(
            name: "WebDemo",
            dependencies: [
                "WebShell",
                .product(name: "ShellDemo", package: "Shell"),
                .product(name: "SpriteKitShim", package: "openspritekit"),
            ],
            path: "Sources/WebDemo",
            swiftSettings: [v5, shimDefine, mainActor]
        ),
    ]
)
