#if SPRITEKIT_SHIM
import SpriteKitShim

/// What an entity looks like: a mesh, and a material for each index its parts
/// name.
public struct ModelComponent: Component {
    public var mesh: MeshResource
    /// Too few, and the parts left over are drawn magenta.
    public var materials: [any Material]
    /// Added to every side of the mesh's box when deciding whether it is in
    /// view: for a shader that moves vertices.
    public var boundsMargin: Float = 0

    public init(mesh: MeshResource, materials: [any Material]) {
        self.mesh = mesh
        self.materials = materials
    }
}

@preconcurrency @MainActor public protocol HasModel: HasTransform {}

extension HasModel {
    public var model: ModelComponent? {
        get { modelComponent }
        set { modelComponent = newValue }
    }
}

@preconcurrency @MainActor public class ModelEntity: Entity, HasModel {
    public required init() { super.init() }

    public convenience init(mesh: MeshResource, materials: [any Material] = []) {
        self.init()
        model = ModelComponent(mesh: mesh, materials: materials)
    }
}
#endif
