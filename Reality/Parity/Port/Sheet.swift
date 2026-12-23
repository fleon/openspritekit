#if os(macOS)
import CoreGraphics
import Foundation
import ImageIO

extension Picture {
    /// Apple's picture, the port's, and the difference ten times over.
    static func sheet(apple: Picture, port: Picture) -> CGImage? {
        let scale = 3, gap = 6
        let width = (apple.width * 3) * scale + gap * 2, height = apple.height * scale
        var bytes = [UInt8](repeating: 255, count: width * height * 4)
        func encode(_ v: Float) -> UInt8 {
            let v = min(max(v, 0), 1)
            return UInt8(((v <= 0.0031308 ? v * 12.92 : 1.055 * pow(v, 1 / 2.4) - 0.055) * 255).rounded())
        }
        for y in 0..<height {
            for x in 0..<width {
                let panel = x / (apple.width * scale + gap), inside = (x - panel * (apple.width * scale + gap)) / scale
                guard inside < apple.width else { continue }
                let a = apple[inside, y / scale], p = port[inside, y / scale]
                for channel in 0..<3 {
                    let value = panel == 0 ? a[channel] : panel == 1 ? p[channel] : abs(a[channel] - p[channel]) * 10
                    bytes[(y * width + x) * 4 + channel] = encode(value)
                }
            }
        }
        guard let space = CGColorSpace(name: CGColorSpace.displayP3), let provider = CGDataProvider(data: Data(bytes) as CFData) else { return nil }
        return CGImage(
            width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4, space: space,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue), provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent
        )
    }
}

func writePNG(_ image: CGImage, to url: URL) {
    guard let file = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil) else { return }
    CGImageDestinationAddImage(file, image, nil)
    CGImageDestinationFinalize(file)
}
#endif
