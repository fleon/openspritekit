#if canImport(CoreGraphics)
import CoreGraphics
import Foundation
@testable import RealityKitShim
import Testing

/// A colour in each space the port knows is the one CoreGraphics makes of it.
struct ColorSpaceTests {
    @Test(arguments: [CGColorSpace.sRGB, CGColorSpace.extendedSRGB, CGColorSpace.linearSRGB, CGColorSpace.extendedLinearSRGB, CGColorSpace.displayP3, CGColorSpace.linearDisplayP3, CGColorSpace.extendedLinearDisplayP3] as [CFString])
    func matchesCoreGraphics(_ name: CFString) throws {
        let space = try #require(CGColorSpace(name: name)), srgb = try #require(CGColorSpace(name: CGColorSpace.extendedSRGB))
        for parts in [[0.2, 0.5, 0.9, 0.7], [1.5, -0.2, 0.5, 1], [0.002, 0, 1, 0]] as [[CGFloat]] {
            let apple = try #require(CGColor(colorSpace: space, components: parts)?.converted(to: srgb, intent: .relativeColorimetric, options: nil)?.components)
            let ours = try #require(color(parts, in: name as String))
            for (a, b) in zip(apple, [ours.red, ours.green, ours.blue, ours.alpha]) { #expect(abs(a - b) < 0.0005, "\(name) \(parts): \(apple)") }
        }
    }

    @Test func greys() throws {
        let srgb = try #require(CGColorSpace(name: CGColorSpace.extendedSRGB))
        for gray in [0, 0.05, 0.5, 1] as [CGFloat] {
            let apple = try #require(CGColor(gray: gray, alpha: 1).converted(to: srgb, intent: .relativeColorimetric, options: nil)?.components)
            #expect(abs(apple[0] - encoded(gray: gray)) < 0.001, "\(gray): \(apple)")
            for (space, name) in [(CGColorSpaceCreateDeviceGray(), nil), (try #require(CGColorSpace(name: CGColorSpace.genericGrayGamma2_2)), CGColorSpace.genericGrayGamma2_2 as String)] {
                let apple = try #require(CGColor(colorSpace: space, components: [gray, 1])?.converted(to: srgb, intent: .relativeColorimetric, options: nil)?.components)
                #expect(abs(apple[0] - encoded(gray: gray, in: name)) < 0.001, "\(name ?? "device") \(gray): \(apple)")
            }
        }
    }
}
#endif
