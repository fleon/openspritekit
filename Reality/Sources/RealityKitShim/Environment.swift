#if SPRITEKIT_SHIM
import Foundation
import SpriteKitShim

/// What is all round a scene, as a picture that lights it. The renderer makes
/// of it what a mirror shows, ever more blurred for what is rougher, and what
/// light falls on a surface each way.
@preconcurrency @MainActor public class EnvironmentResource: Resource {
    public typealias Compression = TextureResource.Compression

    public struct CreateOptions: Hashable, Sendable {
        /// Off Apple there is one, as good as the best.
        public enum SamplingQuality: Hashable, Sendable {
            case fast, normal, high, veryHigh
        }

        public var compression: Compression
        public var samplingQuality: SamplingQuality
        /// How many texels a mirror's picture has across each of its six faces,
        /// where the whole would have more.
        public var specularCubeDimension: Int?
        public var skyboxMode = SkyboxMode.preserve

        public init(samplingQuality: SamplingQuality = .fast, specularCubeDimension: Int? = nil, compression: Compression = .default) {
            (self.samplingQuality, self.specularCubeDimension, self.compression) = (samplingQuality, specularCubeDimension, compression)
        }

        public init(skyboxMode: SkyboxMode, samplingQuality: SamplingQuality = .fast, specularCubeDimension: Int? = nil, compression: Compression = .default) {
            self.init(samplingQuality: samplingQuality, specularCubeDimension: specularCubeDimension, compression: compression)
            self.skyboxMode = skyboxMode
        }
    }

    /// Whether Apple's keeps the picture itself too. The port keeps none.
    public struct SkyboxMode: Hashable, Sendable {
        private let isKept: Bool
        public static let preserve = SkyboxMode(isKept: true), discard = SkyboxMode(isKept: false)
    }

    package enum Source {
        /// All of it on one sheet, its first row straight up and its middle
        /// towards −z, in sRGB.
        case sheet(RasterImage)
        /// As it was when it was given, in the light's own linear colours.
        case cube(TextureStorage)
        /// Filtered already, and read as they are whenever something is drawn.
        case filtered(specular: TextureResource, diffuse: TextureResource)
    }

    package let source: Source
    /// The most texels a mirror's picture has across a face.
    package let dimension: Int?
    /// What the renderer keeps for it.
    package var backing: AnyObject?

    private init(_ source: Source, dimension: Int?) { (self.source, self.dimension) = (source, dimension) }

    private convenience init(sheet: RasterImage, _ options: CreateOptions) throws {
        guard sheet.width > 0, sheet.height > 0, sheet.pixels.count >= sheet.bytesPerRow * sheet.height else { throw EnvironmentResourceError("no environment is made of a \(sheet.width) × \(sheet.height) picture") }
        self.init(.sheet(sheet), dimension: options.specularCubeDimension)
    }

    private convenience init(of cube: TextureResource, _ options: CreateOptions) throws {
        guard cube.storage.faces == 6 else { throw EnvironmentResourceError("the texture isn't a cube") }
        self.init(.cube(cube.storage.copy()), dimension: options.specularCubeDimension)
    }

    /// From a picture twice as wide as it is high.
    public convenience init(equirectangular cgImage: RasterImage, withName resourceName: String? = nil) throws { try self.init(sheet: cgImage, .init()) }
    public convenience init(equirectangular cgImage: RasterImage, withName resourceName: String? = nil) async throws { try self.init(sheet: cgImage, .init()) }
    public convenience init(equirectangular cgImage: RasterImage, options: CreateOptions) throws { try self.init(sheet: cgImage, options) }
    public convenience init(equirectangular cgImage: RasterImage, options: CreateOptions) async throws { try self.init(sheet: cgImage, options) }

    /// From six faces, whose light may go past 1.
    public convenience init(cube cubeTexture: TextureResource, options: CreateOptions) throws { try self.init(of: cubeTexture, options) }
    public convenience init(cube cubeTexture: TextureResource, options: CreateOptions) async throws { try self.init(of: cubeTexture, options) }

    /// From what a game has filtered itself: what a mirror shows, a level for
    /// each step of roughness, and what light falls on a surface each way.
    public convenience init(skybox skyboxTexture: TextureResource?, specular specularTexture: TextureResource, diffuse diffuseTexture: TextureResource) throws {
        guard specularTexture.storage.faces == 6, diffuseTexture.storage.faces == 6 else { throw EnvironmentResourceError("the texture isn't a cube") }
        self.init(.filtered(specular: specularTexture, diffuse: diffuseTexture), dimension: nil)
    }
}

struct EnvironmentResourceError: Error, CustomStringConvertible {
    let description: String
    init(_ description: String) { self.description = description }
}

extension TextureResource {
    /// How Apple's packs a texture. The port packs none.
    public struct Compression: Hashable, Sendable {
        private let isPacked: Bool
        public static let none = Compression(isPacked: false), `default` = Compression(isPacked: true)
    }
}

/// Lights by an environment those that ask for it with an
/// `ImageBasedLightReceiverComponent`, in place of the renderer's `lighting`.
public struct ImageBasedLightComponent: Component, Equatable {
    public enum Source {
        case none
        case single(EnvironmentResource)
        case blend(EnvironmentResource, EnvironmentResource, Float)
    }

    public var source: Source
    /// Whether the environment turns with the entity.
    public var inheritsRotation = false
    /// How many times over it is doubled.
    public var intensityExponent: Float

    public init(source: Source, intensityExponent: Float = 0) { (self.source, self.intensityExponent) = (source, intensityExponent) }

    public static func == (lhs: ImageBasedLightComponent, rhs: ImageBasedLightComponent) -> Bool {
        guard lhs.inheritsRotation == rhs.inheritsRotation, lhs.intensityExponent == rhs.intensityExponent else { return false }
        switch (lhs.source, rhs.source) {
        case (.none, .none): return true
        case let (.single(a), .single(b)): return a === b
        case let (.blend(a, b, part), .blend(c, d, other)): return a === c && b === d && part == other
        default: return false
        }
    }
}

/// Lights an entity, and all under it, by another's `ImageBasedLightComponent`,
/// or its own.
public struct ImageBasedLightReceiverComponent: Component, Equatable {
    /// Not held: it is often the entity that has this.
    private weak var light: Entity?

    /// One that has gone lights nothing.
    @MainActor public var imageBasedLight: Entity {
        get { light ?? Entity() }
        set { light = newValue }
    }

    public init(imageBasedLight: Entity) { light = imageBasedLight }

    public static func == (a: ImageBasedLightReceiverComponent, b: ImageBasedLightReceiverComponent) -> Bool { a.light === b.light }
}
#endif
