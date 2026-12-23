#if SPRITEKIT_SHIM
import SpriteKitShim

/// What an entity looks like: a mesh, and a material for each index its parts
/// name.
public struct ModelComponent: Component {
    public var mesh: MeshResource
    /// Too few, and the parts left over are drawn magenta.
    public var materials: [any Material] { didSet { surfaces = Self.surfaces(of: materials) } }
    /// Added to every side of the mesh's box when deciding whether it is in
    /// view: for a shader that moves vertices.
    public var boundsMargin: Float = 0
    /// One for each of the materials.
    private(set) var surfaces: [DrawnSurface]

    public init(mesh: MeshResource, materials: [any Material]) {
        self.mesh = mesh
        self.materials = materials
        surfaces = Self.surfaces(of: materials)
    }

    private static func surfaces(of materials: [any Material]) -> [DrawnSurface] { materials.map { DrawnSurface($0._surface) } }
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
