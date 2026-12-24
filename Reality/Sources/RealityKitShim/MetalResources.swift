#if SPRITEKIT_SHIM
import Foundation
import SpriteKitShim

// Metal as far as it describes and fills resources: memory, the encoder that
// copies it into textures, events. Like `MetalMeshTypes.swift`, here and not
// in the 2D shim, so that a 2D game doesn't carry it; what a device or a
// command buffer makes is added to their protocols.
//
// There is one queue of work and one context, so what a buffer copies is done
// when it is committed (`RuntimeCommandBuffer.record(copy:)`), and an event
// has been reached by the time anything can wait for it.

public struct MTLResourceOptions: OptionSet, Sendable {
    public let rawValue: UInt
    public init(rawValue: UInt) { self.rawValue = rawValue }
    public static let cpuCacheModeWriteCombined = MTLResourceOptions(rawValue: 1)
    public static let storageModeShared: MTLResourceOptions = []
}

/// Memory both the game and an encoder read.
public protocol MTLBuffer: AnyObject, Sendable {
    var length: Int { get }
    var label: String? { get set }
    func contents() -> UnsafeMutableRawPointer
}

public final class RuntimeBuffer: MTLBuffer, @unchecked Sendable {
    public let length: Int
    public var label: String?
    private let base: UnsafeMutableRawPointer

    init(length: Int) {
        self.length = length
        base = .allocate(byteCount: max(length, 16), alignment: 16)
        base.initializeMemory(as: UInt8.self, repeating: 0, count: max(length, 16))
    }

    deinit { base.deallocate() }

    public func contents() -> UnsafeMutableRawPointer { base }
}

public struct MTLOrigin: Equatable, Sendable {
    public var x: Int
    public var y: Int
    public var z: Int

    public init(x: Int, y: Int, z: Int) { (self.x, self.y, self.z) = (x, y, z) }
    public init() { self.init(x: 0, y: 0, z: 0) }
}

public struct MTLSize: Equatable, Sendable {
    public var width: Int
    public var height: Int
    public var depth: Int

    public init(width: Int, height: Int, depth: Int) { (self.width, self.height, self.depth) = (width, height, depth) }
    public init() { self.init(width: 0, height: 0, depth: 0) }
}

public struct MTLRegion: Equatable, Sendable {
    public var origin: MTLOrigin
    public var size: MTLSize

    public init(origin: MTLOrigin, size: MTLSize) { (self.origin, self.size) = (origin, size) }
    public init() { self.init(origin: MTLOrigin(), size: MTLSize()) }
}

public func MTLRegionMake2D(_ x: Int, _ y: Int, _ width: Int, _ height: Int) -> MTLRegion {
    MTLRegion(origin: MTLOrigin(x: x, y: y, z: 0), size: MTLSize(width: width, height: height, depth: 1))
}

public protocol MTLEvent: AnyObject, Sendable {
    var label: String? { get set }
}

final class RuntimeEvent: MTLEvent, @unchecked Sendable {
    var label: String?
}

public enum MTLTextureType: UInt, Sendable {
    case type2D = 2
    case typeCube = 5
}

public enum MTLTextureSwizzle: UInt8, Sendable {
    case zero = 0, one, red, green, blue, alpha
}

public struct MTLTextureSwizzleChannels: Equatable, Sendable {
    public var red: MTLTextureSwizzle
    public var green: MTLTextureSwizzle
    public var blue: MTLTextureSwizzle
    public var alpha: MTLTextureSwizzle

    public init(red: MTLTextureSwizzle, green: MTLTextureSwizzle, blue: MTLTextureSwizzle, alpha: MTLTextureSwizzle) {
        (self.red, self.green, self.blue, self.alpha) = (red, green, blue, alpha)
    }
}

extension MTLTextureUsage {
    public static let unknown: MTLTextureUsage = []
}

public enum MTLSamplerMinMagFilter: UInt, Sendable {
    case nearest = 0
    case linear = 1
}

public enum MTLSamplerMipFilter: UInt, Sendable {
    case notMipmapped = 0
    case nearest = 1
    case linear = 2
}

public enum MTLSamplerAddressMode: UInt, Sendable {
    case clampToEdge = 0
    case `repeat` = 2
    case mirrorRepeat = 3
}

public final class MTLSamplerDescriptor {
    var settings = SamplerSettings(minFilter: .nearest, magFilter: .nearest, mipFilter: .notMipmapped, sAddressMode: .clampToEdge, tAddressMode: .clampToEdge)

    public init() {}

    public var minFilter: MTLSamplerMinMagFilter { get { settings.minFilter } set { settings.minFilter = newValue } }
    public var magFilter: MTLSamplerMinMagFilter { get { settings.magFilter } set { settings.magFilter = newValue } }
    public var mipFilter: MTLSamplerMipFilter { get { settings.mipFilter } set { settings.mipFilter = newValue } }
    public var sAddressMode: MTLSamplerAddressMode { get { settings.sAddressMode } set { settings.sAddressMode = newValue } }
    public var tAddressMode: MTLSamplerAddressMode { get { settings.tAddressMode } set { settings.tAddressMode = newValue } }
    public var maxAnisotropy: Int { get { settings.maxAnisotropy } set { settings.maxAnisotropy = newValue } }
}

/// What an `MTLSamplerDescriptor` says, as a value.
public struct SamplerSettings: Hashable, Sendable {
    public var minFilter = MTLSamplerMinMagFilter.linear
    public var magFilter = MTLSamplerMinMagFilter.linear
    public var mipFilter = MTLSamplerMipFilter.linear
    public var sAddressMode = MTLSamplerAddressMode.repeat
    public var tAddressMode = MTLSamplerAddressMode.repeat
    public var maxAnisotropy = 1

    /// What Metal gives a sampler that says nothing.
    package static let unnamed = MTLSamplerDescriptor().settings
}

// MARK: - Copies

/// Copies buffers into the textures of `LowLevelTexture`s, and makes their
/// smaller levels.
public protocol MTLBlitCommandEncoder: AnyObject {
    var label: String? { get set }
    func copy(from sourceBuffer: any MTLBuffer, sourceOffset: Int, to destinationBuffer: any MTLBuffer, destinationOffset: Int, size: Int)
    func copy(
        from sourceBuffer: any MTLBuffer, sourceOffset: Int, sourceBytesPerRow: Int, sourceBytesPerImage: Int, sourceSize: MTLSize,
        to destinationTexture: any MTLTexture, destinationSlice: Int, destinationLevel: Int, destinationOrigin: MTLOrigin
    )
    func generateMipmaps(for texture: any MTLTexture)
    func endEncoding()
}

final class RuntimeBlitCommandEncoder: MTLBlitCommandEncoder {
    var label: String?
    private let commandBuffer: RuntimeCommandBuffer

    init(_ commandBuffer: RuntimeCommandBuffer) { self.commandBuffer = commandBuffer }

    func copy(from sourceBuffer: any MTLBuffer, sourceOffset: Int, to destinationBuffer: any MTLBuffer, destinationOffset: Int, size: Int) {
        precondition(size >= 0 && sourceOffset >= 0 && sourceOffset + size <= sourceBuffer.length, "a copy reads past its buffer's \(sourceBuffer.length) bytes")
        precondition(destinationOffset >= 0 && destinationOffset + size <= destinationBuffer.length, "a copy writes past its buffer's \(destinationBuffer.length) bytes")
        commandBuffer.record {
            destinationBuffer.contents().advanced(by: destinationOffset).copyMemory(from: sourceBuffer.contents().advanced(by: sourceOffset), byteCount: size)
        }
    }

    func copy(
        from sourceBuffer: any MTLBuffer, sourceOffset: Int, sourceBytesPerRow: Int, sourceBytesPerImage: Int, sourceSize: MTLSize,
        to destinationTexture: any MTLTexture, destinationSlice: Int, destinationLevel: Int, destinationOrigin: MTLOrigin
    ) {
        let texels = Self.texels(of: destinationTexture)
        guard sourceSize.width > 0, sourceSize.height > 0 else { return }
        let row = sourceSize.width * texels.format.size
        precondition(destinationOrigin.z == 0 && sourceSize.depth == 1, "off Apple a texture has no depth")
        precondition(0..<texels.faces ~= destinationSlice, "a copy goes to face \(destinationSlice) of \(texels.faces)")
        precondition(sourceBytesPerRow >= row || sourceSize.height == 1, "a row of \(sourceSize.width) texels takes \(row) bytes, not \(sourceBytesPerRow)")
        precondition(
            sourceOffset >= 0 && sourceOffset + sourceBytesPerRow * (sourceSize.height - 1) + row <= sourceBuffer.length,
            "a copy reads past its buffer's \(sourceBuffer.length) bytes"
        )
        precondition(texels.holds(destinationOrigin, sourceSize, level: destinationLevel), "a copy writes outside level \(destinationLevel) of its texture")
        commandBuffer.record {
            texels.write(sourceBuffer.contents().advanced(by: sourceOffset), bytesPerRow: sourceBytesPerRow, sourceSize, at: destinationOrigin, face: destinationSlice, level: destinationLevel)
        }
    }

    func generateMipmaps(for texture: any MTLTexture) {
        let texels = Self.texels(of: texture)
        commandBuffer.record { texels.fillSmallerLevels() }
    }

    func endEncoding() {}

    private static func texels(of texture: any MTLTexture) -> TextureStorage {
        guard let texels = texture as? TextureStorage else { preconditionFailure("off Apple a copy goes into a LowLevelTexture's texture") }
        return texels
    }
}

extension MTLCommandBuffer {
    public func makeBlitCommandEncoder() -> (any MTLBlitCommandEncoder)? {
        (self as? RuntimeCommandBuffer).map(RuntimeBlitCommandEncoder.init)
    }

    /// Nothing to do but be a buffer that can complete: see the top of this
    /// file.
    public func encodeWaitForEvent(_ event: any MTLEvent, value: UInt64) { (self as? RuntimeCommandBuffer)?.record {} }
    public func encodeSignalEvent(_ event: any MTLEvent, value: UInt64) { (self as? RuntimeCommandBuffer)?.record {} }
}

extension MTLDevice {
    public func makeBuffer(length: Int, options: MTLResourceOptions = []) -> (any MTLBuffer)? {
        length > 0 ? RuntimeBuffer(length: length) : nil
    }

    public func makeBuffer(bytes pointer: UnsafeRawPointer, length: Int, options: MTLResourceOptions = []) -> (any MTLBuffer)? {
        guard length > 0 else { return nil }
        let buffer = RuntimeBuffer(length: length)
        buffer.contents().copyMemory(from: pointer, byteCount: length)
        return buffer
    }

    public func makeEvent() -> (any MTLEvent)? { RuntimeEvent() }
}
#endif
