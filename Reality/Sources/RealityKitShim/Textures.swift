#if SPRITEKIT_SHIM
import Foundation
import SpriteKitShim

/// A texture whose texels the game fills itself, once or every frame.
@MainActor public class LowLevelTexture {
    public struct Descriptor: Sendable {
        public var textureType: MTLTextureType
        public var pixelFormat: MTLPixelFormat
        public var width: Int
        public var height: Int
        public var depth: Int
        public var mipmapLevelCount: Int
        public var arrayLength: Int
        public var textureUsage: MTLTextureUsage
        public var swizzle: MTLTextureSwizzleChannels

        public init(
            textureType: MTLTextureType = .type2D, pixelFormat: MTLPixelFormat = .invalid, width: Int = 0, height: Int = 0, depth: Int = 1,
            mipmapLevelCount: Int = 1, arrayLength: Int = 1, textureUsage: MTLTextureUsage = .unknown,
            swizzle: MTLTextureSwizzleChannels = .init(red: .red, green: .green, blue: .blue, alpha: .alpha)
        ) {
            self.textureType = textureType
            self.pixelFormat = pixelFormat
            self.width = width
            self.height = height
            self.depth = depth
            self.mipmapLevelCount = mipmapLevelCount
            self.arrayLength = arrayLength
            self.textureUsage = textureUsage
            self.swizzle = swizzle
        }
    }

    public let descriptor: Descriptor
    let storage: TextureStorage

    public init(descriptor: Descriptor) throws {
        guard let format = TexelFormat(descriptor.pixelFormat) else { throw LowLevelTextureError("off Apple no texture is \(descriptor.pixelFormat)") }
        let largest = max(descriptor.width, descriptor.height)
        guard descriptor.width > 0, descriptor.height > 0 else { throw LowLevelTextureError("a texture can't be \(descriptor.width) × \(descriptor.height)") }
        guard descriptor.depth == 1, descriptor.arrayLength == 1 else { throw LowLevelTextureError("off Apple a texture is flat or a cube, and one") }
        guard descriptor.textureType == .type2D || descriptor.width == descriptor.height else { throw LowLevelTextureError("a cube can't be \(descriptor.width) × \(descriptor.height)") }
        guard 1...(Int.bitWidth - largest.leadingZeroBitCount) ~= descriptor.mipmapLevelCount else {
            throw LowLevelTextureError("a \(descriptor.width) × \(descriptor.height) texture doesn't have \(descriptor.mipmapLevelCount) levels")
        }
        self.descriptor = descriptor
        let isPlain = descriptor.swizzle == MTLTextureSwizzleChannels(red: .red, green: .green, blue: .blue, alpha: .alpha)
        storage = TextureStorage(
            width: descriptor.width, height: descriptor.height, faces: descriptor.textureType == .typeCube ? 6 : 1, levels: descriptor.mipmapLevelCount, format: format,
            pixelFormat: descriptor.pixelFormat, usage: descriptor.textureUsage, swizzle: isPlain ? nil : descriptor.swizzle
        )
    }

    public func read() -> any MTLTexture { storage }

    /// What `commandBuffer` copies into the result shows once it is
    /// committed. Copy all of it: what it held isn't promised.
    public func replace(using commandBuffer: any MTLCommandBuffer) -> any MTLTexture { storage }
}

struct LowLevelTextureError: Error, CustomStringConvertible {
    let description: String
    init(_ description: String) { self.description = description }
}

/// A texture materials share.
@preconcurrency @MainActor public class TextureResource: Resource {
    private var texture: LowLevelTexture
    /// Whether plain bytes are taken for sRGB where a material reads a colour.
    /// Apple's stops doing so once another texture is in its place.
    package private(set) var isDecoded = true

    public init(from texture: LowLevelTexture) throws { self.texture = texture }

    public func replace(with texture: LowLevelTexture) {
        if texture !== self.texture { isDecoded = false }
        self.texture = texture
    }

    public var width: Int { texture.descriptor.width }
    public var height: Int { texture.descriptor.height }
    public var mipmapLevelCount: Int { texture.descriptor.mipmapLevelCount }
    public var pixelFormat: MTLPixelFormat { texture.descriptor.pixelFormat }

    package var storage: TextureStorage { texture.storage }
    /// Whether a material reads it: a cube it doesn't.
    package var isFlat: Bool { storage.faces == 1 }
}

extension TextureResource: Equatable {
    public nonisolated static func == (lhs: TextureResource, rhs: TextureResource) -> Bool { lhs === rhs }
}

public struct MaterialParameters {
    /// A texture as a material reads it.
    public struct Texture: Equatable {
        /// Linear, between levels too, and repeating, unless it is changed.
        public struct Sampler: Equatable {
            var settings = SamplerSettings()

            public init() {}
            public init(_ v: MTLSamplerDescriptor) { settings = v.settings }

            public mutating func modify<R>(_ closure: (MTLSamplerDescriptor) throws -> R) rethrows -> R {
                let descriptor = MTLSamplerDescriptor()
                descriptor.settings = settings
                defer { settings = descriptor.settings }
                return try closure(descriptor)
            }

            public func access<R>(_ closure: (MTLSamplerDescriptor) throws -> R) rethrows -> R {
                let descriptor = MTLSamplerDescriptor()
                descriptor.settings = settings
                return try closure(descriptor)
            }
        }

        public var resource: TextureResource
        public var sampler: Sampler

        package var settings: SamplerSettings { sampler.settings }

        public init(_ resource: TextureResource, sampler: Sampler) { (self.resource, self.sampler) = (resource, sampler) }
        public init(_ resource: TextureResource) { self.init(resource, sampler: Sampler()) }

        public static func == (lhs: Texture, rhs: Texture) -> Bool { lhs.resource === rhs.resource && lhs.sampler == rhs.sampler }
    }
}

/// What a material reads a texture for.
public enum TextureSlot: Int, CaseIterable, Sendable {
    case baseColor, emissiveColor, roughness, metallic, specular, normal, ambientOcclusion, opacity, custom

    /// Whether plain bytes in it are taken for sRGB.
    package var isColor: Bool { self == .baseColor || self == .emissiveColor }

    package var name: String {
        switch self {
        case .baseColor: "base_color"
        case .emissiveColor: "emissive_color"
        case .roughness: "roughness"
        case .metallic: "metallic"
        case .specular: "specular"
        case .normal: "normal"
        case .ambientOcclusion: "ambient_occlusion"
        case .opacity: "opacity"
        case .custom: "custom"
        }
    }
}

/// A material's textures, worked out when one is set, not every frame.
public final class SurfaceTextures: Equatable, @unchecked Sendable {
    package struct Entry: Equatable {
        package var slot: TextureSlot
        package var texture: MaterialParameters.Texture
    }

    package let entries: [Entry]
    /// Whether one of them says how much shows of what is behind.
    let haveOpacity: Bool

    private init(_ entries: [Entry]) {
        self.entries = entries
        haveOpacity = entries.contains { $0.slot == .baseColor || $0.slot == .opacity }
    }

    /// Keeps the one there is while nothing changed, and is nil with no
    /// texture.
    static func update(_ held: inout SurfaceTextures?, _ textures: KeyValuePairs<TextureSlot, MaterialParameters.Texture?>) {
        guard held != nil || textures.contains(where: { $0.value != nil }) else { return }
        let entries = textures.compactMap { slot, texture in texture.map { Entry(slot: slot, texture: $0) } }
        if held?.entries != entries { held = entries.isEmpty ? nil : SurfaceTextures(entries) }
    }

    public static func == (a: SurfaceTextures, b: SurfaceTextures) -> Bool { a === b }

    /// The texels under each, which another texture's may have replaced, and
    /// how often they have changed.
    @MainActor package var texels: [(storage: TextureStorage, version: UInt64)] { entries.map { ($0.texture.resource.storage, $0.texture.resource.storage.version) } }
}
#endif
