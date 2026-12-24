#if SPRITEKIT_SHIM
import Foundation
import PlatformServices
import SpriteKitShim

/// The texture under a `LowLevelTexture`: its texels, in memory, which the
/// renderer sends to the GPU when a level's version has moved on from the one
/// it holds. They are kept, for a context that is lost takes its textures with
/// it, which a game on Metal never has to think of.
public final class TextureStorage: MTLTexture, @unchecked Sendable {
    /// One level of a texture: itself, or one of its ever smaller copies.
    package struct Level {
        package var width: Int
        package var height: Int
        package var bytes: [UInt8]
        package var version: UInt64 = 1
    }

    public let width: Int
    public let height: Int
    /// 6 for a cube, whose levels come a face after another.
    package let faces: Int
    public let pixelFormat: MTLPixelFormat
    public let usage: MTLTextureUsage
    package let format: TexelFormat
    /// Where each of its channels is read from. Nil for its own.
    package let swizzle: MTLTextureSwizzleChannels?
    /// What the renderer keeps for it.
    package var backing: AnyObject?
    private let state: Locked<[Level]>

    init(width: Int, height: Int, faces: Int = 1, levels: Int, format: TexelFormat, pixelFormat: MTLPixelFormat, usage: MTLTextureUsage, swizzle: MTLTextureSwizzleChannels?) {
        self.width = width
        self.height = height
        self.faces = faces
        self.format = format
        self.pixelFormat = pixelFormat
        self.usage = usage
        self.swizzle = swizzle
        state = Locked((0..<levels * faces).map { index in
            let level = index % levels, width = max(1, width >> level), height = max(1, height >> level)
            return Level(width: width, height: height, bytes: [UInt8](repeating: 0, count: width * height * format.size))
        })
        mipmapLevelCount = levels
    }

    public let mipmapLevelCount: Int

    /// As they now are.
    package var levels: [Level] { state.withLock { $0 } }

    /// Goes up with every change.
    package var version: UInt64 { state.withLock { $0.reduce(0) { $0 + $1.version } } }

    func holds(_ origin: MTLOrigin, _ size: MTLSize, level: Int) -> Bool {
        guard level >= 0, level < mipmapLevelCount, origin.x >= 0, origin.y >= 0 else { return false }
        return origin.x + size.width <= max(1, width >> level) && origin.y + size.height <= max(1, height >> level)
    }

    /// `size`, at `origin`, being inside the level.
    func write(_ source: UnsafeRawPointer, bytesPerRow: Int, _ size: MTLSize, at origin: MTLOrigin, face: Int = 0, level: Int) {
        let texel = format.size, level = face * mipmapLevelCount + level
        state.withLock { levels in
            let across = levels[level].width * texel
            levels[level].bytes.withUnsafeMutableBytes { bytes in
                guard let base = bytes.baseAddress else { return }
                for row in 0..<size.height {
                    base.advanced(by: (origin.y + row) * across + origin.x * texel).copyMemory(from: source.advanced(by: row * bytesPerRow), byteCount: size.width * texel)
                }
            }
            levels[level].version += 1
        }
    }

    /// Its first level as it is now, by itself.
    func copy() -> TextureStorage {
        let copy = TextureStorage(width: width, height: height, faces: faces, levels: 1, format: format, pixelFormat: pixelFormat, usage: usage, swizzle: swizzle), levels = levels
        copy.state.withLock { first in first = (0..<faces).map { levels[$0 * mipmapLevelCount] } }
        return copy
    }

    /// Makes every level but the first from the one above it, as Metal's own
    /// encoder does.
    func fillSmallerLevels() {
        state.withLock { levels in
            for level in levels.indices where level % mipmapLevelCount > 0 {
                format.shrink(levels[level - 1], into: &levels[level])
                levels[level].version += 1
            }
        }
    }

    /// Whether the swizzle takes a colour for the alpha or the alpha for a
    /// colour. Apple's decodes sRGB before it swizzles and GL after, which is
    /// then not the same.
    package var mixesAlpha: Bool {
        guard let swizzle else { return false }
        func isColor(_ from: MTLTextureSwizzle) -> Bool { from == .red || from == .green || from == .blue }
        return isColor(swizzle.alpha) || [swizzle.red, swizzle.green, swizzle.blue].contains(.alpha)
    }

    /// A level's texels as `expanded` gives them, its colours decoded first:
    /// half floats.
    package func decoded(_ level: Level) -> [UInt8] {
        let channels = format.channels, alpha = channels - 1
        var values = [UInt16](repeating: 0, count: level.bytes.count)
        EncodedTables.shared.use { decode, _ in
            for (index, byte) in level.bytes.enumerated() {
                let isAlpha = channels == 4 && index % 4 == alpha
                values[index] = Float16(isAlpha ? Float(byte) / 255 : decode[Int(byte)]).bitPattern
            }
        }
        let bytes = values.withUnsafeBytes { [UInt8]($0) }
        return expanded(Level(width: level.width, height: level.height, bytes: bytes), isHalf: true)
    }

    /// A level's texels as red, green, blue and alpha, in the order the
    /// swizzle asks for.
    package func expanded(_ level: Level) -> [UInt8] { expanded(level, isHalf: format.isHalf) }

    private func expanded(_ level: Level, isHalf: Bool) -> [UInt8] {
        let part = isHalf ? 2 : 1, channels = format.channels, count = level.width * level.height
        let own: [MTLTextureSwizzle] = [.red, .green, .blue, .alpha]
        let one: [UInt8] = isHalf ? [0x00, 0x3C] : [255]
        // Where each of the four is among a texel's channels; -1 for none and
        // -2 for one.
        let places = (swizzle.map { [$0.red, $0.green, $0.blue, $0.alpha] } ?? own).map { from -> Int in
            guard let channel = own.firstIndex(of: from) else { return from == .one ? -2 : -1 }
            if format.isBlueFirst, channel < 3 { return 2 - channel }
            return channel < channels ? channel : channel == 3 ? -2 : -1
        }
        var result = [UInt8](repeating: 0, count: count * 4 * part)
        for (to, from) in places.enumerated() where from != -1 {
            for byte in 0..<part {
                var write = to * part + byte, read = from * part + byte
                for _ in 0..<count {
                    result[write] = from == -2 ? one[byte] : level.bytes[read]
                    write += 4 * part
                    read += channels * part
                }
            }
        }
        return result
    }
}

extension RasterImage {
    /// Texels of this many across and down, taken for sRGB's, at half the size.
    package func halved(_ width: Int, _ height: Int, _ bytes: [UInt8]) -> (width: Int, height: Int, bytes: [UInt8]) {
        var small = TextureStorage.Level(width: max(1, width / 2), height: max(1, height / 2), bytes: [])
        small.bytes = [UInt8](repeating: 0, count: small.width * small.height * 4)
        TexelFormat(.rgba8Unorm_srgb)?.shrink(TextureStorage.Level(width: width, height: height, bytes: bytes), into: &small)
        return (small.width, small.height, small.bytes)
    }
}

/// How a texture's texels lie in memory.
package struct TexelFormat: Equatable, Sendable {
    package var channels: Int
    package var isHalf = false
    /// Whether its colours are encoded as sRGB's, and so read decoded.
    package var isEncoded = false
    package var isBlueFirst = false

    package var size: Int { channels * (isHalf ? 2 : 1) }

    /// Nil for a format no material reads off Apple.
    init?(_ format: MTLPixelFormat) {
        switch format {
        case .r8Unorm: self.init(channels: 1)
        case .rg8Unorm: self.init(channels: 2)
        case .rgba8Unorm: self.init(channels: 4)
        case .rgba8Unorm_srgb: self.init(channels: 4, isEncoded: true)
        case .bgra8Unorm: self.init(channels: 4, isBlueFirst: true)
        case .bgra8Unorm_srgb: self.init(channels: 4, isEncoded: true, isBlueFirst: true)
        case .r16Float: self.init(channels: 1, isHalf: true)
        case .rg16Float: self.init(channels: 2, isHalf: true)
        case .rgba16Float: self.init(channels: 4, isHalf: true)
        case .invalid, .depth32Float_stencil8, .stencil8: return nil
        }
    }

    private init(channels: Int, isHalf: Bool = false, isEncoded: Bool = false, isBlueFirst: Bool = false) {
        (self.channels, self.isHalf, self.isEncoded, self.isBlueFirst) = (channels, isHalf, isEncoded, isBlueFirst)
    }

    /// Reads the larger level at the middle of each of the smaller one's
    /// texels, between the four round it, in linear light. That is the mean
    /// of four where the size halves exactly.
    func shrink(_ large: TextureStorage.Level, into small: inout TextureStorage.Level) {
        /// For each texel along one side, the two it lies between and how far
        /// it is towards the second.
        func places(_ from: Int, _ to: Int) -> [(first: Int, second: Int, part: Float)] {
            (0..<to).map { i in
                let place = max(0, (Float(i) + 0.5) * Float(from) / Float(to) - 0.5)
                let first = min(Int(place), from - 1)
                return (first, min(first + 1, from - 1), place - Float(first))
            }
        }
        let columns = places(large.width, small.width), rows = places(large.height, small.height)
        let across = large.width * channels
        func blend<Part>(_ source: UnsafePointer<Part>, _ target: UnsafeMutablePointer<Part>, channels chosen: [Int], _ decode: (Part) -> Float, _ encode: (Float) -> Part) {
            var to = 0
            for row in rows {
                let top = row.first * across, bottom = row.second * across
                for column in columns {
                    let left = column.first * channels, right = column.second * channels
                    for channel in chosen {
                        let above = decode(source[top + left + channel]) * (1 - column.part) + decode(source[top + right + channel]) * column.part
                        let below = decode(source[bottom + left + channel]) * (1 - column.part) + decode(source[bottom + right + channel]) * column.part
                        target[to + channel] = encode(above * (1 - row.part) + below * row.part)
                    }
                    to += channels
                }
            }
        }
        large.bytes.withUnsafeBytes { source in
            small.bytes.withUnsafeMutableBytes { target in
                guard let source = source.baseAddress, let target = target.baseAddress else { return }
                if isHalf {
                    blend(
                        source.assumingMemoryBound(to: UInt16.self), target.assumingMemoryBound(to: UInt16.self), channels: Array(0..<channels),
                        { Float(Float16(bitPattern: $0)) }, { Float16($0).bitPattern }
                    )
                    return
                }
                let from = source.assumingMemoryBound(to: UInt8.self), to = target.assumingMemoryBound(to: UInt8.self)
                if isEncoded { EncodedTables.shared.use { decode, encode in
                    blend(from, to, channels: [0, 1, 2], { decode[Int($0)] }, { encode[Int($0 * Float(EncodedTables.steps) + 0.5)] })
                } }
                blend(from, to, channels: isEncoded ? [3] : Array(0..<channels), { Float($0) }, { UInt8($0 + 0.5) })
            }
        }
    }
}

/// sRGB's curve, both ways, for bytes.
private struct EncodedTables: Sendable {
    /// Fine enough for the dark end, where a byte is worth least light.
    static let steps = 1 << 14
    static let shared = EncodedTables()

    private let decoded: [Float]
    private let encoded: [UInt8]

    private init() {
        decoded = (0..<256).map { byte in
            let value = Double(byte) / 255
            return Float(value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4))
        }
        encoded = (0...Self.steps).map { step in
            let light = Double(step) / Double(Self.steps)
            return UInt8((light <= 0.0031308 ? light * 12.92 : 1.055 * pow(light, 1 / 2.4) - 0.055) * 255 + 0.5)
        }
    }

    func use(_ body: (UnsafePointer<Float>, UnsafePointer<UInt8>) -> Void) {
        decoded.withUnsafeBufferPointer { decoded in
            encoded.withUnsafeBufferPointer { encoded in
                guard let decoded = decoded.baseAddress, let encoded = encoded.baseAddress else { return }
                body(decoded, encoded)
            }
        }
    }
}
#endif
