#if SPRITEKIT_SHIM
import SpriteKitShim

/// Light from far away, along the entity's −z.
public struct DirectionalLightComponent: Component, Equatable {
    public typealias Color = SKColor

    public var color: Color
    /// In lux.
    public var intensity: Float
    public var isRealWorldProxy: Bool

    public init(color: Color = .white, intensity: Float = 2145.7078, isRealWorldProxy: Bool = false) {
        self.color = color
        self.intensity = intensity
        self.isRealWorldProxy = isRealWorldProxy
    }

    /// Set on the light's entity, beside its light: what stands in the light
    /// then shades what is behind it.
    public struct Shadow: Component, Equatable {
        public typealias ShadowMapCullMode = MaterialParameterTypes.FaceCulling

        public enum ShadowProjectionType: Equatable {
            /// A box round the light's −z, from where the light is:
            /// `orthographicScale` wide and high.
            case fixed(zNear: Float = 0.01, zFar: Float = 10, orthographicScale: Float = 1)
            /// Fitted to what the camera sees up to that far. For a perspective
            /// camera: with an orthographic one the map is, as on Apple, so
            /// wide that small things cast nothing.
            case automatic(maximumDistance: Float = 5)
        }

        public var shadowProjection: ShadowProjectionType
        /// How far what is lit is moved off its own surface before it is
        /// looked up, in texels of the map: about 1 for a surface that faces
        /// the light, up to 3.6 for one at a slant.
        public var depthBias: Float
        /// Which sides cast none, whatever the materials say. With none given,
        /// the sides a material doesn't draw.
        public var cullModeOverride: ShadowMapCullMode?

        @available(*, deprecated, message: "Use .shadowProjection = .automatic(maximumDistance:)")
        public var maximumDistance: Float {
            get {
                if case let .automatic(distance) = shadowProjection { return distance }
                return 5
            }
            set { shadowProjection = .automatic(maximumDistance: newValue) }
        }

        public init() { self.init(shadowProjection: .automatic(), depthBias: 1) }

        public init(maximumDistance: Float = 5, depthBias: Float = 1) {
            self.init(shadowProjection: .automatic(maximumDistance: maximumDistance), depthBias: depthBias)
        }

        public init(shadowProjection: ShadowProjectionType, depthBias: Float, cullMode: ShadowMapCullMode? = nil) {
            self.shadowProjection = shadowProjection
            self.depthBias = depthBias
            cullModeOverride = cullMode
        }
    }
}

/// Whether an entity's own model casts shadows. Its children go by theirs.
public struct DynamicLightShadowComponent: Component {
    public var castsShadow: Bool

    public init(castsShadow: Bool) { self.castsShadow = castsShadow }
}

@preconcurrency @MainActor public protocol HasDirectionalLight: HasTransform {}

extension HasDirectionalLight {
    public var light: DirectionalLightComponent {
        get { components[DirectionalLightComponent.self] ?? DirectionalLightComponent() }
        set { components.set(newValue) }
    }

    /// Never nil, as on Apple: with none set, no shadow is cast and this is
    /// what `Shadow()` would be.
    public var shadow: DirectionalLightComponent.Shadow? {
        get { components[DirectionalLightComponent.Shadow.self] ?? DirectionalLightComponent.Shadow() }
        set { components[DirectionalLightComponent.Shadow.self] = newValue }
    }
}

@preconcurrency @MainActor public class DirectionalLight: Entity, HasDirectionalLight {
    public required init() {
        super.init()
        light = DirectionalLightComponent()
    }
}

/// Light from one place in all directions. The entity's scale doesn't count.
public struct PointLightComponent: Component, Equatable {
    public typealias Color = SKColor

    public var color: Color
    /// In lumens.
    public var intensity: Float
    /// How far it goes, in metres. Towards that it is less than it would be.
    public var attenuationRadius: Float
    /// The power of the distance it falls with.
    public var attenuationFalloffExponent: Float

    public init(color: Color = .white, intensity: Float = 26963.76, attenuationRadius: Float = 10, attenuationFalloffExponent: Float = 2) {
        self.color = color
        self.intensity = intensity
        self.attenuationRadius = attenuationRadius
        self.attenuationFalloffExponent = attenuationFalloffExponent
    }

    public init(cgColor: CGColor, intensity: Float = 26963.76, attenuationRadius: Float = 10) {
        #if canImport(Darwin)
        // On a Mac `CGColor` is Apple's own, whose space counts.
        let parts = CGColorSpace(name: CGColorSpace.extendedSRGB).flatMap { cgColor.converted(to: $0, intent: .relativeColorimetric, options: nil) }?.components ?? [0, 0, 0, 1]
        let color = Color(red: parts[0], green: parts[1], blue: parts[2], alpha: parts[3])
        #else
        let color = cgColor
        #endif
        self.init(color: color, intensity: intensity, attenuationRadius: attenuationRadius)
    }
}

/// Light from one place in a cone along the entity's −z.
public struct SpotLightComponent: Component, Equatable {
    public typealias Color = SKColor

    public var color: Color
    /// In lumens.
    public var intensity: Float
    /// From side to side of the cone in which it is all there.
    public var innerAngleInDegrees: Float
    /// And of that past which there is none.
    public var outerAngleInDegrees: Float
    public var attenuationRadius: Float
    public var attenuationFalloffExponent: Float

    public init(
        color: Color = .white, intensity: Float = 6740.94, innerAngleInDegrees: Float = 45, outerAngleInDegrees: Float = 60, attenuationRadius: Float = 10,
        attenuationFalloffExponent: Float = 2
    ) {
        self.color = color
        self.intensity = intensity
        self.innerAngleInDegrees = innerAngleInDegrees
        self.outerAngleInDegrees = outerAngleInDegrees
        self.attenuationRadius = attenuationRadius
        self.attenuationFalloffExponent = attenuationFalloffExponent
    }

    /// Set on the light's entity, beside its light.
    public struct Shadow: Component, Equatable {
        public typealias ShadowMapCullMode = MaterialParameterTypes.FaceCulling

        public enum ShadowClippingPlane: Equatable {
            /// A centimetre off the light, or as far as its light goes.
            case automatic
            case fixed(Float)
        }

        /// As a directional light's.
        public var depthBias: Float = 1
        public var cullModeOverride: ShadowMapCullMode?
        /// What is nearer casts none.
        public var zNear = ShadowClippingPlane.automatic
        /// Nor does what is further. One that ends before what the camera sees
        /// begins is no shadow at all, as on Apple.
        public var zFar = ShadowClippingPlane.automatic

        public init() {}
    }
}

@preconcurrency @MainActor public protocol HasPointLight: HasTransform {}

extension HasPointLight {
    public var light: PointLightComponent {
        get { components[PointLightComponent.self] ?? PointLightComponent() }
        set { components.set(newValue) }
    }
}

@preconcurrency @MainActor public class PointLight: Entity, HasPointLight {
    public required init() {
        super.init()
        light = PointLightComponent()
    }
}

@preconcurrency @MainActor public protocol HasSpotLight: HasTransform {}

extension HasSpotLight {
    public var light: SpotLightComponent {
        get { components[SpotLightComponent.self] ?? SpotLightComponent() }
        set { components.set(newValue) }
    }

    /// Never nil, as a directional light's.
    public var shadow: SpotLightComponent.Shadow? {
        get { components[SpotLightComponent.Shadow.self] ?? SpotLightComponent.Shadow() }
        set { components[SpotLightComponent.Shadow.self] = newValue }
    }
}

@preconcurrency @MainActor public class SpotLight: Entity, HasSpotLight {
    public required init() {
        super.init()
        light = SpotLightComponent()
    }
}
#endif
