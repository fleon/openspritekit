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
#endif
