#if SPRITEKIT_SHIM
import SpriteKitShim

public enum CameraFieldOfViewOrientation: Hashable {
    case horizontal
    case vertical
}

/// A camera with no perspective. `scale` is half of what it sees, in metres,
/// along `scaleDirection`.
public struct OrthographicCameraComponent: Component, Equatable {
    public var near: Float = 0.01
    public var far: Float = 1000
    public var scale: Float = 1
    public var scaleDirection: CameraFieldOfViewOrientation = .vertical

    public init() {}
}

public struct PerspectiveCameraComponent: Component, Equatable {
    public var near: Float
    public var far: Float
    public var fieldOfViewInDegrees: Float
    public var fieldOfViewOrientation: CameraFieldOfViewOrientation

    public init(near: Float = 0.01, far: Float = .infinity, fieldOfViewInDegrees: Float = 60, fieldOfViewOrientation: CameraFieldOfViewOrientation = .vertical) {
        self.near = near
        self.far = far
        self.fieldOfViewInDegrees = fieldOfViewInDegrees
        self.fieldOfViewOrientation = fieldOfViewOrientation
    }
}

@preconcurrency @MainActor public protocol HasPerspectiveCamera: HasTransform {}

extension HasPerspectiveCamera {
    public var camera: PerspectiveCameraComponent {
        get { components[PerspectiveCameraComponent.self] ?? PerspectiveCameraComponent() }
        set { components.set(newValue) }
    }
}

@preconcurrency @MainActor public class PerspectiveCamera: Entity, HasPerspectiveCamera {
    public required init() {
        super.init()
        camera = PerspectiveCameraComponent()
    }
}
#endif
