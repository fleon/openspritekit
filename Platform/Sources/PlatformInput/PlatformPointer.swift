#if targetEnvironment(macCatalyst)
import AppKit
#endif
import Foundation
import PlatformCore
import SpriteKitShim

/// A picture for the pointer, or the system's arrow. Make each one once and
/// keep it: two made from the same image are two cursors.
public struct PointerCursor: Equatable {
    /// The system's own arrow.
    public static let arrow = PointerCursor(picture: nil)

    let picture: PointerPicture?

    private init(picture: PointerPicture?) {
        self.picture = picture
    }

    /// `image` at its size in points, drawn at its scale (2 for a Retina
    /// screen). `hotSpot` is the point that points, from the image's top
    /// left, in points.
    public init(image: UIImage, hotSpot: CGPoint) {
        self.init(picture: PointerPicture(image: image, hotSpot: hotSpot))
    }

    public static func == (a: PointerCursor, b: PointerCursor) -> Bool {
        a.picture === b.picture
    }
}

/// What a `PointerCursor` draws, and on the Mac the system's cursor for it.
final class PointerPicture {
    let image: UIImage
    let hotSpot: CGPoint

    init(image: UIImage, hotSpot: CGPoint) {
        self.image = image
        self.hotSpot = hotSpot
    }

    #if targetEnvironment(macCatalyst)
    private(set) lazy var system = NSCursor(image: image, hotSpot: hotSpot)
    #endif
}

/// The pointer's picture over the game's view, on the Mac (Catalyst). On
/// every other platform both calls do nothing yet, so a game makes them
/// everywhere without a check.
public enum PlatformPointer {
    static let state = PointerState()

    /// What the pointer shows while it's over the view and the app is in
    /// front; anywhere else it's the system's. Setting it changes a resting
    /// pointer at once, and setting the same one again does nothing.
    public static var cursor: PointerCursor {
        get { state.cursor }
        set { state.cursor = newValue }
    }

    /// Follows the pointer over `view`, the game's. Call it once, as the
    /// view loads; a later view takes over from the one before.
    public static func attach(to view: UIView) {
        #if targetEnvironment(macCatalyst)
        watcher = PointerWatcher(view: view, state: state)
        #endif
    }

    #if targetEnvironment(macCatalyst)
    private static var watcher: PointerWatcher?
    #endif
}

/// Which cursor is up: the game's while the pointer is over its view and
/// the app is in front, else the arrow.
final class PointerState {
    var cursor = PointerCursor.arrow {
        didSet { update() }
    }
    var isOverView = false {
        didSet { update() }
    }
    var isAppActive = true {
        didSet { update() }
    }
    /// Puts a cursor up; the platform's part.
    var show: (PointerCursor) -> Void = { _ in }
    private var shown = PointerCursor.arrow

    private func update() {
        let wanted = isOverView && isAppActive ? cursor : .arrow
        guard wanted != shown else { return }
        shown = wanted
        show(wanted)
    }

    /// Puts the game's cursor up again, should the system have changed it
    /// meanwhile. An arrow is left to the system.
    func reassert() {
        guard shown != .arrow else { return }
        show(shown)
    }
}

#if targetEnvironment(macCatalyst)
/// Tells a `PointerState` where the pointer is, and sets the Mac's cursor.
/// UIKit's own way, `UIPointerInteraction`, leaves the Mac's arrow as it is.
private final class PointerWatcher: NSObject, UIGestureRecognizerDelegate {
    private let state: PointerState
    private let observers = ObserverBag()
    private weak var view: UIView?
    private var hover: UIHoverGestureRecognizer?

    init(view: UIView, state: PointerState) {
        self.state = state
        self.view = view
        super.init()
        state.isOverView = false
        state.show = { ($0.picture?.system ?? .arrow).set() }

        let hover = UIHoverGestureRecognizer(target: self, action: #selector(hovered(_:)))
        hover.delegate = self
        view.addGestureRecognizer(hover)
        self.hover = hover

        // Catalyst posts UIApplication's only as the window leaves the
        // screen, not as another app comes forward: AppKit's say that.
        for (name, isActive) in [("NSApplicationWillResignActiveNotification", false), ("NSApplicationDidBecomeActiveNotification", true)] {
            observers.observe(Notification.Name(name), queue: .main) { [weak state] _ in
                MainActor.assumeIsolated { state?.isAppActive = isActive }
            }
        }
    }

    deinit {
        MainActor.assumeIsolated {
            if let hover { view?.removeGestureRecognizer(hover) }
        }
    }

    @objc private func hovered(_ gesture: UIHoverGestureRecognizer) {
        switch gesture.state {
        case .began, .changed:
            state.isOverView = true
            state.reassert()
        default:
            state.isOverView = false
        }
    }

    func gestureRecognizer(_: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith _: UIGestureRecognizer) -> Bool {
        true
    }
}
#endif
