import Foundation
import PlatformCore
import SpriteKitShim
import Testing
@testable import PlatformInput

@MainActor struct PlatformPointerTests {
    private let disc = PointerCursor(image: UIImage(), hotSpot: pt(4, 6))
    private let cross = PointerCursor(image: UIImage(), hotSpot: .zero)

    /// A state and the cursors it has put up, in order.
    private final class Shown {
        let state = PointerState()
        var cursors: [PointerCursor] = []

        init() {
            state.show = { [unowned self] in cursors.append($0) }
        }
    }

    @Test func showsOverTheViewOnly() {
        let shown = Shown()
        shown.state.cursor = disc
        #expect(shown.cursors.isEmpty)
        shown.state.isOverView = true
        shown.state.isOverView = false
        #expect(shown.cursors == [disc, .arrow])
    }

    @Test func changesUnderARestingPointer() {
        let shown = Shown()
        shown.state.isOverView = true
        shown.state.cursor = disc
        shown.state.cursor = cross
        shown.state.cursor = .arrow
        #expect(shown.cursors == [disc, cross, .arrow])
    }

    @Test func theSameCursorAgainDoesNothing() {
        let shown = Shown()
        shown.state.isOverView = true
        shown.state.cursor = disc
        shown.state.cursor = disc
        shown.state.isOverView = true
        #expect(shown.cursors == [disc])
    }

    @Test func theArrowIsBackWhileAnotherAppIsInFront() {
        let shown = Shown()
        shown.state.cursor = disc
        shown.state.isOverView = true
        shown.state.isAppActive = false
        shown.state.cursor = cross
        shown.state.isAppActive = true
        #expect(shown.cursors == [disc, .arrow, cross])
    }

    /// A game that sets no cursor never touches the system's.
    @Test func anArrowIsLeftToTheSystem() {
        let shown = Shown()
        shown.state.isOverView = true
        shown.state.reassert()
        #expect(shown.cursors.isEmpty)
        shown.state.cursor = disc
        shown.state.reassert()
        #expect(shown.cursors == [disc, disc])
    }

    @Test func cursorsAreEqualByWhoMadeThem() {
        let image = UIImage()
        let one = PointerCursor(image: image, hotSpot: .zero)
        #expect(one == one)
        #expect(one != PointerCursor(image: image, hotSpot: .zero))
        #expect(PointerCursor.arrow == .arrow)
    }

    #if targetEnvironment(macCatalyst)
    @Test func theMacsCursorKeepsTheImagesSizeAndScale() throws {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 2
        let image = UIGraphicsImageRenderer(size: sz(24, 20), format: format).image { _ in }
        let system = try #require(PointerCursor(image: image, hotSpot: pt(3, 5)).picture?.system)
        #expect(system.image.size == sz(24, 20))
        #expect(system.image.scale == 2)
        #expect(system.hotSpot == pt(3, 5))
    }

    @Test func aLaterViewTakesOver() {
        let first = UIView(), second = UIView()
        PlatformPointer.attach(to: first)
        #expect(first.gestureRecognizers?.count == 1)
        PlatformPointer.attach(to: second)
        #expect(first.gestureRecognizers?.isEmpty != false)
        #expect(second.gestureRecognizers?.count == 1)
    }
    #endif
}
