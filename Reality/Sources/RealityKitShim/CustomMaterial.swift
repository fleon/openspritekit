#if SPRITEKIT_SHIM
import SpriteKitShim

public enum CustomMaterialError: Error {
    case geometryModifierFunctionNotFound
    case surfaceShaderFunctionNotFound
    case defaultSurfaceShaderForMaterialNotFound
}

/// A surface the game's own shader describes: `ShaderLibrary.swift`.
///
/// None of its values does anything by itself. The shader reads them, or
/// doesn't.
public struct CustomMaterial: Material {
    public struct SurfaceShader: Hashable, @unchecked Sendable {
        public var name: String
        public var library: any MTLLibrary

        public init(named name: String, in library: any MTLLibrary) { (self.name, self.library) = (name, library) }

        public static func == (lhs: SurfaceShader, rhs: SurfaceShader) -> Bool { lhs.name == rhs.name && lhs.library === rhs.library }

        public func hash(into hasher: inout Hasher) {
            hasher.combine(name)
            hasher.combine(ObjectIdentifier(library))
        }
    }

    /// Moves the mesh's vertices, and changes what they carry, before they are
    /// drawn and wherever they cast.
    public struct GeometryModifier: Hashable, @unchecked Sendable {
        public var name: String
        public var library: any MTLLibrary

        public init(named name: String, in library: any MTLLibrary) { (self.name, self.library) = (name, library) }

        public static func == (lhs: GeometryModifier, rhs: GeometryModifier) -> Bool { lhs.name == rhs.name && lhs.library === rhs.library }

        public func hash(into hasher: inout Hasher) {
            hasher.combine(name)
            hasher.combine(ObjectIdentifier(library))
        }
    }

    public enum LightingModel: Hashable, Sendable {
        case lit
        /// Shows the emissive colour alone.
        case unlit
    }

    public typealias FaceCulling = MaterialParameterTypes.FaceCulling
    public typealias Texture = CustomMaterialTexture

    /// Read as the shader says.
    public struct CustomMaterialTexture {
        public var resource: TextureResource
        public init(_ resource: TextureResource) { self.resource = resource }
        public init(_ texture: MaterialParameters.Texture) { resource = texture.resource }
    }

    public struct BaseColor {
        private var worked: WorkedColor
        public var texture: CustomMaterial.Texture?

        public var tint: SKColor {
            get { worked.color }
            set { worked.color = newValue }
        }
        var linear: SIMD3<Float> { worked.linear.xyz }
        var alpha: Float { worked.linear.w }

        public init(tint: SKColor = .white, texture: CustomMaterial.Texture? = nil) {
            worked = WorkedColor(tint)
            self.texture = texture
        }

        public init(_ value: PhysicallyBasedMaterial.BaseColor) { self.init(tint: value.tint, texture: value.texture.map { .init($0) }) }
    }

    public struct EmissiveColor {
        private var worked: WorkedColor
        public var texture: CustomMaterial.Texture?

        public var color: SKColor {
            get { worked.color }
            set { worked.color = newValue }
        }
        var linear: SIMD3<Float> { worked.linear.xyz }

        public init(color: SKColor = .black, texture: CustomMaterial.Texture? = nil) {
            worked = WorkedColor(color)
            self.texture = texture
        }

        public init(_ value: PhysicallyBasedMaterial.EmissiveColor) { self.init(color: value.color, texture: value.texture.map { .init($0) }) }
    }

    public struct Metallic: ExpressibleByFloatLiteral {
        public var scale: Float
        public var texture: CustomMaterial.Texture?

        public init(scale: Float = 1, texture: CustomMaterial.Texture? = nil) { (self.scale, self.texture) = (scale, texture) }
        public init(floatLiteral value: Float) { self.init(scale: value) }
        public init(_ value: PhysicallyBasedMaterial.Metallic) { self.init(scale: value.scale, texture: value.texture.map { .init($0) }) }
    }

    public struct Roughness: ExpressibleByFloatLiteral {
        public var scale: Float
        public var texture: CustomMaterial.Texture?

        public init(scale: Float = 1, texture: CustomMaterial.Texture? = nil) { (self.scale, self.texture) = (scale, texture) }
        public init(floatLiteral value: Float) { self.init(scale: value) }
        public init(_ value: PhysicallyBasedMaterial.Roughness) { self.init(scale: value.scale, texture: value.texture.map { .init($0) }) }
    }

    public struct Specular: ExpressibleByFloatLiteral {
        public var scale: Float
        public var texture: CustomMaterial.Texture?

        public init(scale: Float = 1, texture: CustomMaterial.Texture? = nil) { (self.scale, self.texture) = (scale, texture) }
        public init(floatLiteral value: Float) { self.init(scale: value) }
        public init(_ value: PhysicallyBasedMaterial.Specular) { self.init(scale: value.scale, texture: value.texture.map { .init($0) }) }
    }

    public struct Opacity: ExpressibleByFloatLiteral, Hashable {
        public var scale: Float
        public var texture: CustomMaterial.Texture?

        public init(scale: Float = 1, texture: CustomMaterial.Texture? = nil) { (self.scale, self.texture) = (scale, texture) }
        public init(floatLiteral value: Float) { self.init(scale: value) }
        public init(_ value: PhysicallyBasedMaterial.Opacity) { self.init(scale: value.scale, texture: value.texture.map { .init($0) }) }

        public static func == (lhs: Opacity, rhs: Opacity) -> Bool { lhs.scale == rhs.scale && lhs.texture?.resource === rhs.texture?.resource }
        public func hash(into hasher: inout Hasher) { hasher.combine(scale) }
    }

    public struct Normal {
        public var texture: CustomMaterial.Texture?
        public init(texture: CustomMaterial.Texture? = nil) { self.texture = texture }
        public init(_ value: PhysicallyBasedMaterial.Normal) { texture = value.texture.map { .init($0) } }
    }

    public struct AmbientOcclusion {
        public var texture: CustomMaterial.Texture?
        public init(texture: CustomMaterial.Texture? = nil) { self.texture = texture }
        public init(_ value: PhysicallyBasedMaterial.AmbientOcclusion) { texture = value.texture.map { .init($0) } }
    }

    /// For whatever the shader makes of it.
    public struct Custom {
        public var value: SIMD4<Float>
        public var texture: CustomMaterial.Texture?
        public init(value: SIMD4<Float> = .init(repeating: 0), texture: CustomMaterial.Texture? = nil) { (self.value, self.texture) = (value, texture) }
    }

    public enum Blending: Hashable {
        case opaque
        /// The shader begins with this opacity times the tint's alpha, and may
        /// set another.
        case transparent(opacity: CustomMaterial.Opacity)

        public init(blending value: PhysicallyBasedMaterial.Blending) {
            self = if case let .transparent(opacity) = value { .transparent(opacity: Opacity(opacity)) } else { .opaque }
        }

        var opacity: Opacity? {
            if case let .transparent(opacity) = self { opacity } else { nil }
        }
    }

    public private(set) var lightingModel: LightingModel
    public var baseColor = BaseColor() { didSet { link() } }
    public var metallic = Metallic(scale: 0) { didSet { link() } }
    public var roughness = Roughness(scale: 1) { didSet { link() } }
    public var specular = Specular(scale: 0.5) { didSet { link() } }
    public var emissiveColor = EmissiveColor() { didSet { link() } }
    public var normal = Normal() { didSet { link() } }
    public var ambientOcclusion = AmbientOcclusion() { didSet { link() } }
    public var custom = Custom() { didSet { link() } }
    /// Answers the tint's alpha for its scale, as Apple's does, whatever scale
    /// it was given. That one counts, and stays when this turns opaque.
    public var blending: Blending {
        get { given.opacity.map { .transparent(opacity: .init(scale: baseColor.alpha, texture: $0.texture)) } ?? .opaque }
        set {
            given = newValue
            if let opacity = newValue.opacity { opacityScale = opacity.scale }
            link()
        }
    }
    private var given = Blending.opaque
    private var opacityScale: Float = 1
    /// Only a number for the shader, which leaves holes with
    /// `discard_fragment()`. As on Apple, `nil` changes nothing.
    public var opacityThreshold: Float? {
        get { threshold }
        set { threshold = newValue ?? threshold }
    }
    private var threshold: Float = 0
    public var faceCulling = FaceCulling.back
    public var readsDepth = true
    public var writesDepth = true
    /// Nil for the standard surface, which only a modifier comes with.
    private var function: SurfaceFunction?
    private var modifier: SurfaceFunction?
    private var textures: SurfaceTextures?

    public init(surfaceShader: CustomMaterial.SurfaceShader, geometryModifier: CustomMaterial.GeometryModifier? = nil, lightingModel: CustomMaterial.LightingModel) throws {
        guard let function = SurfaceFunction.named(surfaceShader.name, in: surfaceShader.library) else { throw CustomMaterialError.surfaceShaderFunctionNotFound }
        self.function = function
        modifier = try geometryModifier.map(Self.function)
        self.lightingModel = lightingModel
    }

    private static func function(of modifier: CustomMaterial.GeometryModifier) throws -> SurfaceFunction {
        guard let function = SurfaceFunction.named(modifier.name, in: modifier.library) else { throw CustomMaterialError.geometryModifierFunctionNotFound }
        return function
    }

    /// Takes over what the other says, but for an emissive colour's intensity
    /// and, as on Apple, an unlit one's threshold and its blending's scale,
    /// whose place the tint's alpha takes.
    public init(from material: any Material, surfaceShader: CustomMaterial.SurfaceShader, geometryModifier: CustomMaterial.GeometryModifier? = nil) throws {
        try self.init(surfaceShader: surfaceShader, geometryModifier: geometryModifier, lightingModel: material._surface.shading == .lit ? .lit : .unlit)
        takeOver(material)
    }

    /// Keeps the other's surface: a shader of the game's own, or what the
    /// values and textures it takes over say. As on Apple that surface is one
    /// of the game's own in all but who wrote it: its shadow is whole even
    /// where it is seen through, its textures' samplers don't count, and an
    /// emissive colour's intensity is 1.
    public init(from material: any Material, geometryModifier: CustomMaterial.GeometryModifier) throws {
        modifier = try Self.function(of: geometryModifier)
        lightingModel = material._surface.shading == .lit ? .lit : .unlit
        function = (material as? CustomMaterial)?.function
        takeOver(material)
    }

    private mutating func takeOver(_ material: any Material) {
        switch material {
        case let material as PhysicallyBasedMaterial:
            baseColor = .init(material.baseColor)
            metallic = .init(material.metallic)
            roughness = .init(material.roughness)
            specular = .init(material.specular)
            emissiveColor = .init(material.emissiveColor)
            normal = .init(material.normal)
            ambientOcclusion = .init(material.ambientOcclusion)
            blending = .init(blending: material.blending)
            opacityThreshold = material.opacityThreshold
        case let material as SimpleMaterial:
            baseColor = .init(material.color)
            metallic = .init(scale: material.metallic.value)
            roughness = .init(scale: material.roughness.value)
            if material._surface.isBlended { blending = .transparent(opacity: 1.0) }
        case let material as UnlitMaterial:
            baseColor = .init(material.color)
            blending = .init(blending: material.blending)
            if blending != .opaque { opacityScale = baseColor.alpha }
        case let material as CustomMaterial:
            let (function, modifier) = (function, modifier)
            self = material
            (self.function, self.modifier) = (function, modifier)
        default: break
        }
        let surface = material._surface
        faceCulling = switch surface.culling { case .none: .none; case .front: .front; case .back: .back }
        readsDepth = surface.readsDepth
        writesDepth = surface.writesDepth
        link()
    }

    private mutating func link() {
        func read(_ texture: CustomMaterial.Texture?) -> MaterialParameters.Texture? { texture.map { .init($0.resource) } }
        SurfaceTextures.update(&textures, [
            .baseColor: read(baseColor.texture), .emissiveColor: read(emissiveColor.texture), .roughness: read(roughness.texture),
            .metallic: read(metallic.texture), .specular: read(specular.texture), .normal: read(normal.texture),
            .ambientOcclusion: read(ambientOcclusion.texture), .opacity: read(given.opacity?.texture), .custom: read(custom.texture),
        ])
    }

    public var _surface: SurfaceDescription {
        var surface = SurfaceDescription()
        surface.shading = lightingModel == .lit ? .lit : .unlit
        surface.function = function
        surface.modifier = modifier
        surface.textures = textures
        surface.custom = custom.value
        surface.baseColor = baseColor.linear
        surface.emissive = emissiveColor.linear
        surface.roughness = roughness.scale
        surface.metallic = metallic.scale
        surface.specular = specular.scale
        surface.isBlended = given != .opaque
        surface.opacity = min(max(opacityScale * baseColor.alpha, 0), 1)
        surface.opacityThreshold = threshold
        surface.culling = faceCulling.resolved
        surface.readsDepth = readsDepth
        surface.writesDepth = writesDepth
        return surface
    }
}
#endif
