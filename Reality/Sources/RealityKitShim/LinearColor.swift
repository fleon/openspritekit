#if SPRITEKIT_SHIM
import Foundation
import SpriteKitShim

// Apple's renderer computes light in linear Display P3, and turns every
// colour it is given into that: a material's, a light's, the background.
extension SIMD4 where Scalar == Float {
    init(linear color: SKColor) {
        self.init(linearRed: Float(color.red), green: Float(color.green), blue: Float(color.blue), alpha: Float(color.alpha))
    }

    /// From sRGB's components, beyond 0 to 1 as well.
    private init(linearRed red: Float, green: Float, blue: Float, alpha: Float) {
        func decode(_ c: Float) -> Float {
            let size = abs(c)
            let light = size <= 0.04045 ? size / 12.92 : Float(pow(Double((size + 0.055) / 1.055), 2.4))
            return c < 0 ? -light : light
        }
        let r = decode(red), g = decode(green), b = decode(blue)
        self.init(
            0.822462 * r + 0.177538 * g,
            0.0331942 * r + 0.9668058 * g,
            0.0170826 * r + 0.0723974 * g + 0.91052 * b,
            alpha
        )
    }

    #if canImport(Darwin)
    /// On a Mac `CGColor` is Apple's own, whose space counts.
    init(linear color: CGColor) {
        let space = CGColorSpace(name: CGColorSpace.extendedSRGB)
        let parts = space.flatMap { color.converted(to: $0, intent: .relativeColorimetric, options: nil) }?.components ?? [0, 0, 0, 1]
        self.init(linearRed: Float(parts[0]), green: Float(parts[1]), blue: Float(parts[2]), alpha: Float(parts[3]))
    }
    #endif
}
#endif
