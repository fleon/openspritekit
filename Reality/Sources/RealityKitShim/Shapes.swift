#if SPRITEKIT_SHIM
import Foundation
import SpriteKitShim

/// A solid, or a mesh's surface, that rays are tried against.
@preconcurrency @MainActor public class ShapeResource: Resource, Hashable {
    nonisolated enum Form: Sendable {
        case ball(radius: Float)
        /// Upright: half of the line in its middle, and how far round it.
        case capsule(half: Float, radius: Float)
        case box(half: SIMD3<Float>)
        case convex(ConvexHull)
        case mesh(TriangleTree)
    }

    nonisolated let form: Form
    /// Where the form is in the shape.
    nonisolated let turn: simd_float3x3
    nonisolated let place: SIMD3<Float>
    nonisolated public let bounds: BoundingBox
    /// How far from the entity's own middle it reaches.
    nonisolated let reach: Float

    nonisolated init(_ form: Form, turn: simd_float3x3 = matrix_identity_float3x3, place: SIMD3<Float> = .zero) {
        self.form = form
        self.turn = turn
        self.place = place
        bounds = form.bounds(turn, place)
        let far = pointwiseMax(SIMD3(abs(bounds.min.x), abs(bounds.min.y), abs(bounds.min.z)), SIMD3(abs(bounds.max.x), abs(bounds.max.y), abs(bounds.max.z)))
        reach = length(far)
    }

    nonisolated public static func == (lhs: ShapeResource, rhs: ShapeResource) -> Bool { lhs === rhs }
    nonisolated public func hash(into hasher: inout Hasher) { hasher.combine(ObjectIdentifier(self)) }

    /// The least and the most that half a side or a radius is, as Apple's.
    private nonisolated static let least: Float = 0.001, most: Float = 1e6

    public static func generateBox(size: SIMD3<Float>) -> ShapeResource {
        ShapeResource(.box(half: pointwiseMin(pointwiseMax(size * 0.5, SIMD3(repeating: least)), SIMD3(repeating: most))))
    }
    public static func generateBox(width: Float, height: Float, depth: Float) -> ShapeResource { generateBox(size: SIMD3(width, height, depth)) }
    public static func generateSphere(radius: Float) -> ShapeResource { ShapeResource(.ball(radius: min(max(radius, least), most))) }

    /// Upright. The height is all of it, round ends included.
    public static func generateCapsule(height: Float, radius: Float) -> ShapeResource {
        let radius = min(max(radius, least), most)
        return ShapeResource(.capsule(half: min(max(height * 0.5 - radius, least), most), radius: radius))
    }

    /// The least solid without hollows round the points. There has to be one,
    /// here as on Apple: the `async` one throws where there isn't.
    public static func generateConvex(from points: [SIMD3<Float>]) -> ShapeResource {
        guard let hull = ConvexHull(points) else { fatalError("no convex shape has these \(points.count) points") }
        return ShapeResource(.convex(hull))
    }

    public static func generateConvex(from mesh: MeshResource) -> ShapeResource { generateConvex(from: mesh.triangles.positions) }

    nonisolated public static func generateConvex(from points: [SIMD3<Float>]) async throws -> ShapeResource {
        guard let hull = ConvexHull(points) else { throw ShapeResourceError.convexPolyhedronGenerationFailed }
        return ShapeResource(.convex(hull))
    }

    nonisolated public static func generateConvex(from mesh: MeshResource) async throws -> ShapeResource {
        let triangles = await mesh.triangles
        return try await generateConvex(from: triangles.positions)
    }

    /// The surface itself, hollows and all, which rays only meet from its
    /// front.
    nonisolated public static func generateStaticMesh(positions: [SIMD3<Float>], faceIndices: [UInt16]) async throws -> ShapeResource {
        try await staticMesh(positions, faceIndices.map(UInt32.init))
    }

    public static func generateStaticMesh(from mesh: MeshResource) async throws -> ShapeResource {
        let triangles = mesh.triangles
        return try await staticMesh(triangles.positions, triangles.indices)
    }

    /// Off the main actor.
    private nonisolated static func staticMesh(_ positions: [SIMD3<Float>], _ indices: [UInt32]) async throws -> ShapeResource {
        guard let tree = TriangleTree(positions, indices) else { throw ShapeResourceError.staticMeshGenerationFailed }
        return ShapeResource(.mesh(tree))
    }

    /// The same shape somewhere else in the entity.
    public func offsetBy(rotation: simd_quatf = simd_quatf(ix: 0, iy: 0, iz: 0, r: 1), translation: SIMD3<Float> = SIMD3<Float>()) -> ShapeResource {
        let size = rotation.length
        let further = size > 0 ? simd_float3x3(simd_quatf(vector: rotation.vector / size)) : matrix_identity_float3x3
        return ShapeResource(form, turn: further * turn, place: further * place + translation)
    }

    public func offsetBy(rotation: simd_quatf) -> ShapeResource { offsetBy(rotation: rotation, translation: .zero) }
    public func offsetBy(translation: SIMD3<Float>) -> ShapeResource { offsetBy(rotation: simd_quatf(ix: 0, iy: 0, iz: 0, r: 1), translation: translation) }
}

public enum ShapeResourceError: LocalizedError, Hashable {
    case staticMeshGenerationFailed
    case convexPolyhedronGenerationFailed

    public var errorDescription: String? {
        switch self {
        case .staticMeshGenerationFailed: "No collision mesh can be made of these triangles: there are none, their indices don't come in threes, or one is past the positions."
        case .convexPolyhedronGenerationFailed: "No convex shape has these points: they are too few, all in one line, or not all finite."
        }
    }
}

extension ShapeResource.Form {
    nonisolated fileprivate func bounds(_ turn: simd_float3x3, _ place: SIMD3<Float>) -> BoundingBox {
        /// Of a box round the middle.
        func about(_ half: SIMD3<Float>, _ middle: SIMD3<Float> = .zero) -> BoundingBox {
            let c = turn.columns, at = turn * middle + place
            let reach = magnitude(c.0) * half.x + magnitude(c.1) * half.y + magnitude(c.2) * half.z
            return BoundingBox(min: at - reach, max: at + reach)
        }
        switch self {
        case .ball(let radius): return BoundingBox(min: place - radius, max: place + radius)
        case .capsule(let half, let radius):
            let reach = magnitude(turn.columns.1) * half + radius
            return BoundingBox(min: place - reach, max: place + reach)
        case .box(let half): return about(half)
        case .convex(let hull): return hull.points.reduce(into: .empty) { $0.formUnion(turn * $1 + place) }
        // The box of its box, as Apple's.
        case .mesh(let tree): return about(tree.bounds.extents * 0.5, tree.bounds.center)
        }
    }

    /// Where a ray, in the form's own space, first meets it: with
    /// `everywhere`, each of a mesh's triangles that it meets. `scale` is the
    /// entity's.
    nonisolated func hits(from origin: SIMD3<Float>, along direction: SIMD3<Float>, within limit: Float, scale: SIMD3<Float>, everywhere: Bool, _ found: (ShapeHit) -> Void) {
        switch self {
        case .ball(let radius): Self.ball(origin, direction, limit, radius * scale.x).map(found)
        case .capsule(let half, let radius): Self.capsule(origin, direction, limit, half * scale.x, radius * scale.x).map(found)
        case .box(let half): Self.box(origin, direction, limit, half * scale).map(found)
        case .convex(let hull): hull.hit(from: origin / scale, along: direction / scale, within: limit).map { found($0.scaled(by: scale)) }
        case .mesh(let tree): tree.hits(from: origin / scale, along: direction / scale, within: limit, everywhere: everywhere) { found($0.scaled(by: scale)) }
        }
    }

    nonisolated var isRound: Bool {
        switch self {
        case .ball, .capsule: true
        case .box, .convex, .mesh: false
        }
    }

    private nonisolated static func ball(_ origin: SIMD3<Float>, _ direction: SIMD3<Float>, _ limit: Float, _ radius: Float) -> ShapeHit? {
        if dot(origin, origin) <= radius * radius { return .inside(direction) }
        // By the point nearest to the middle: from far off the usual formula
        // loses its digits.
        let nearest = -dot(origin, direction), aside = origin + direction * nearest
        let half = radius * radius - dot(aside, aside)
        guard nearest > 0, half >= 0 else { return nil }
        let distance = max(nearest - half.squareRoot(), 0)
        return distance <= limit ? ShapeHit(distance: distance, normal: origin + direction * distance) : nil
    }

    private nonisolated static func capsule(_ origin: SIMD3<Float>, _ direction: SIMD3<Float>, _ limit: Float, _ half: Float, _ radius: Float) -> ShapeHit? {
        func middle(_ y: Float) -> SIMD3<Float> { SIMD3(0, min(max(y, -half), half), 0) }
        let off = origin - middle(origin.y)
        if dot(off, off) <= radius * radius { return .inside(direction) }
        var best = Float.infinity
        // The side, and then the balls at both ends.
        let across = direction.x * direction.x + direction.z * direction.z
        if across > 0 {
            let nearest = -(origin.x * direction.x + origin.z * direction.z) / across
            let x = origin.x + direction.x * nearest, z = origin.z + direction.z * nearest, left = radius * radius - x * x - z * z
            if left >= 0 {
                let distance = nearest - (left / across).squareRoot()
                if distance >= 0, abs(origin.y + direction.y * distance) <= half { best = distance }
            }
        }
        for end in [-half, half] {
            let middle = SIMD3(0, end, 0)
            if let hit = ball(origin - middle, direction, .infinity, radius) { best = min(best, hit.distance) }
        }
        guard best <= limit else { return nil }
        let point = origin + direction * best
        return ShapeHit(distance: best, normal: point - middle(point.y))
    }

    private nonisolated static func box(_ origin: SIMD3<Float>, _ direction: SIMD3<Float>, _ limit: Float, _ half: SIMD3<Float>) -> ShapeHit? {
        var enter = -Float.infinity, leave = Float.infinity, side = 0
        for axis in 0..<3 {
            let o = origin[axis], d = direction[axis], h = half[axis]
            if d == 0 {
                guard abs(o) <= h else { return nil }
                continue
            }
            let near = (-h.signed(d) - o) / d, far = (h.signed(d) - o) / d
            if near > enter { (enter, side) = (near, axis) }
            leave = min(leave, far)
        }
        guard enter <= leave, leave >= 0 else { return nil }
        guard enter > 0 else { return .inside(direction) }
        guard enter <= limit else { return nil }
        var normal = SIMD3<Float>.zero
        normal[side] = direction[side] > 0 ? -1 : 1
        return ShapeHit(distance: enter, normal: normal)
    }
}

private extension Float {
    /// As large, on the side `other` is on.
    nonisolated func signed(_ other: Float) -> Float { other < 0 ? -self : self }
}

nonisolated private func magnitude(_ v: SIMD3<Float>) -> SIMD3<Float> { SIMD3(abs(v.x), abs(v.y), abs(v.z)) }

/// Where a ray meets a shape, in the shape's own space.
struct ShapeHit {
    var distance: Float
    /// Not of length 1 yet.
    var normal: SIMD3<Float>
    var triangle: (index: Int, uv: SIMD2<Float>)?
    /// Whether the normal is only the ray turned round.
    var isAgainstRay = false

    /// A ray that begins in a solid meets it at once, head on.
    static func inside(_ direction: SIMD3<Float>) -> ShapeHit { ShapeHit(distance: 0, normal: -direction, isAgainstRay: true) }

    /// For one worked out before the scale: a normal goes the other way.
    func scaled(by scale: SIMD3<Float>) -> ShapeHit {
        var hit = self
        hit.normal = isAgainstRay ? normal * scale : normal / scale
        return hit
    }
}

/// Triangles in boxes in boxes, so that a ray looks at few.
struct TriangleTree: Sendable {
    let positions: [SIMD3<Float>]
    /// Three for each triangle, in the order given.
    let indices: [UInt32]
    /// The triangles as the boxes have them.
    private var order: [UInt32]
    private var nodes: [Node] = []

    private struct Node {
        var box: BoundingBox
        /// Its triangles, or if there are none, where its second half is; the
        /// first comes next.
        var first: Int
        var count: Int
    }

    var bounds: BoundingBox { nodes[0].box }

    /// Nil if they aren't triangles.
    init?(_ positions: [SIMD3<Float>], _ indices: [UInt32]) {
        guard !indices.isEmpty, indices.count % 3 == 0, indices.allSatisfy({ $0 < positions.count }) else { return nil }
        self.positions = positions
        self.indices = indices
        order = (0..<UInt32(indices.count / 3)).map { $0 }
        let boxes = order.map { triangle in
            (0..<3).reduce(into: BoundingBox.empty) { $0.formUnion(positions[Int(indices[Int(triangle) * 3 + $1])]) }
        }
        divide(0..<order.count, boxes)
    }

    private mutating func divide(_ range: Range<Int>, _ boxes: [BoundingBox]) {
        let node = nodes.count
        let box = order[range].reduce(into: BoundingBox.empty) { $0.formUnion(boxes[Int($1)]) }
        nodes.append(Node(box: box, first: range.lowerBound, count: range.count))
        guard range.count > 4 else { return }
        let middles = order[range].reduce(into: BoundingBox.empty) { $0.formUnion(boxes[Int($1)].center) }, size = middles.extents
        let axis = size.x >= size.y && size.x >= size.z ? 0 : size.y >= size.z ? 1 : 2
        let at = middles.center[axis]
        var split = order[range].partition { boxes[Int($0)].center[axis] >= at }
        // All in one place: any half will do.
        if split == range.lowerBound || split == range.upperBound { split = range.lowerBound + range.count / 2 }
        nodes[node].count = 0
        divide(range.lowerBound..<split, boxes)
        nodes[node].first = nodes.count
        divide(split..<range.upperBound, boxes)
    }

    /// The nearest triangle, or with `everywhere` each one, that a ray meets
    /// from the front.
    func hits(from origin: SIMD3<Float>, along direction: SIMD3<Float>, within limit: Float, everywhere: Bool, _ found: (ShapeHit) -> Void) {
        let end = limit
        var best: ShapeHit?, limit = limit, all: [ShapeHit] = [], beside: [ShapeHit] = []
        let far = [origin, bounds.min, bounds.max].map { max(abs($0.x), abs($0.y), abs($0.z)) }.max() ?? 0
        visit(0, Line(origin: origin, direction: direction, inverse: 1 / direction, size: length(direction), slack: far * 1e-6), &limit) { hit, isBeside, limit in
            if !everywhere {
                best = hit
                limit = isBeside ? min(Self.about(hit.distance), end) : hit.distance
            } else if isBeside {
                beside.append(hit)
            } else {
                all.append(hit)
            }
        }
        // One met only by what rounding is allowed counts where none is met in
        // earnest.
        for hit in beside where !all.contains(where: { $0.distance <= Self.about(hit.distance) && hit.distance <= Self.about($0.distance) }) { all.append(hit) }
        all.forEach(found)
        best.map(found)
    }

    /// The farthest that is as good as this far.
    private static func about(_ distance: Float) -> Float { distance * 1.00001 }

    private struct Line {
        let origin: SIMD3<Float>, direction: SIMD3<Float>, inverse: SIMD3<Float>
        /// The direction's length.
        let size: Float
        /// How much larger the boxes are taken, for what rounding takes off.
        let slack: Float
    }

    private func visit(_ index: Int, _ line: Line, _ limit: inout Float, _ found: (ShapeHit, _ isBeside: Bool, inout Float) -> Void) {
        let node = nodes[index]
        guard Self.reaches(node.box, line, limit) else { return }
        if node.count == 0 {
            visit(index + 1, line, &limit, found)
            visit(node.first, line, &limit, found)
            return
        }
        let direction = line.direction
        for triangle in order[node.first..<node.first + node.count] {
            let triangle = Int(triangle)
            let a = positions[Int(indices[triangle * 3])], ab = positions[Int(indices[triangle * 3 + 1])] - a, ac = positions[Int(indices[triangle * 3 + 2])] - a
            let normal = cross(ab, ac), facing = -dot(normal, direction)
            guard facing > 0 else { continue }
            let off = line.origin - a, turned = cross(off, direction)
            let u = dot(ac, turned), v = -dot(ab, turned)
            // What rounding is worth here, or a ray would fall between two
            // that share an edge. Little for one it all but runs along.
            let slack = min(4e-7 * (length(ab) + length(ac)) * length(off) * line.size, facing * 0.01)
            guard u >= -slack, v >= -slack, u + v <= facing + slack else { continue }
            let distance = dot(off, normal) / facing
            guard distance >= 0, distance <= limit else { continue }
            found(ShapeHit(distance: distance, normal: normal, triangle: (triangle, SIMD2(max(u, 0), max(v, 0)) / facing)), u < 0 || v < 0 || u + v > facing, &limit)
        }
    }

    private static func reaches(_ box: BoundingBox, _ line: Line, _ limit: Float) -> Bool {
        var enter: Float = 0, leave = limit
        for axis in 0..<3 {
            let a = (box.min[axis] - line.slack - line.origin[axis]) * line.inverse[axis], b = (box.max[axis] + line.slack - line.origin[axis]) * line.inverse[axis]
            // On a side, along it, neither is a number: it is let through.
            if a.isNaN || b.isNaN { continue }
            enter = max(enter, min(a, b))
            leave = min(leave, max(a, b))
        }
        return enter <= leave
    }
}

extension MeshResource {
    /// All of it as triangles, each part where it stands, as it was made
    /// whatever its joints do. Empty for one whose positions aren't floats.
    var triangles: (positions: [SIMD3<Float>], indices: [UInt32]) {
        let vertices = storage.positions
        var positions = storage.details.isEmpty ? vertices : [], indices: [UInt32] = []
        for (number, part) in storage.parts.enumerated() {
            let corners = storage.corners(of: part)
            guard let detail = storage.detail(of: number) else {
                indices += corners
                continue
            }
            // Vertices of its own, moved to where it stands.
            var moved: [UInt32: UInt32] = [:]
            for corner in corners where corner < vertices.count {
                if let index = moved[corner] { indices.append(index); continue }
                let position = vertices[Int(corner)], index = UInt32(positions.count)
                moved[corner] = index
                positions.append(detail.place?.transform(point: position) ?? position)
                indices.append(index)
            }
        }
        return (positions, indices)
    }
}

extension LowLevelMesh {
    fileprivate var positions: [SIMD3<Float>] {
        guard let attribute = descriptor.vertexAttributes.first(where: { $0.semantic == .position }), attribute.format == .float3 || attribute.format == .float4 else { return [] }
        let layout = descriptor.vertexLayouts[attribute.layoutIndex], bytes = vertexBuffers[layout.bufferIndex].bytes
        // Further in than the buffer goes, and adding to it might not fit.
        guard attribute.offset <= bytes.count else { return [] }
        return (0..<vertexCapacity).map { vertex in
            let at = layout.bufferOffset + vertex * layout.bufferStride + attribute.offset
            guard at >= 0, at + 12 <= bytes.count else { return .zero }
            func value(_ index: Int) -> Float { bytes.loadUnaligned(fromByteOffset: at + index * 4, as: Float.self) }
            return SIMD3(value(0), value(1), value(2))
        }
    }

    /// The vertices of a part's triangles, three for each.
    fileprivate func corners(of part: Part) -> [UInt32] {
        let bytes = indices.bytes, size = descriptor.indexSize
        // The game's own numbers, which may be anything.
        guard (0...bytes.count).contains(part.indexOffset) else { return [] }
        let listed: [UInt32] = (0..<min(max(part.indexCount, 0), (bytes.count - part.indexOffset) / size)).map { index in
            let at = part.indexOffset + index * size
            return size == 2 ? UInt32(bytes.loadUnaligned(fromByteOffset: at, as: UInt16.self)) : bytes.loadUnaligned(fromByteOffset: at, as: UInt32.self)
        }
        switch part.topology {
        case .triangle: return Array(listed.prefix(listed.count / 3 * 3))
        case .triangleStrip:
            // Every other one goes round the other way, and the last index
            // there is begins another strip.
            return listed.split(separator: size == 2 ? 0xFFFF : .max).flatMap { strip in
                let strip = Array(strip)
                return (0..<max(strip.count - 2, 0)).flatMap { $0 % 2 == 0 ? [strip[$0], strip[$0 + 1], strip[$0 + 2]] : [strip[$0], strip[$0 + 2], strip[$0 + 1]] }
            }
        default: return []
        }
    }
}
#endif
