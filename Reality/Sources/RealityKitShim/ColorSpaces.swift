#if SPRITEKIT_SHIM
import Foundation
import SpriteKitShim

// Colours given in another space than sRGB's: linear light, which is what a
// game in 3D works in, and Display P3. Here and not in the 2D shim, whose
// spaces are only passed on.

/// A grey as sRGB has it: Apple takes one for Generic Gray's, whose gamma is 1.8.
func encoded(gray: CGFloat) -> CGFloat { encoded(pow(max(0, gray), 1.8)) }

/// A grey of a space as sRGB has it. The device's and Generic Gray's of gamma
/// 2.2 are taken for sRGB's own.
func encoded(gray: CGFloat, in space: String?) -> CGFloat { space == "kCGColorSpaceGenericGray" ? encoded(gray: gray) : gray }

private func encoded(_ light: Double) -> Double { light <= 0.0031308 ? light * 12.92 : 1.055 * pow(light, 1 / 2.4) - 0.055 }

/// The colour in sRGB, whose components go beyond 0 to 1 for what sRGB doesn't
/// reach. Nil for a space the port doesn't know.
func color(_ parts: [CGFloat], in space: String) -> SKColor? {
    let isExtended = space.contains("Extended"), isP3 = space.hasSuffix("DisplayP3"), isLinear = space.contains("Linear")
    guard parts.count >= 4, isP3 || space.hasSuffix("SRGB") else { return nil }
    func both(_ value: Double, _ curve: (Double) -> Double) -> Double { value < 0 ? -curve(-value) : curve(value) }
    let light = parts[..<3].map { part -> Double in
        let value = isExtended ? Double(part) : min(max(Double(part), 0), 1)
        return isLinear ? value : both(value) { $0 <= 0.04045 ? $0 / 12.92 : pow(($0 + 0.055) / 1.055, 2.4) }
    }
    let (r, g, b) = (light[0], light[1], light[2])
    let own = isP3 ? [1.22494 * r - 0.22494 * g, -0.0420569 * r + 1.0420569 * g, -0.0196376 * r - 0.0786361 * g + 1.0982735 * b] : light
    let encoded = own.map { both($0, encoded) }
    return SKColor(red: encoded[0], green: encoded[1], blue: encoded[2], alpha: parts[3])
}

#if !canImport(Darwin)
public extension CGColorSpace {
    static let linearSRGB = "kCGColorSpaceLinearSRGB"
    static let extendedLinearSRGB = "kCGColorSpaceExtendedLinearSRGB"
    static let displayP3 = "kCGColorSpaceDisplayP3"
    static let linearDisplayP3 = "kCGColorSpaceLinearDisplayP3"
    static let extendedLinearDisplayP3 = "kCGColorSpaceExtendedLinearDisplayP3"
}

public extension CGColor {
    convenience init(gray: CGFloat, alpha: CGFloat) { self.init(white: encoded(gray: gray), alpha: alpha) }

    /// As many components as the space has, and the alpha.
    convenience init?(colorSpace space: CGColorSpace, components: UnsafePointer<CGFloat>) {
        guard space.model == .rgb else {
            self.init(white: encoded(gray: components[0], in: space.name), alpha: components[1])
            return
        }
        guard let color = color((0..<4).map { components[$0] }, in: space.name ?? CGColorSpace.sRGB) else { return nil }
        self.init(red: color.red, green: color.green, blue: color.blue, alpha: color.alpha)
    }
}
#endif
#endif
