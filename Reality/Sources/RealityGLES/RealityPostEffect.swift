#if SPRITEKIT_SHIM
import RealityKitShim

/// The game's own way from what `RealityRenderer` drew to the screen, such as
/// its own tone mapping, where Apple's is turned off: a GLSL function that is
/// run for each of the screen's pixels (`Docs/RealityKit.md`, "A post effect
/// of the game's").
public struct RealityPostEffect {
    /// Read with `post_value(0)` to `post_value(3)`. More are ignored.
    public var values: [SIMD4<Float>]
    let function: SurfaceFunction

    public init(named name: String, in library: any MTLLibrary, values: [SIMD4<Float>] = []) throws {
        guard let function = SurfaceFunction.named(name, in: library) else { throw MTLLibraryError("there is no shader named \(name)") }
        self.function = function
        self.values = values
    }

    static let valueCount = 4
}
#endif
