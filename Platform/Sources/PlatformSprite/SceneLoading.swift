import Foundation
import SpriteKitShim

/// A scene a loading screen builds on a background thread before it shows:
/// `load()` does what showing it would otherwise start with, laid out for
/// `plannedLayout` (which `SceneLayout(scene:)` reads while the scene has no
/// view), and `didMove(to:)` loads it if nothing has.
public protocol LoadableScene: SKScene {
    var plannedLayout: SceneLayout? { get set }
    /// Builds what the scene shows, once.
    func load()
}

/// Every scene change fades through black, with the scaling every scene
/// shares; a game's loading screen comes in between through `present`.
public enum TransitionManager {
    /// The scene size for a view of `viewSize` points.
    public static var sceneSize: (_ viewSize: CGSize) -> CGSize = { $0 }
    /// How every scene is scaled into its view.
    public static var scaleMode: SKSceneScaleMode = .aspectFill
    /// How long the fade takes, out and in together.
    public static var duration: TimeInterval = 0.1

    /// Runs as each scene is about to show (a render scale changes then, so
    /// nothing changes size under a scene).
    public static var willPresent: (() -> Void)?

    /// The scenes faded out, kept until no build runs (`BuildGate`): one
    /// freed while a build attaches shaders off the main thread would take
    /// its own off the lights' shared uniforms as the build adds others.
    /// A scene still updates while it fades out (and on the shim, whose
    /// `SKTransition` draws both, while the next fades in too).
    private static var leavingScenes: [SKScene] = []

    /// Whether `scene` is fading out, or has.
    public static func isLeaving(_ scene: SKScene?) -> Bool {
        leavingScenes.contains { $0 === scene }
    }

    /// Shows the loading scene `loading` makes for `destination` at the
    /// view's scene size, which makes and builds the destination's scene and
    /// then shows it.
    public static func present<Destination>(
        _ destination: Destination,
        in view: SKView,
        loading: (_ size: CGSize, _ destination: Destination) -> SKScene
    ) {
        show(loading(sceneSize(view.bounds.size), destination), in: view)
    }

    /// Fades to black and back in on `scene`, sized and scaled as every scene is.
    public static func show(_ scene: SKScene, in view: SKView) {
        let leaving = view.scene
        if let leaving { leavingScenes.append(leaving) }
        #if SPRITEKIT_SHIM
        size(scene, for: view)
        let transition = SKTransition.fade(withDuration: duration)
        transition.pausesIncomingScene = false
        transition.pausesOutgoingScene = false
        view.presentScene(scene, transition: transition)
        Markers.note("scene \(String(describing: type(of: scene)))", in: scene)
        #else
        fadeThroughBlack(to: scene, in: view)
        #endif
        guard let leaving else { return }
        // Once SpriteKit has let it go too.
        DispatchQueue.main.asyncAfter(deadline: .now() + duration * 2) {
            BuildGate.unlessBuilding("leaving \(ObjectIdentifier(leaving))") { leavingScenes.removeAll { $0 === leaving } }
        }
    }

    /// Sizes and scales `scene` as every scene is, as it's about to show.
    private static func size(_ scene: SKScene, for view: SKView) {
        willPresent?()
        scene.scaleMode = scaleMode
        let size = sceneSize(view.bounds.size)
        if scene.size != size { scene.size = size }
    }

    #if !SPRITEKIT_SHIM
    private static let veilName = "TransitionManager.veil"
    private enum ActionKey: String {
        case veilFade = "TransitionManager.veil.fade"
    }
    /// The scene change under way: one made while another fades takes the
    /// fade over from where it got to.
    private static var fade = 0
    /// The last change whose scene has been presented.
    private static var presented = 0
    /// The scene waiting under black for its change to present it: kept as
    /// a leaving scene should a newer change take its place.
    private static var waiting: SKScene?
    /// The scene being presented under black, whose veil starts black.
    private static var presenting: SKScene?

    /// Fades the scene on screen to black under a black sprite of its own,
    /// presents `scene` under another, and fades that away. Each frame
    /// draws one scene, and nothing over the view changes: SpriteKit's own
    /// fade (`SKTransition`), like any view laid over the game's, sets the
    /// rigs' meshes (`RigMeshNode`) drawing as scattered shards for a frame
    /// or two as it starts.
    private static func fadeThroughBlack(to scene: SKScene, in view: SKView) {
        fade += 1
        let id = fade
        // A scene a newer change takes the place of before it showed goes
        // as a leaving scene does, once no build runs.
        if let superseded = waiting, superseded !== scene {
            leavingScenes.append(superseded)
            DispatchQueue.main.asyncAfter(deadline: .now() + duration * 2) {
                BuildGate.unlessBuilding("leaving \(ObjectIdentifier(superseded))") { leavingScenes.removeAll { $0 === superseded } }
            }
        }
        waiting = scene
        guard let leaving = view.scene else {
            reveal(scene, id, in: view)
            return
        }
        let veil = veil(over: leaving, in: view)
        let left = duration / 2 * Double(1 - veil.alpha)
        veil.removeAction(forKey: ActionKey.veilFade)
        veil.run(.sequence([
            .fadeAlpha(to: 1, duration: left),
            .run { MainActor.assumeIsolated { reveal(scene, id, in: view) } },
        ]), withKey: ActionKey.veilFade)
        // On time even if the scene's actions don't run (it paused itself).
        DispatchQueue.main.asyncAfter(deadline: .now() + left + duration / 2) { reveal(scene, id, in: view) }
    }

    /// Presents `scene` under black and fades it in, unless a newer change
    /// made as it joined the view (from its `didMove(to:)`) owns the fade.
    private static func reveal(_ scene: SKScene, _ id: Int, in view: SKView) {
        guard id == fade, presented != id else { return }
        presented = id
        if waiting === scene { waiting = nil }
        size(scene, for: view)
        presenting = scene
        view.presentScene(scene)
        presenting = nil
        Markers.note("scene \(String(describing: type(of: scene)))", in: scene)
        let veil = veil(over: scene, in: view)
        veil.alpha = 1
        guard id == fade else { return }
        veil.removeAction(forKey: ActionKey.veilFade)
        veil.run(.sequence([.fadeOut(withDuration: duration / 2), .removeFromParent()]), withKey: ActionKey.veilFade)
        DispatchQueue.main.asyncAfter(deadline: .now() + duration * 2) { [weak veil] in
            guard id == fade else { return }
            veil?.removeFromParent()
        }
    }

    /// The black sprite over everything `scene` shows in `view`, made clear,
    /// or black over a scene being presented under black: on its camera if
    /// it has one, timed by the clock alone whatever speed the scene runs at.
    private static func veil(over scene: SKScene, in view: SKView) -> SKSpriteNode {
        let parent: SKNode = scene.camera ?? scene
        if let veil = parent.childNode(withName: veilName) as? SKSpriteNode { return veil }
        let corners = [CGPoint.zero, pt(view.bounds.maxX, view.bounds.maxY)]
            .map { parent.convert(scene.convertPoint(fromView: $0), from: scene) }
        let veil = SKSpriteNode(color: .black, size: sz(abs(corners[1].x - corners[0].x) + 2, abs(corners[1].y - corners[0].y) + 2))
        veil.name = veilName
        veil.alpha = scene === presenting ? 1 : 0
        var speed: CGFloat = 1
        var node: SKNode? = parent
        while let current = node {
            speed *= current.speed
            node = current.parent
        }
        veil.speed = speed > 0 ? 1 / speed : 1
        return parent.addChild(veil, z: 1_000_000, at: pt((corners[0].x + corners[1].x) / 2, (corners[0].y + corners[1].y) / 2))
    }
    #endif
}

/// Runs `work`, isolated to the main actor, on the calling thread instead:
/// only for building nodes nothing on screen holds yet, off the main thread
/// (as SpriteKit's own samples load scenes on a background queue): a scene
/// behind a loading screen, or a page before it joins.
public nonisolated func offMainActor<T>(_ work: @MainActor () -> T) -> T {
    BuildGate.hold {
        withoutActuallyEscaping(work) { work in
            unsafeBitCast(work, to: (() -> T).self)()
        }
    }
}

/// SpriteKit locks nothing a shader keeps of the nodes and uniforms it's
/// attached to: a shared uniform set on the main thread while a build off it
/// attaches a shader holding it throws (a collection mutated while
/// enumerated). So builds hold this gate (`offMainActor`, and what's built
/// on the main thread beside them), and updates of shared uniforms skip
/// while one does, catching up once it ends.
public nonisolated enum BuildGate {
    private static let gate = NSLock()
    private static let state = NSLock()
    nonisolated(unsafe) private static var deferred: [String: @MainActor () -> Void] = [:]

    /// Runs `work` holding the gate.
    public static func hold<T>(_ work: () -> T) -> T {
        gate.lock()
        let result = work()
        state.lock()
        gate.unlock()
        let pending = deferred
        deferred = [:]
        state.unlock()
        if !pending.isEmpty {
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    for (key, update) in pending { unlessBuilding(key, update) }
                }
            }
        }
        return result
    }

    /// Runs `work` holding the gate on the main thread; off it, `work` is
    /// part of a build that holds it already.
    public static func onMain<T>(_ work: () -> T) -> T {
        Thread.isMainThread ? hold(work) : work()
    }

    /// Runs `update` now unless a build holds the gate, else once it ends
    /// (the latest `update` for `key`).
    @MainActor public static func unlessBuilding(_ key: String, _ update: @escaping @MainActor () -> Void) {
        state.lock()
        guard gate.try() else {
            deferred[key] = update
            state.unlock()
            return
        }
        state.unlock()
        update()
        gate.unlock()
    }
}
