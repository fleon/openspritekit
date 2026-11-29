import Foundation
#if SPRITEKIT_SHIM
import SpriteKitShim
#else
import SpriteKit
import UIKit
#endif
@_exported import PlatformCore

/// A screen's arrangement, said once: rows and columns with gaps, grids,
/// overlays, padding and alignment, placed in a rect (one of
/// `SceneLayout`'s, or a card's own) instead of worked out position by
/// position.
///
/// Every item states the room it asks for (`size`), from design tokens or a
/// text block's measured size; nodes are never measured. `place(in:)` sets
/// each node's resting position, once on load and again when the layout
/// changes, never per frame, and leaves running actions alone.
///
/// Rows run from the reading direction's leading edge, and `leading` and
/// `trailing` mirror in a right-to-left language. Nothing grows or wraps
/// except spaces: `space(_:scales:)` and `spacer(_:)` take up or give back
/// a stack's spare room.
///
///     Layout.column([
///         .node(title, size: sz(.titleWidth, .titleHeight), anchor: pt(0.5, 1)),
///         .grid(tiles.map { .node($0, size: .tileSize) }, columns: 2, gap: sz(.tileGap)),
///     ], gap: .listGap)
///     .padding(top: .titleGap)
///     .aligned(.center, .top)
///     .place(in: layout.contentRect)
public struct Layout {
    /// The room the item asks for, padding included.
    public let size: CGSize
    /// How a space stretches along its stack; nil for everything else.
    fileprivate let flex: Flex?
    fileprivate let placer: (CGRect, LayoutDirection) -> Void

    fileprivate init(size: CGSize, flex: Flex? = nil, placer: @escaping (CGRect, LayoutDirection) -> Void) {
        self.size = size
        self.flex = flex
        self.placer = placer
    }

    /// Places the item, and all it holds, in `rect`: an item with nothing
    /// that stretches stands in the middle of it at its own size.
    public func place(in rect: CGRect, direction: LayoutDirection = .current) {
        placer(rect, direction)
    }
}

// MARK: - Direction and alignment

/// Which way a language reads, which way rows run.
public enum LayoutDirection: Equatable, Sendable {
    case leftToRight, rightToLeft

    /// The game's reading direction; set it with the language.
    public nonisolated(unsafe) static var current: LayoutDirection = .leftToRight
}

extension Layout {
    /// Where an item stands across a column, or across its rect.
    public enum Horizontal: Equatable, Sendable {
        /// The side a line of text starts on: left, or right in a
        /// right-to-left language.
        case leading
        case center
        case trailing
        /// Left or right whichever way the language reads (a board, a track).
        case left, right
        /// The whole width.
        case fill
    }

    /// Where an item stands across a row, or up and down its rect.
    public enum Vertical: Equatable, Sendable {
        case top, center, bottom
        /// The whole height.
        case fill
    }

    /// Room kept inside a rect's edges, by reading direction.
    public struct Insets: Equatable, Sendable {
        public var top: CGFloat
        public var leading: CGFloat
        public var bottom: CGFloat
        public var trailing: CGFloat

        public init(top: CGFloat = 0, leading: CGFloat = 0, bottom: CGFloat = 0, trailing: CGFloat = 0) {
            self.top = top
            self.leading = leading
            self.bottom = bottom
            self.trailing = trailing
        }

        public init(_ all: CGFloat) {
            self.init(top: all, leading: all, bottom: all, trailing: all)
        }

        public init(horizontal: CGFloat = 0, vertical: CGFloat = 0) {
            self.init(top: vertical, leading: horizontal, bottom: vertical, trailing: horizontal)
        }
    }
}

extension CGRect {
    /// The rect less `insets`, its leading side on the right in a
    /// right-to-left language.
    public func inset(by insets: Layout.Insets, direction: LayoutDirection = .current) -> CGRect {
        let left = direction == .leftToRight ? insets.leading : insets.trailing
        let right = direction == .leftToRight ? insets.trailing : insets.leading
        return rect(minX + left, minY + insets.bottom, width - left - right, height - insets.top - insets.bottom)
    }

    /// `size` standing in the rect as `horizontal` and `vertical` say (the
    /// rect's own width or height where they `fill`).
    public func aligning(
        _ size: CGSize, _ horizontal: Layout.Horizontal, _ vertical: Layout.Vertical,
        direction: LayoutDirection = .current
    ) -> CGRect {
        let (x, w) = Layout.align(size.width, horizontal, in: minX, width, direction)
        let (y, h) = Layout.align(size.height, vertical, in: minY, height)
        return rect(x, y, w, h)
    }
}

extension CGRect {
    /// The rect with the edges given moved there: the room between two
    /// things, say.
    public func with(minX: CGFloat? = nil, maxX: CGFloat? = nil, minY: CGFloat? = nil, maxY: CGFloat? = nil) -> CGRect {
        let left = minX ?? self.minX, right = maxX ?? self.maxX
        let bottom = minY ?? self.minY, top = maxY ?? self.maxY
        return rect(left, bottom, right - left, top - bottom)
    }
}

extension Layout {
    /// Where `length` starts, and how long it is, along `span` from `start`.
    fileprivate static func align(
        _ length: CGFloat, _ alignment: Layout.Horizontal, in start: CGFloat, _ span: CGFloat,
        _ direction: LayoutDirection
    ) -> (CGFloat, CGFloat) {
        let rightToLeft = direction == .rightToLeft
        switch alignment {
        case .fill: return (start, span)
        case .center: return (start + (span - length) / 2, length)
        case .left: return (start, length)
        case .right: return (start + span - length, length)
        case .leading: return (rightToLeft ? start + span - length : start, length)
        case .trailing: return (rightToLeft ? start : start + span - length, length)
        }
    }

    fileprivate static func align(
        _ length: CGFloat, _ alignment: Layout.Vertical, in start: CGFloat, _ span: CGFloat
    ) -> (CGFloat, CGFloat) {
        switch alignment {
        case .fill: return (start, span)
        case .center: return (start + (span - length) / 2, length)
        case .bottom: return (start, length)
        case .top: return (start + span - length, length)
        }
    }
}

// MARK: - Leaves

extension Layout {
    /// `node`, `size` big, standing in the middle of the room it's given.
    /// Its position goes where `anchor` (a share of `size`) falls: by
    /// default a sprite's anchor point, read as it's placed, else the
    /// middle, as a container node draws round its origin.
    public static func node(_ node: SKNode, size: CGSize, anchor: CGPoint? = nil) -> Layout {
        Layout(size: size) { room, _ in
            let anchor = anchor ?? (node as? SKSpriteNode)?.anchorPoint ?? pt(0.5, 0.5)
            let frame = room.aligning(size, .center, .center)
            node.position = pt(frame.minX + anchor.x * size.width, frame.minY + anchor.y * size.height)
        }
    }

    /// `node` where only its height counts (in a column) or only its width
    /// (in a row).
    public static func node(_ node: SKNode, width: CGFloat = 0, height: CGFloat = 0, anchor: CGPoint? = nil) -> Layout {
        self.node(node, size: sz(width, height), anchor: anchor)
    }

    /// `label`, `size` big, its position where its alignment modes put the
    /// text, read as it's placed (a baseline stands on the foot).
    public static func label(_ label: SKLabelNode, size: CGSize) -> Layout {
        Layout(size: size) { room, _ in
            let x: CGFloat = switch label.horizontalAlignmentMode {
            case .left: 0
            case .right: 1
            default: 0.5
            }
            let y: CGFloat = switch label.verticalAlignmentMode {
            case .center: 0.5
            case .top: 1
            default: 0
            }
            let frame = room.aligning(size, .center, .center)
            label.position = pt(frame.minX + x * size.width, frame.minY + y * size.height)
        }
    }

    /// Asks for `size` and hands `place` the rect it's given, whole: for
    /// what's sized to its room (a backdrop, a card's face) or placed by
    /// rules of its own.
    public static func custom(size: CGSize = .zero, _ place: @escaping (CGRect) -> Void) -> Layout {
        Layout(size: size) { room, _ in place(room) }
    }

    /// `length` of room along a stack, in place of its gap.
    public static func space(_ length: CGFloat) -> Layout {
        Layout(size: sz(length), flex: Flex(natural: length, minimum: length, maximum: length, weight: 0)) { _, _ in }
    }

    /// `length` of room along a stack that grows to fill the stack's spare
    /// room, or gives it back where it's short, by a factor within
    /// `scales`. A stack's scaled spaces keep their proportions.
    public static func space(_ length: CGFloat, scales: ClosedRange<CGFloat>) -> Layout {
        Layout(
            size: sz(length),
            flex: Flex(natural: length, minimum: length * scales.lowerBound, maximum: length * scales.upperBound, weight: length)
        ) { _, _ in }
    }

    /// Room that takes a share of a stack's spare room, `weight` against
    /// the stack's other spacers: spacers at both ends and between spread a
    /// row evenly. Never less than `minimum`.
    public static func spacer(_ weight: CGFloat = 1, minimum: CGFloat = 0) -> Layout {
        Layout(size: sz(minimum), flex: Flex(natural: minimum, minimum: minimum, maximum: .infinity, weight: weight)) { _, _ in }
    }
}

// MARK: - Containers

extension Layout {
    /// `items` top down, `gap` apart (a space between two stands in for the
    /// gap), each standing across the column as `align` says: by default
    /// given the column's whole width, in the middle of which an item that
    /// doesn't stretch stands.
    public static func column(_ items: [Layout], gap: CGFloat = 0, align: Layout.Horizontal = .fill) -> Layout {
        stack(items, vertical: true, gap: gap) { room, size, direction in
            room.aligning(size, align, .fill, direction: direction)
        }
    }

    /// `items` from the leading edge, `gap` apart (a space between two
    /// stands in for the gap), each standing across the row as `align` says:
    /// by default given the row's whole height, so a column in it can
    /// stretch its spaces.
    public static func row(_ items: [Layout], gap: CGFloat = 0, align: Layout.Vertical = .fill) -> Layout {
        stack(items, vertical: false, gap: gap) { room, size, direction in
            room.aligning(size, .fill, align, direction: direction)
        }
    }

    /// `items` one over another in the same rect, as big as the biggest.
    public static func overlay(_ items: [Layout]) -> Layout {
        let size = sz(items.map(\.size.width).max() ?? 0, items.map(\.size.height).max() ?? 0)
        return Layout(size: size) { room, direction in
            for item in items { item.placer(room, direction) }
        }
    }

    /// `items` in `columns` across, filled a row at a time from the leading
    /// top corner, each cell as big as the biggest item and `gap` apart
    /// (across, then down). A short last row starts at the leading edge.
    public static func grid(_ items: [Layout], columns: Int, gap: CGSize = .zero) -> Layout {
        let columns = max(1, columns)
        let cell = sz(items.map(\.size.width).max() ?? 0, items.map(\.size.height).max() ?? 0)
        let across = min(columns, items.count)
        let rows = (items.count + columns - 1) / columns
        let size = sz(
            CGFloat(across) * cell.width + CGFloat(max(0, across - 1)) * gap.width,
            CGFloat(rows) * cell.height + CGFloat(max(0, rows - 1)) * gap.height)
        return Layout(size: size) { room, direction in
            let frame = room.aligning(size, .center, .center)
            for (index, item) in items.enumerated() {
                let column = CGFloat(index % columns), row = CGFloat(index / columns)
                let fromLeading = column * (cell.width + gap.width)
                let x = direction == .leftToRight ? frame.minX + fromLeading : frame.maxX - fromLeading - cell.width
                let y = frame.maxY - row * (cell.height + gap.height) - cell.height
                item.placer(rect(x, y, cell.width, cell.height), direction)
            }
        }
    }

    /// A row or a column: `slot` stands each item across it, given the
    /// room along it the item takes.
    private static func stack(
        _ items: [Layout], vertical: Bool, gap: CGFloat,
        slot: @escaping (CGRect, CGSize, LayoutDirection) -> CGRect
    ) -> Layout {
        // The gap goes between neighbours unless a space stands there.
        var parts: [Layout] = []
        for item in items {
            if let last = parts.last, gap != 0, last.flex == nil, item.flex == nil { parts.append(.space(gap)) }
            parts.append(item)
        }
        let flexes = parts.map { $0.flex ?? Flex(fixed: vertical ? $0.size.height : $0.size.width) }
        let along = flexes.map(\.natural).reduce(0, +)
        let across = parts.filter { $0.flex == nil }.map { vertical ? $0.size.width : $0.size.height }.max() ?? 0
        let size = vertical ? sz(across, along) : sz(along, across)
        return Layout(size: size) { room, direction in
            let lengths = Flex.lengths(flexes, filling: vertical ? room.height : room.width)
            let total = lengths.reduce(0, +)
            // What's short of filling the room stands in its middle.
            let rightToLeft = !vertical && direction == .rightToLeft
            var cursor = vertical ? room.midY + total / 2 : (rightToLeft ? room.midX + total / 2 : room.midX - total / 2)
            for (part, length) in zip(parts, lengths) {
                let band: CGRect
                if vertical {
                    cursor -= length
                    band = rect(room.minX, cursor, room.width, length)
                } else if rightToLeft {
                    cursor -= length
                    band = rect(cursor, room.minY, length, room.height)
                } else {
                    band = rect(cursor, room.minY, length, room.height)
                    cursor += length
                }
                guard part.flex == nil else { continue }
                part.placer(slot(band, part.size, direction), direction)
            }
        }
    }
}

// MARK: - Modifiers

extension Layout {
    /// Stands the item at its own size in its room, as `horizontal` and
    /// `vertical` say, rather than in the middle (or across the whole of
    /// it, where they `fill`).
    public func aligned(_ horizontal: Layout.Horizontal = .center, _ vertical: Layout.Vertical = .center) -> Layout {
        Layout(size: size, flex: flex) { room, direction in
            placer(room.aligning(size, horizontal, vertical, direction: direction), direction)
        }
    }

    /// Keeps `insets` of room round the item.
    public func padding(_ insets: Layout.Insets) -> Layout {
        let padded = sz(size.width + insets.leading + insets.trailing, size.height + insets.top + insets.bottom)
        return Layout(size: padded) { room, direction in
            placer(room.inset(by: insets, direction: direction), direction)
        }
    }

    public func padding(_ all: CGFloat) -> Layout {
        padding(Layout.Insets(all))
    }

    public func padding(top: CGFloat = 0, leading: CGFloat = 0, bottom: CGFloat = 0, trailing: CGFloat = 0) -> Layout {
        padding(Layout.Insets(top: top, leading: leading, bottom: bottom, trailing: trailing))
    }

    /// Asks for `width` and `height` in place of the item's own (each where
    /// given); the item stands in the middle of what it's then given.
    public func frame(width: CGFloat? = nil, height: CGFloat? = nil) -> Layout {
        Layout(size: sz(width ?? size.width, height ?? size.height)) { room, direction in
            placer(room, direction)
        }
    }

    /// Lays what the item holds out in `direction` whatever the language
    /// (a board, a track): where the item itself stands is still its
    /// parent's to say.
    public func direction(_ direction: LayoutDirection) -> Layout {
        Layout(size: size, flex: flex) { room, _ in placer(room, direction) }
    }
}

// MARK: - Stretching

/// How far a stack's part stretches along it.
nonisolated struct Flex: Equatable {
    var natural: CGFloat
    var minimum: CGFloat
    var maximum: CGFloat
    /// Its share of what's spare or short, against the stack's others.
    var weight: CGFloat

    init(natural: CGFloat, minimum: CGFloat, maximum: CGFloat, weight: CGFloat) {
        self.natural = natural
        self.minimum = minimum
        self.maximum = maximum
        self.weight = weight
    }

    init(fixed length: CGFloat) {
        self.init(natural: length, minimum: length, maximum: length, weight: 0)
    }

    /// Each part's length once they share `room`: what's spare or short
    /// goes by weight to the parts that can still stretch, each kept within
    /// its bounds.
    static func lengths(_ parts: [Flex], filling room: CGFloat) -> [CGFloat] {
        var lengths = parts.map(\.natural)
        var left = room - lengths.reduce(0, +)
        let growing = left > 0
        var open = Set(parts.indices.filter { index in
            let part = parts[index]
            return part.weight > 0 && (growing ? part.maximum > part.natural : part.minimum < part.natural)
        })
        while abs(left) > 1e-9, !open.isEmpty {
            let weights = open.map { parts[$0].weight }.reduce(0, +)
            let share = left / weights
            var clamped = false
            for index in open {
                let part = parts[index]
                let bound = growing ? part.maximum : part.minimum
                let wanted = lengths[index] + share * part.weight
                if growing ? wanted >= bound : wanted <= bound {
                    left -= bound - lengths[index]
                    lengths[index] = bound
                    open.remove(index)
                    clamped = true
                }
            }
            guard !clamped else { continue }
            for index in open { lengths[index] += share * parts[index].weight }
            left = 0
        }
        return lengths
    }
}
