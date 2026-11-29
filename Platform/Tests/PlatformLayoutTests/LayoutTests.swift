import Foundation
import Testing
import SpriteKitShim
@testable import PlatformLayout
import PlatformSprite

/// A node that says its own size and where it hangs, as a game's button would.
private final class Badge: SKNode, LayoutSized {
    var layoutSize: CGSize { sz(40, 20) }
    var layoutAnchor: CGPoint? = pt(0, 1)
}

struct LayoutTests {
    private let room = rect(-100, -200, 200, 400)

    private func nodes(_ count: Int) -> [SKNode] {
        (0..<count).map { _ in SKNode() }
    }

    @Test func aColumnStacksTopDownGapsApartInTheMiddle() {
        let (a, b, c) = (SKNode(), SKNode(), SKNode())
        let column = Column(gap: 10) {
            Item(a, size: sz(40, 20))
            Item(b, size: sz(60, 40))
            Item(c, size: sz(20, 20))
        }
        #expect(column.size == sz(60, 100))
        column.place(in: room)
        #expect(a.position == pt(0, 40))
        #expect(b.position == pt(0, 0))
        #expect(c.position == pt(0, -40))
    }

    @Test func aGapItemStandsInForTheStacksGap() {
        let (a, b, c) = (SKNode(), SKNode(), SKNode())
        let column = Column(gap: 10) {
            Item(a, size: sz(20))
            Gap(30)
            Item(b, size: sz(20))
            Item(c, size: sz(20))
        }
        #expect(column.size.height == 20 * 3 + 30 + 10 as CGFloat)
        column.place(in: room)
        #expect(a.position.y - b.position.y == 50)
        #expect(b.position.y - c.position.y == 30)
    }

    @Test func aColumnAlignsItsItemsAcross() {
        let (a, b) = (SKNode(), SKNode())
        let column = Column(align: .leading) {
            Item(a, size: sz(40, 20))
            Item(b, size: sz(100, 20))
        }
        column.aligned(.left, .top).place(in: room, direction: .leftToRight)
        #expect(a.position == pt(-80, 190))
        #expect(b.position == pt(-50, 170))
        column.aligned(.left, .top).place(in: room, direction: .rightToLeft)
        #expect(a.position == pt(-20, 190))
        #expect(b.position == pt(-50, 170))
    }

    @Test func aRowRunsFromTheLeadingEdge() {
        let items = nodes(3)
        let row = Row(gap: 10) {
            for item in items { Item(item, size: sz(20)) }
        }
        #expect(row.size == sz(80, 20))
        row.place(in: room, direction: .leftToRight)
        #expect(items.map(\.position.x) == [-30, 0, 30])
        row.place(in: room, direction: .rightToLeft)
        #expect(items.map(\.position.x) == [30, 0, -30])
    }

    @Test func aRowAlignsItsItemsUpAndDown() {
        let (a, b) = (SKNode(), SKNode())
        Row(align: .top) {
            Item(a, size: sz(20, 10))
            Item(b, size: sz(20, 30))
        }.place(in: rect(0, 0, 40, 30), direction: .leftToRight)
        #expect(a.position == pt(10, 25))
        #expect(b.position == pt(30, 15))
    }

    /// Spacers at both ends and between: the same gap between the items
    /// and at the edges.
    @Test func spacersSpreadARowEvenly() {
        let (a, b) = (SKNode(), SKNode())
        Row {
            Spacer()
            Item(a, size: sz(40))
            Spacer()
            Item(b, size: sz(100))
            Spacer()
        }.place(in: rect(0, 0, 200, 100), direction: .leftToRight)
        let gap: CGFloat = (200 - 140) / 3
        #expect(a.position.x == gap + 20)
        #expect(b.position.x == gap * 2 + 40 + 50)
    }

    @Test func spacersShareByWeight() {
        let (a, b) = (SKNode(), SKNode())
        Column {
            Item(a, size: sz(20))
            Spacer()
            Item(b, size: sz(20))
            Spacer(0.5)
            Spacer()
        }.place(in: rect(0, 0, 20, 140))
        // 100 spare: 40, 20, 40.
        #expect(a.position.y == 130)
        #expect(b.position.y == 70)
    }

    @Test func scaledGapsGrowTogetherUpToTheirMost() {
        let (a, b, c) = (SKNode(), SKNode(), SKNode())
        let column = Column {
            Item(a, size: sz(20))
            Gap(10, scales: 0.5...1.5)
            Item(b, size: sz(20))
            Gap(20, scales: 0.5...1.5)
            Item(c, size: sz(20))
        }
        // 15 spare of the 30 the gaps could take: half again as much.
        column.place(in: rect(0, 0, 20, 105))
        #expect(a.position.y - b.position.y == 20 + 15 as CGFloat)
        #expect(b.position.y - c.position.y == 20 + 30 as CGFloat)
        // Past their most, they stop, and the column stands in the middle.
        column.place(in: rect(0, 0, 20, 300))
        #expect(a.position.y - b.position.y == 20 + 15 as CGFloat)
        #expect(a.position.y == 150 + (60 + 45) / 2 - 10 as CGFloat)
    }

    @Test func scaledGapsGiveBackRoomDownToTheirLeast() {
        let (a, b, c) = (SKNode(), SKNode(), SKNode())
        let column = Column {
            Item(a, size: sz(20))
            Gap(10, scales: 0.5...1.5)
            Item(b, size: sz(20))
            Gap(20, scales: 0.5...1.5)
            Item(c, size: sz(20))
        }
        column.place(in: rect(0, 0, 20, 81))
        #expect(abs(a.position.y - b.position.y - (20 + 7)) < 1e-9)
        #expect(abs(b.position.y - c.position.y - (20 + 14)) < 1e-9)
        column.place(in: rect(0, 0, 20, 10))
        #expect(a.position.y - b.position.y == 20 + 5 as CGFloat)
    }

    @Test func aGridFillsRowsFromTheLeadingTopCorner() {
        let items = nodes(5)
        let grid = Tiles(columns: 2, gap: sz(10, 5)) {
            for item in items { Item(item, size: sz(20, 10)) }
        }
        #expect(grid.size == sz(50, 40))
        grid.place(in: rect(0, 0, 50, 40), direction: .leftToRight)
        #expect(items.map(\.position) == [pt(10, 35), pt(40, 35), pt(10, 20), pt(40, 20), pt(10, 5)])
        grid.place(in: rect(0, 0, 50, 40), direction: .rightToLeft)
        #expect(items.map(\.position) == [pt(40, 35), pt(10, 35), pt(40, 20), pt(10, 20), pt(40, 5)])
    }

    @Test func paddingKeepsRoomByReadingDirection() {
        let a = SKNode()
        let item = Item(a, size: sz(20)).padding(top: 10, leading: 30).aligned(.leading, .top)
        #expect(item.size == sz(50, 30))
        item.place(in: rect(0, 0, 100, 100), direction: .leftToRight)
        #expect(a.position == pt(40, 80))
        item.place(in: rect(0, 0, 100, 100), direction: .rightToLeft)
        #expect(a.position == pt(60, 80))
    }

    @Test func frameAsksForOtherRoom() {
        let (a, b) = (SKNode(), SKNode())
        Row {
            Item(a, size: sz(20)).frame(width: 60)
            Item(b, size: sz(20))
        }.place(in: rect(0, 0, 80, 20), direction: .leftToRight)
        #expect(a.position.x == 30)
        #expect(b.position.x == 70)
    }

    @Test func anOverlayPlacesEachInTheSameRoom() {
        let (back, card) = (SKSpriteNode(color: .black, size: .zero), SKNode())
        Overlay {
            Item { back.size = $0.size; back.position = pt($0.midX, $0.midY) }
            Item(card, size: sz(100, 60)).aligned(.center, .bottom)
        }.place(in: room)
        #expect(back.size == room.size)
        #expect(back.position == pt(0, 0))
        #expect(card.position == pt(0, -170))
    }

    @Test func aNodeStandsByItsAnchorReadAsItsPlaced() {
        let sprite = SKSpriteNode(color: .black, size: sz(20))
        let item = Item(sprite, size: sz(20))
        sprite.anchorPoint = pt(0, 1)
        item.place(in: rect(0, 0, 20, 20))
        #expect(sprite.position == pt(0, 20))
        let block = SKNode()
        Item(block, size: sz(40, 20), anchor: pt(0.5, 1)).place(in: rect(0, 0, 40, 20))
        #expect(block.position == pt(20, 20))
    }

    /// The alignment modes are read as the label's placed, so setting them
    /// after building the layout still counts.
    @Test func aLabelStandsByItsAlignmentModes() {
        let label = SKLabelNode()
        let item = Item(label, size: sz(60, 20))
        label.horizontalAlignmentMode = .left
        label.verticalAlignmentMode = .top
        item.place(in: rect(0, 0, 60, 20))
        #expect(label.position == pt(0, 20))
        label.horizontalAlignmentMode = .right
        label.verticalAlignmentMode = .baseline
        item.place(in: rect(0, 0, 60, 20))
        #expect(label.position == pt(60, 0))
    }

    /// A subtree kept left to right lays its own items out that way, but
    /// stands where its right-to-left parent puts it.
    @Test func aFixedDirectionKeepsItsContentsNotItsPlace() {
        let (title, first, second) = (SKNode(), SKNode(), SKNode())
        Column(align: .leading) {
            Item(title, size: sz(20))
            Row {
                Item(first, size: sz(20))
                Item(second, size: sz(20))
            }.direction(.leftToRight)
        }.aligned(.leading, .top).place(in: rect(0, 0, 100, 100), direction: .rightToLeft)
        #expect(title.position == pt(90, 90))
        #expect(first.position == pt(70, 70))
        #expect(second.position == pt(90, 70))
    }

    /// A row gives each item its whole height by default, so a column in
    /// it stretches its gaps to fill.
    @Test func aColumnInARowStretches() {
        let (a, b, board) = (SKNode(), SKNode(), SKNode())
        let panel = Column {
            Item(a, height: 20)
            Gap(10, scales: 1...3)
            Item(b, height: 20)
        }
        Row(gap: 20) {
            panel
            Item(board, size: sz(100))
        }.place(in: rect(0, 0, 200, 100), direction: .leftToRight)
        #expect(a.position.y - b.position.y == 20 + 30 as CGFloat)
        #expect(board.position.y == 50)
    }

    @Test func withMovesTheEdgesGiven() {
        #expect(rect(0, 0, 100, 100).with(minY: 20, maxY: 70) == rect(0, 20, 100, 50))
        #expect(rect(0, 0, 100, 100).with(minX: 10) == rect(10, 0, 90, 100))
    }

    @Test func aStackTakesConditionsAndLoops() {
        let items = nodes(3)
        let showsFirst = false
        let column = Column {
            if showsFirst { Item(SKNode(), size: sz(100)) }
            for item in items { Item(item, size: sz(10)) }
            if let last = items.last { Item(last, size: sz(10)) } else { Gap(50) }
        }
        #expect(column.size == sz(10, 40))
    }

    /// `Item(node)` takes a `LayoutSized` node's size, and its anchor as
    /// it's placed; a size given wins.
    @Test func aSizedNodeNeedsNoSize() {
        let badge = Badge()
        let item = Item(badge)
        #expect(item.size == sz(40, 20))
        badge.layoutAnchor = pt(0.5, 0.5)
        item.place(in: rect(0, 0, 40, 20))
        #expect(badge.position == pt(20, 10))
        badge.layoutAnchor = pt(0, 1)
        Item(badge, height: 30).place(in: rect(0, 0, 0, 30))
        #expect(badge.position == pt(0, 30))
    }

    #if canImport(UIKit)
    /// A text block asks for its measured lines and hangs by its alignment
    /// from its top, or from its first baseline that far below it.
    @Test func aTextBlockKnowsItsSize() {
        for anchor in [TextBlockNode.Anchor.top, .firstBaseline] {
            let block = TextBlockNode(
                "Two words", maxWidth: 1000, font: .systemFont(ofSize: 20), color: .white,
                alignment: .left, anchor: anchor)
            let item = Item(block)
            #expect(item.size == sz(block.width, block.height))
            item.place(in: rect(0, 0, block.width, block.height))
            #expect(abs(block.position.x) < 1e-9)
            #expect(abs(block.position.y + block.topAboveOrigin - block.height) < 1e-9)
            #expect((anchor == .top) == (block.topAboveOrigin == 0))
        }
    }
    #endif

    @Test func placingLeavesRunningActionsAlone() {
        let a = SKNode()
        a.run(.wait(forDuration: 10), withKey: "pulse")
        Item(a, size: sz(10)).place(in: rect(0, 0, 10, 10))
        #expect(a.action(forKey: "pulse") != nil)
    }
}
