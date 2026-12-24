import Foundation

/// What is drawn behind a view's scene, by a renderer of its own that shares
/// the frame's context and thread: a 3D picture under an interface
/// (`Docs/RealityKit.md`, "One device, one frame"). Not SpriteKit API: on
/// Apple another view stands behind the `SKView`.
///
/// The view needs `allowsTransparency`, and its scene a clear
/// `backgroundColor`, as on Apple.
@MainActor public protocol SKViewBackdrop: AnyObject {
    /// Draws the picture, `elapsed` seconds after the last one. Before the
    /// frame's own target is bound, so it may bind any of its own. `width` and
    /// `height` are the pixels it should have: fewer than the screen's where
    /// the game's render scale says so.
    func render(width: Int, height: Int, elapsed: TimeInterval)

    /// Puts the picture down over the whole of the bound target, which has just
    /// been cleared and whose viewport is set. It leaves the target bound.
    func present()

    /// The view has another now, or none: whatever the screen's size costs in
    /// memory can go. The context is there.
    func wasTakenAway()
}

/// What draws backdrops, and keeps things of its own in the context whether or
/// not a view shows one.
@MainActor public protocol SKViewBackdropDevice: AnyObject {
    /// As each frame begins, with a backdrop or not: frees what nothing holds
    /// any more.
    func sweep()

    /// The context is going, and all that was made in it.
    func contextWillGo()
}

/// Programs built beside the frames, on a thread with a context that shares the
/// frame's, and kept between launches.
public protocol SKViewBackdropPrograms: AnyObject {
    /// Builds one, once.
    func submit(key: String, vertex: String, fragment: String)
    /// Whether it is still to be built.
    func isUnderWay(_ key: String) -> Bool
    /// The program, waited for if it is still to be built, and the caller's
    /// from then on. Nil if it doesn't build.
    func take(_ key: String) -> UInt32?
}

extension SKView {
    /// Installed by the device itself. Nil in a game with nothing in 3D.
    public static var backdropDevice: (any SKViewBackdropDevice)?

    /// The shell's, which starts them the first time a backdrop asks. They last
    /// as long as the context. Nil where programs are built in the frame's.
    public static var backdropPrograms: (() -> (any SKViewBackdropPrograms)?)?
}
