import Foundation
import Testing
import SpriteKitShim
@testable import PlatformLayout

struct LayoutTests {
    private let room = rect(-100, -200, 200, 400)

    private func nodes(_ count: Int) -> [SKNode] {
        (0..<count).map { _ in SKNode() }
    }

    @Test func aColumnStacksTopDownGapsApartInTheMiddle() {
        let (a, b, c) = (SKNode(), SKNode(), SKNode())
        let column = Layout.column([
            .node(a, size: sz(40, 20)),
            .node(b, size: sz(60, 40)),
            .node(c, size: sz(20, 20)),
        ], gap: 10)
        #expect(column.size == sz(60, 100))
        column.place(in: room)
        #expect(a.position == pt(0, 40))
        #expect(b.position == pt(0, 0))
        #expect(c.position == pt(0, -40))
    }

    @Test func aSpaceStandsInForTheGap() {
        let (a, b, c) = (SKNode(), SKNode(), SKNode())
        let column = Layout.column([
            .node(a, size: sz(20)),
            .space(30),
            .node(b, size: sz(20)),
            .node(c, size: sz(20)),
        ], gap: 10)
        #expect(column.size.height == 20 * 3 + 30 + 10 as CGFloat)
        column.place(in: room)
        #expect(a.position.y - b.position.y == 50)
        #expect(b.position.y - c.position.y == 30)
    }

    @Test func aColumnAlignsItsItemsAcross() {
        let (a, b) = (SKNode(), SKNode())
        let column = Layout.column([
            .node(a, size: sz(40, 20)),
            .node(b, size: sz(100, 20)),
        ], align: .leading)
        column.aligned(.left, .top).place(in: room, direction: .leftToRight)
        #expect(a.position == pt(-80, 190))
        #expect(b.position == pt(-50, 170))
        column.aligned(.left, .top).place(in: room, direction: .rightToLeft)
        #expect(a.position == pt(-20, 190))
        #expect(b.position == pt(-50, 170))
    }

    @Test func aRowRunsFromTheLeadingEdge() {
        let items = nodes(3)
        let row = Layout.row(items.map { .node($0, size: sz(20)) }, gap: 10)
        #expect(row.size == sz(80, 20))
        row.place(in: room, direction: .leftToRight)
        #expect(items.map(\.position.x) == [-30, 0, 30])
        row.place(in: room, direction: .rightToLeft)
        #expect(items.map(\.position.x) == [30, 0, -30])
    }

    @Test func aRowAlignsItsItemsUpAndDown() {
        let (a, b) = (SKNode(), SKNode())
        Layout.row([
            .node(a, size: sz(20, 10)),
            .node(b, size: sz(20, 30)),
        ], align: .top).place(in: rect(0, 0, 40, 30), direction: .leftToRight)
        #expect(a.position == pt(10, 25))
        #expect(b.position == pt(30, 15))
    }

    /// Spacers at both ends and between: the same gap between the items
    /// and at the edges.
    @Test func spacersSpreadARowEvenly() {
        let (a, b) = (SKNode(), SKNode())
        Layout.row([
            .spacer(),
            .node(a, size: sz(40)),
            .spacer(),
            .node(b, size: sz(100)),
            .spacer(),
        ]).place(in: rect(0, 0, 200, 100), direction: .leftToRight)
        let gap: CGFloat = (200 - 140) / 3
        #expect(a.position.x == gap + 20)
        #expect(b.position.x == gap * 2 + 40 + 50)
    }

    @Test func spacersShareByWeight() {
        let (a, b) = (SKNode(), SKNode())
        Layout.column([
            .node(a, size: sz(20)),
            .spacer(),
            .node(b, size: sz(20)),
            .spacer(0.5),
            .spacer(),
        ]).place(in: rect(0, 0, 20, 140))
        // 100 spare: 40, 20, 40.
        #expect(a.position.y == 130)
        #expect(b.position.y == 70)
    }

    @Test func scaledSpacesGrowTogetherUpToTheirMost() {
        let (a, b, c) = (SKNode(), SKNode(), SKNode())
        let column = Layout.column([
            .node(a, size: sz(20)),
            .space(10, scales: 0.5...1.5),
            .node(b, size: sz(20)),
            .space(20, scales: 0.5...1.5),
            .node(c, size: sz(20)),
        ])
        // 15 spare of the 30 the spaces could take: half again as much.
        column.place(in: rect(0, 0, 20, 105))
        #expect(a.position.y - b.position.y == 20 + 15 as CGFloat)
        #expect(b.position.y - c.position.y == 20 + 30 as CGFloat)
        // Past their most, they stop, and the column stands in the middle.
        column.place(in: rect(0, 0, 20, 300))
        #expect(a.position.y - b.position.y == 20 + 15 as CGFloat)
        #expect(a.position.y == 150 + (60 + 45) / 2 - 10 as CGFloat)
    }

    @Test func scaledSpacesGiveBackRoomDownToTheirLeast() {
        let (a, b, c) = (SKNode(), SKNode(), SKNode())
        let column = Layout.column([
            .node(a, size: sz(20)),
            .space(10, scales: 0.5...1.5),
            .node(b, size: sz(20)),
            .space(20, scales: 0.5...1.5),
            .node(c, size: sz(20)),
        ])
        column.place(in: rect(0, 0, 20, 81))
        #expect(abs(a.position.y - b.position.y - (20 + 7)) < 1e-9)
        #expect(abs(b.position.y - c.position.y - (20 + 14)) < 1e-9)
        column.place(in: rect(0, 0, 20, 10))
        #expect(a.position.y - b.position.y == 20 + 5 as CGFloat)
    }

    @Test func aGridFillsRowsFromTheLeadingTopCorner() {
        let items = nodes(5)
        let grid = Layout.grid(items.map { .node($0, size: sz(20, 10)) }, columns: 2, gap: sz(10, 5))
        #expect(grid.size == sz(50, 40))
        grid.place(in: rect(0, 0, 50, 40), direction: .leftToRight)
        #expect(items.map(\.position) == [pt(10, 35), pt(40, 35), pt(10, 20), pt(40, 20), pt(10, 5)])
        grid.place(in: rect(0, 0, 50, 40), direction: .rightToLeft)
        #expect(items.map(\.position) == [pt(40, 35), pt(10, 35), pt(40, 20), pt(10, 20), pt(40, 5)])
    }

    @Test func paddingKeepsRoomByReadingDirection() {
        let a = SKNode()
        let item = Layout.node(a, size: sz(20)).padding(top: 10, leading: 30).aligned(.leading, .top)
        #expect(item.size == sz(50, 30))
        item.place(in: rect(0, 0, 100, 100), direction: .leftToRight)
        #expect(a.position == pt(40, 80))
        item.place(in: rect(0, 0, 100, 100), direction: .rightToLeft)
        #expect(a.position == pt(60, 80))
    }

    @Test func frameAsksForOtherRoom() {
        let (a, b) = (SKNode(), SKNode())
        Layout.row([
            .node(a, size: sz(20)).frame(width: 60),
            .node(b, size: sz(20)),
        ]).place(in: rect(0, 0, 80, 20), direction: .leftToRight)
        #expect(a.position.x == 30)
        #expect(b.position.x == 70)
    }

    @Test func anOverlayPlacesEachInTheSameRoom() {
        let (back, card) = (SKSpriteNode(color: .black, size: .zero), SKNode())
        Layout.overlay([
            .custom { back.size = $0.size; back.position = pt($0.midX, $0.midY) },
            .node(card, size: sz(100, 60)).aligned(.center, .bottom),
        ]).place(in: room)
        #expect(back.size == room.size)
        #expect(back.position == pt(0, 0))
        #expect(card.position == pt(0, -170))
    }

    @Test func aNodeStandsByItsAnchorReadAsItsPlaced() {
        let sprite = SKSpriteNode(color: .black, size: sz(20))
        let item = Layout.node(sprite, size: sz(20))
        sprite.anchorPoint = pt(0, 1)
        item.place(in: rect(0, 0, 20, 20))
        #expect(sprite.position == pt(0, 20))
        let block = SKNode()
        Layout.node(block, size: sz(40, 20), anchor: pt(0.5, 1)).place(in: rect(0, 0, 40, 20))
        #expect(block.position == pt(20, 20))
    }

    /// The alignment modes are read as the label's placed, so setting them
    /// after building the layout still counts.
    @Test func aLabelStandsByItsAlignmentModes() {
        let label = SKLabelNode()
        let item = Layout.label(label, size: sz(60, 20))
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
        Layout.column([
            .node(title, size: sz(20)),
            Layout.row([
                .node(first, size: sz(20)),
                .node(second, size: sz(20)),
            ]).direction(.leftToRight),
        ], align: .leading).aligned(.leading, .top).place(in: rect(0, 0, 100, 100), direction: .rightToLeft)
        #expect(title.position == pt(90, 90))
        #expect(first.position == pt(70, 70))
        #expect(second.position == pt(90, 70))
    }

    /// A row gives each item its whole height by default, so a column in
    /// it stretches its spaces to fill.
    @Test func aColumnInARowStretches() {
        let (a, b, board) = (SKNode(), SKNode(), SKNode())
        let panel = Layout.column([
            .node(a, height: 20),
            .space(10, scales: 1...3),
            .node(b, height: 20),
        ])
        Layout.row([panel, .node(board, size: sz(100))], gap: 20)
            .place(in: rect(0, 0, 200, 100), direction: .leftToRight)
        #expect(a.position.y - b.position.y == 20 + 30 as CGFloat)
        #expect(board.position.y == 50)
    }

    @Test func withMovesTheEdgesGiven() {
        #expect(rect(0, 0, 100, 100).with(minY: 20, maxY: 70) == rect(0, 20, 100, 50))
        #expect(rect(0, 0, 100, 100).with(minX: 10) == rect(10, 0, 90, 100))
    }

    @Test func placingLeavesRunningActionsAlone() {
        let a = SKNode()
        a.run(.wait(forDuration: 10), withKey: "pulse")
        Layout.node(a, size: sz(10)).place(in: rect(0, 0, 10, 10))
        #expect(a.action(forKey: "pulse") != nil)
    }
}
