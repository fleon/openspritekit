#if SPRITEKIT_SHIM
@_exported import RealityGLES
@_exported import RealityKitShim
import SpriteKitShim

extension RealityBackdrop {
    /// Draws every `RealityRenderer`: there is one context to draw in.
    private static let device = RealityGLRenderer()

    public convenience init(_ renderer: RealityRenderer) {
        self.init(renderer, gl: Self.device)
        buildsBeside = true
    }

    /// Whether the depth of everything is drawn first, and then only what
    /// shows is shaded. It is worth it where much hides much else and shaders
    /// are long. Apple's renderer sees to that itself.
    public static var drawsDepthFirst: Bool {
        get { device.drawsDepthFirst }
        set { device.drawsDepthFirst = newValue }
    }

    /// The view keeps it until it has another, or this one hides.
    public func show(behind view: SKView) {
        if shownBehind !== view { hide() }
        view.allowsTransparency = true
        view.backdrop = self
        shownBehind = view
    }

    /// Frees what it draws into.
    public func hide() {
        defer { shownBehind = nil }
        guard let view = shownBehind, view.backdrop === self else { return }
        view.backdrop = nil
        view.allowsTransparency = false
    }
}
#endif
