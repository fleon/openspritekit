#if SPRITEKIT_SHIM
import SpriteKitShim

/// Data an entity carries, one of each type.
public protocol Component {}

extension Component {
    /// Apple's decodes the type from files by name after this. There are no
    /// such files here, so there is nothing to do.
    public static func registerComponent() {}
}

/// Something a game loads or makes once and shares: a mesh, a texture.
@preconcurrency public protocol Resource: Sendable {}
#endif
