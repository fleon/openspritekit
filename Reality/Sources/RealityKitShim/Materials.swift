#if SPRITEKIT_SHIM
import SpriteKitShim

/// How a mesh's surface looks. Only this module's types are materials, as on
/// Apple.
public protocol Material {
    /// What the renderer reads.
    var _surface: SurfaceDescription { get }
}

/// A material worked out: what `RealityFrame` carries. Colours are linear
/// (`LinearColor.swift`).
public struct SurfaceDescription: Equatable, Sendable {
    public enum Shading: UInt8, Sendable {
        case lit
        case unlit
    }

    public enum Culling: UInt8, Sendable {
        case none
        case front
        case back
    }

    public var shading = Shading.lit
    /// Multiplied by `opacity`.
    public var baseColor = SIMD3<Float>(1, 1, 1)
    /// How much it hides of what is behind it. What it reflects off its
    /// surface doesn't fade with it.
    public var opacity: Float = 1
    public var emissive = SIMD3<Float>()
    public var roughness: Float = 1
    public var metallic: Float = 0
    public var specular: Float = 0.5
    public var culling = Culling.back
    public var readsDepth = true
    public var writesDepth = true
    /// Whether the renderer's tone curve applies, when it is on.
    public var isToneMapped = true

    /// Light goes through what isn't lit itself, what is seen through and what
    /// leaves no depth.
    public var castsShadow: Bool { shading == .lit && opacity >= 1 && writesDepth }

    public init() {}

    /// What a part with no material gets.
    static let missing: SurfaceDescription = {
        var surface = SurfaceDescription()
        surface.shading = .unlit
        surface.baseColor = SIMD3(1, 0, 1)
        return surface
    }()
}

public enum MaterialParameterTypes {
    /// Which side of a triangle isn't drawn. The front is the side its
    /// corners go round anticlockwise.
    public enum FaceCulling: Hashable {
        case none
        case front
        case back

        var resolved: SurfaceDescription.Culling {
            switch self {
            case .none: .none
            case .front: .front
            case .back: .back
            }
        }
    }
}

public struct PhysicallyBasedMaterial: Material {
    public typealias FaceCulling = MaterialParameterTypes.FaceCulling

    public struct BaseColor {
        public var tint: SKColor { didSet { worked = SIMD4(linear: tint) } }
        /// Kept worked out: every frame reads it.
        private var worked: SIMD4<Float>
        var linear: SIMD3<Float> { worked.xyz }
        var alpha: Float { worked.w }

        public init(tint: SKColor = .white) {
            self.tint = tint
            worked = SIMD4(linear: tint)
        }
    }

    public struct EmissiveColor {
        public var color: SKColor { didSet { linear = SIMD4(linear: color).xyz } }
        private(set) var linear: SIMD3<Float>

        public init(color: SKColor = .black) {
            self.color = color
            linear = SIMD4(linear: color).xyz
        }
    }

    public struct Metallic: ExpressibleByFloatLiteral {
        public var scale: Float
        public init(scale: Float = 1) { self.scale = scale }
        public init(floatLiteral value: Float) { scale = value }
    }

    public struct Roughness: ExpressibleByFloatLiteral {
        public var scale: Float
        public init(scale: Float = 1) { self.scale = scale }
        public init(floatLiteral value: Float) { scale = value }
    }

    /// 0.5 reflects 4% of light head on, which most things that aren't metal
    /// do.
    public struct Specular: ExpressibleByFloatLiteral {
        public var scale: Float
        public init(scale: Float = 1) { self.scale = scale }
        public init(floatLiteral value: Float) { scale = value }
    }

    public var baseColor = BaseColor()
    public var metallic = Metallic(scale: 0)
    public var roughness = Roughness(scale: 1)
    public var specular = Specular(scale: 0.5)
    public var emissiveColor = EmissiveColor()
    public var emissiveIntensity: Float = 1
    public var faceCulling = FaceCulling.back
    public var readsDepth = true
    public var writesDepth = true

    public init() {}

    public var _surface: SurfaceDescription {
        var surface = SurfaceDescription()
        surface.baseColor = baseColor.linear
        surface.emissive = emissiveColor.linear * emissiveIntensity
        surface.roughness = roughness.scale
        surface.metallic = metallic.scale
        surface.specular = specular.scale
        surface.culling = faceCulling.resolved
        surface.readsDepth = readsDepth
        surface.writesDepth = writesDepth
        return surface
    }
}

public enum MaterialScalarParameter: ExpressibleByFloatLiteral, ExpressibleByIntegerLiteral, Hashable {
    case float(Float)

    public init(floatLiteral value: Float) { self = .float(value) }
    public init(integerLiteral value: Int) { self = .float(Float(value)) }

    var value: Float {
        switch self { case let .float(value): value }
    }
}

public struct SimpleMaterial: Material {
    public typealias Color = SKColor
    public typealias BaseColor = PhysicallyBasedMaterial.BaseColor
    public typealias FaceCulling = MaterialParameterTypes.FaceCulling

    public var color = BaseColor()
    public var roughness: MaterialScalarParameter = 1
    public var metallic: MaterialScalarParameter = 0
    public var faceCulling = FaceCulling.back
    public var readsDepth = true
    public var writesDepth = true

    public init() {}

    public init(color: SimpleMaterial.Color, isMetallic: Bool) {
        self.init(color: color, roughness: 0, isMetallic: isMetallic)
    }

    public init(color: SimpleMaterial.Color, roughness: MaterialScalarParameter, isMetallic: Bool) {
        self.color = BaseColor(tint: color)
        self.roughness = roughness
        metallic = isMetallic ? 1 : 0
    }

    public var _surface: SurfaceDescription {
        var surface = SurfaceDescription()
        // The one material whose colour's alpha counts by itself.
        surface.opacity = min(max(color.alpha, 0), 1)
        surface.baseColor = color.linear * surface.opacity
        surface.roughness = roughness.value
        surface.metallic = metallic.value
        surface.culling = faceCulling.resolved
        surface.readsDepth = readsDepth
        surface.writesDepth = writesDepth
        return surface
    }
}

/// Its colour, whatever the light.
public struct UnlitMaterial: Material {
    public typealias Color = SKColor
    public typealias BaseColor = PhysicallyBasedMaterial.BaseColor
    public typealias FaceCulling = MaterialParameterTypes.FaceCulling

    public var color = BaseColor()
    public var faceCulling = FaceCulling.back
    public var readsDepth = true
    public var writesDepth = true
    private var isToneMapped = true

    public init() {}

    public init(applyPostProcessToneMap: Bool) { isToneMapped = applyPostProcessToneMap }

    public init(color: SKColor) { self.color = BaseColor(tint: color) }

    public init(color: SKColor, applyPostProcessToneMap: Bool) {
        self.init(color: color)
        isToneMapped = applyPostProcessToneMap
    }

    public var _surface: SurfaceDescription {
        var surface = SurfaceDescription()
        surface.shading = .unlit
        surface.baseColor = color.linear
        surface.culling = faceCulling.resolved
        surface.readsDepth = readsDepth
        surface.writesDepth = writesDepth
        surface.isToneMapped = isToneMapped
        return surface
    }
}
#endif
