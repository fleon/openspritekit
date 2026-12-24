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
    public var baseColor = SIMD3<Float>(1, 1, 1)
    /// How much it hides of what is behind it, if it is `isBlended`. It
    /// multiplies the base colour before that is lit, so what the surface
    /// reflects doesn't fade with it.
    public var opacity: Float = 1
    public var isBlended = false
    /// Where its opacity isn't over this nothing is drawn. The rest hides what
    /// is behind it, in as many of the samples as it is opaque.
    public var opacityThreshold: Float?
    public var emissive = SIMD3<Float>()
    /// In `emissive` already, and for an emissive texture.
    public var emissiveIntensity: Float = 1
    public var roughness: Float = 1
    public var metallic: Float = 0
    public var specular: Float = 0.5
    public var culling = Culling.back
    public var readsDepth = true
    public var writesDepth = true
    /// Whether the renderer's tone curve applies, when it is on.
    public var isToneMapped = true

    public var textures: SurfaceTextures?
    /// The game's own shader, which says what the surface is: the values above
    /// are then only what it can ask for.
    public var function: SurfaceFunction?
    /// The game's own too, which moves the mesh's vertices. Without a
    /// `function` the surface is the standard one, by the values above.
    public var modifier: SurfaceFunction?
    public var custom = SIMD4<Float>()

    /// Light goes through what isn't lit itself, what is seen through and what
    /// leaves no depth. A shader of the game's own casts even when it is seen
    /// through.
    public var castsShadow: Bool { shading == .lit && writesDepth && (!isBlended || isOwn) }

    /// Whether any of it is the game's own shaders'.
    package var isOwn: Bool { function != nil || modifier != nil }

    /// Whether it is one colour all over, and covers all it is on.
    package var isPlain: Bool { textures == nil && !isOwn && !isCutOut }

    /// Whether a threshold leaves some of it out. A shader of the game's own
    /// does that itself.
    package var isCutOut: Bool { opacityThreshold != nil && !isOwn && isPartial }

    /// Whether its values or textures say less than whole of its opacity.
    private var isPartial: Bool { opacity < 1 || (textures?.haveOpacity ?? false) }

    /// Whether there may be holes in its shadow: where nothing at all is left
    /// of it, whatever the threshold, or where the game's shader says so. The
    /// standard surface under a modifier has them wherever it is under it.
    package var hasHoles: Bool {
        if let function { return function.discards }
        if modifier != nil { return (opacityThreshold ?? 0) > 0 && isPartial }
        return opacityThreshold != nil && textures?.haveOpacity ?? false
    }

    /// Whether its shadow may change with nothing but the time. Of one without
    /// holes only the modifier has a say in it.
    package var readsTime: Bool { modifier?.readsTime ?? false || hasHoles && function?.readsTime ?? false }

    /// Whether the background shows through it, though nothing else behind it
    /// does: so it is on Apple with a shader of the game's own on what is
    /// opaque, if its opacity is less than whole or the shader sets one.
    package var letsBackgroundThrough: Bool { !isBlended && isOwn && (function.map { opacity < 1 || $0.setsOpacity } ?? isPartial) }

    /// Which are drawn before which, as measured of Apple's: the game's own lit
    /// ones, plain lit ones, unlit ones, cut-outs, the game's own unlit ones
    /// and unlit cut-outs.
    var drawnKind: Int {
        if isOwn { return shading == .lit ? 0 : 4 }
        return shading == .lit ? (opacityThreshold == nil ? 1 : 3) : (opacityThreshold == nil ? 2 : 5)
    }
    static let drawnKinds = 6

    /// Whether nothing of it shows or casts.
    var isGone: Bool { !isOwn && opacityThreshold != nil && opacity <= 0 }

    /// A number for its values, to sort alike ones together. Quicker than
    /// Swift's own hash, which thousands of draws a frame would feel.
    var valuesHash: UInt64 {
        var hash: UInt64 = opacityThreshold.map { UInt64($0.bitPattern) + 1 } ?? 0
        func add(_ x: Float, _ y: Float) { hash = (hash ^ (UInt64(x.bitPattern) << 32 | UInt64(y.bitPattern))) &* 0x9E37_79B9_7F4A_7C15; hash ^= hash >> 32 }
        add(baseColor.x, baseColor.y)
        add(baseColor.z, opacity)
        add(emissive.x, emissive.y)
        add(emissive.z, emissiveIntensity)
        add(roughness, metallic)
        add(specular, custom.x)
        add(custom.y, custom.z)
        add(custom.w, 0)
        return hash
    }

    public init() {}

    /// Sets how it hides what is behind it, for all but the game's own
    /// shaders: with a threshold it does entirely, whatever its blending.
    mutating func set(_ blending: PhysicallyBasedMaterial.Blending, alpha: Float, threshold: Float?) {
        opacityThreshold = threshold
        opacity = min(max(alpha, 0), 1)
        if case let .transparent(more) = blending {
            opacity *= min(max(more.scale, 0), 1)
            isBlended = threshold == nil
        } else if threshold == nil {
            opacity = 1
        }
    }

    /// What a part with no material gets.
    static let missing: SurfaceDescription = {
        var surface = SurfaceDescription()
        surface.shading = .unlit
        surface.baseColor = SIMD3(1, 0, 1)
        return surface
    }()
}

/// A material worked out once, when a model is given it, and shared by all that
/// is drawn with it: thousands of draws a frame pass one reference about.
final class DrawnSurface: Equatable, Sendable {
    let description: SurfaceDescription
    let hash: UInt64
    // What sorting thousands of draws asks of each, where taking the
    // description along would count its references too.
    let kind: Int, state: Int, function: UInt, modifier: UInt, textures: UInt
    let isLit: Bool, isOwn: Bool, isBlended: Bool, usesDepth: Bool, castsShadow: Bool, isGone: Bool
    /// Whether only its own shaders know what it hides from a light: which of
    /// it is there, or where.
    let shapesItself: Bool
    /// Whether it tells its mesh's instances apart, which then can't be drawn
    /// together.
    let asksForInstance: Bool

    init(_ description: SurfaceDescription) {
        func number(_ object: AnyObject?) -> UInt { object.map { UInt(bitPattern: ObjectIdentifier($0)) } ?? 0 }
        self.description = description
        hash = description.valuesHash
        kind = description.drawnKind
        state = Int(description.culling.rawValue) << 1 | (description.isToneMapped ? 0 : 1)
        (function, modifier, textures) = (number(description.function), number(description.modifier), number(description.textures))
        isLit = description.shading == .lit
        isOwn = description.isOwn
        asksForInstance = description.modifier?.asksForInstance ?? false
        isBlended = description.isBlended
        usesDepth = description.readsDepth && description.writesDepth
        (castsShadow, shapesItself, isGone) = (description.castsShadow, description.hasHoles || modifier != 0, description.isGone)
    }

    static let missing = DrawnSurface(.missing)

    static func == (a: DrawnSurface, b: DrawnSurface) -> Bool { a === b || a.hash == b.hash && a.description == b.description }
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

/// A colour, kept worked out too, for every frame reads it.
struct WorkedColor {
    var color: SKColor { didSet { linear = SIMD4(linear: color) } }
    private(set) var linear: SIMD4<Float>

    init(_ color: SKColor) {
        self.color = color
        linear = SIMD4(linear: color)
    }
}

/// Its textures are read upside down: v is 1 at a texture's first row, as it is
/// at the top of a generated plane. Those of one value read their red.
public struct PhysicallyBasedMaterial: Material {
    public typealias FaceCulling = MaterialParameterTypes.FaceCulling
    public typealias Texture = MaterialParameters.Texture

    public struct BaseColor {
        private var worked: WorkedColor
        /// Multiplied by the tint.
        public var texture: PhysicallyBasedMaterial.Texture?

        public var tint: SKColor {
            get { worked.color }
            set { worked.color = newValue }
        }
        var linear: SIMD3<Float> { worked.linear.xyz }
        var alpha: Float { worked.linear.w }

        public init(tint: SKColor = .white, texture: PhysicallyBasedMaterial.Texture? = nil) {
            worked = WorkedColor(tint)
            self.texture = texture
        }

        public init(_ value: CustomMaterial.BaseColor) { self.init(tint: value.tint, texture: value.texture.map { .init($0.resource) }) }
    }

    public struct EmissiveColor {
        private var worked: WorkedColor
        /// Whichever is the brighter of it and the colour shows, channel by
        /// channel.
        public var texture: PhysicallyBasedMaterial.Texture?

        public var color: SKColor {
            get { worked.color }
            set { worked.color = newValue }
        }
        var linear: SIMD3<Float> { worked.linear.xyz }

        public init(color: SKColor = .black, texture: PhysicallyBasedMaterial.Texture? = nil) {
            worked = WorkedColor(color)
            self.texture = texture
        }

        public init(_ value: CustomMaterial.EmissiveColor) { self.init(color: value.color, texture: value.texture.map { .init($0.resource) }) }
    }

    public struct Metallic: ExpressibleByFloatLiteral {
        public var scale: Float
        public var texture: PhysicallyBasedMaterial.Texture?

        public init(scale: Float = 1, texture: PhysicallyBasedMaterial.Texture? = nil) { (self.scale, self.texture) = (scale, texture) }
        public init(floatLiteral value: Float) { self.init(scale: value) }
        public init(_ value: CustomMaterial.Metallic) { self.init(scale: value.scale, texture: value.texture.map { .init($0.resource) }) }
    }

    public struct Roughness: ExpressibleByFloatLiteral {
        public var scale: Float
        public var texture: PhysicallyBasedMaterial.Texture?

        public init(scale: Float = 1, texture: PhysicallyBasedMaterial.Texture? = nil) { (self.scale, self.texture) = (scale, texture) }
        public init(floatLiteral value: Float) { self.init(scale: value) }
        public init(_ value: CustomMaterial.Roughness) { self.init(scale: value.scale, texture: value.texture.map { .init($0.resource) }) }
    }

    /// 0.5 reflects 4% of light head on, which most things that aren't metal
    /// do.
    public struct Specular: ExpressibleByFloatLiteral {
        public var scale: Float
        public var texture: PhysicallyBasedMaterial.Texture?

        public init(scale: Float = 1, texture: PhysicallyBasedMaterial.Texture? = nil) { (self.scale, self.texture) = (scale, texture) }
        public init(floatLiteral value: Float) { self.init(scale: value) }
        public init(_ value: CustomMaterial.Specular) { self.init(scale: value.scale, texture: value.texture.map { .init($0.resource) }) }
    }

    public struct Opacity: ExpressibleByFloatLiteral, Hashable {
        public var scale: Float
        public var texture: PhysicallyBasedMaterial.Texture?

        public init(scale: Float = 1, texture: PhysicallyBasedMaterial.Texture? = nil) { (self.scale, self.texture) = (scale, texture) }
        public init(floatLiteral value: Float) { self.init(scale: value) }
        public init(_ value: CustomMaterial.Opacity) { self.init(scale: value.scale, texture: value.texture.map { .init($0.resource) }) }

        public func hash(into hasher: inout Hasher) { hasher.combine(scale) }
    }

    /// How far the surface leans, from its x and its y. The mesh needs
    /// bitangents.
    public struct Normal {
        public var texture: PhysicallyBasedMaterial.Texture?
        public init(texture: PhysicallyBasedMaterial.Texture? = nil) { self.texture = texture }
        public init(_ value: CustomMaterial.Normal) { texture = value.texture.map { .init($0.resource) } }
    }

    /// How much of an environment's light gets to it. No other's asks.
    public struct AmbientOcclusion {
        public var texture: PhysicallyBasedMaterial.Texture?
        public init(texture: PhysicallyBasedMaterial.Texture? = nil) { self.texture = texture }
        public init(_ value: CustomMaterial.AmbientOcclusion) { texture = value.texture.map { .init($0.resource) } }
    }

    public enum Blending: Hashable {
        case opaque
        case transparent(opacity: PhysicallyBasedMaterial.Opacity)

        public init(blending value: CustomMaterial.Blending) {
            self = if case let .transparent(opacity) = value { .transparent(opacity: Opacity(opacity)) } else { .opaque }
        }

        var texture: PhysicallyBasedMaterial.Texture? {
            if case let .transparent(opacity) = self { opacity.texture } else { nil }
        }
    }

    public var baseColor = BaseColor() { didSet { link() } }
    public var metallic = Metallic(scale: 0) { didSet { link() } }
    public var roughness = Roughness(scale: 1) { didSet { link() } }
    public var specular = Specular(scale: 0.5) { didSet { link() } }
    public var emissiveColor = EmissiveColor() { didSet { link() } }
    public var emissiveIntensity: Float = 1
    public var normal = Normal() { didSet { link() } }
    public var ambientOcclusion = AmbientOcclusion() { didSet { link() } }
    public var blending = Blending.opaque { didSet { link() } }
    /// Where the opacity isn't over it nothing is drawn; the rest isn't seen
    /// through.
    public var opacityThreshold: Float?
    public var faceCulling = FaceCulling.back
    public var readsDepth = true
    public var writesDepth = true
    private var textures: SurfaceTextures?

    public init() {}

    private mutating func link() {
        SurfaceTextures.update(&textures, [
            .baseColor: baseColor.texture, .emissiveColor: emissiveColor.texture, .roughness: roughness.texture, .metallic: metallic.texture,
            .specular: specular.texture, .normal: normal.texture, .ambientOcclusion: ambientOcclusion.texture, .opacity: blending.texture,
        ])
    }

    public var _surface: SurfaceDescription {
        var surface = SurfaceDescription()
        surface.baseColor = baseColor.linear
        surface.emissive = emissiveColor.linear * emissiveIntensity
        surface.emissiveIntensity = emissiveIntensity
        surface.roughness = roughness.scale
        surface.metallic = metallic.scale
        surface.specular = specular.scale
        surface.set(blending, alpha: baseColor.alpha, threshold: opacityThreshold)
        surface.textures = textures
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
    public typealias Texture = PhysicallyBasedMaterial.Texture
    public typealias FaceCulling = MaterialParameterTypes.FaceCulling

    public var color = BaseColor() { didSet { SurfaceTextures.update(&textures, [.baseColor: color.texture]) } }
    public var roughness: MaterialScalarParameter = 1
    public var metallic: MaterialScalarParameter = 0
    public var faceCulling = FaceCulling.back
    public var readsDepth = true
    public var writesDepth = true
    private var textures: SurfaceTextures?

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
        surface.set(color.alpha < 1 ? .transparent(opacity: 1.0) : .opaque, alpha: color.alpha, threshold: nil)
        surface.textures = textures
        surface.baseColor = color.linear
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
    public typealias Texture = PhysicallyBasedMaterial.Texture
    public typealias Blending = PhysicallyBasedMaterial.Blending
    public typealias FaceCulling = MaterialParameterTypes.FaceCulling

    public var color = BaseColor() { didSet { link() } }
    public var blending = Blending.opaque { didSet { link() } }
    public var opacityThreshold: Float?
    public var faceCulling = FaceCulling.back
    public var readsDepth = true
    public var writesDepth = true
    private var isToneMapped = true
    private var textures: SurfaceTextures?

    public init() {}

    public init(applyPostProcessToneMap: Bool) { isToneMapped = applyPostProcessToneMap }

    public init(color: SKColor) { self.color = BaseColor(tint: color) }

    public init(color: SKColor, applyPostProcessToneMap: Bool) {
        self.init(color: color)
        isToneMapped = applyPostProcessToneMap
    }

    public init(texture: TextureResource) {
        color.texture = .init(texture)
        link()
    }

    private mutating func link() { SurfaceTextures.update(&textures, [.baseColor: color.texture, .opacity: blending.texture]) }

    public var _surface: SurfaceDescription {
        var surface = SurfaceDescription()
        surface.shading = .unlit
        surface.baseColor = color.linear
        surface.set(blending, alpha: color.alpha, threshold: opacityThreshold)
        surface.textures = textures
        surface.culling = faceCulling.resolved
        surface.readsDepth = readsDepth
        surface.writesDepth = writesDepth
        surface.isToneMapped = isToneMapped
        return surface
    }
}
#endif
