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
}

@preconcurrency @MainActor public protocol HasDirectionalLight: HasTransform {}

extension HasDirectionalLight {
    public var light: DirectionalLightComponent {
        get { components[DirectionalLightComponent.self] ?? DirectionalLightComponent() }
        set { components.set(newValue) }
    }
}

@preconcurrency @MainActor public class DirectionalLight: Entity, HasDirectionalLight {
    public required init() {
        super.init()
        light = DirectionalLightComponent()
    }
}
#endif
