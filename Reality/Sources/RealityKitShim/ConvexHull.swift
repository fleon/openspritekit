#if SPRITEKIT_SHIM
import SpriteKitShim

/// The least convex solid round some points, as the planes of its faces.
/// Like Apple's it has some 255 of them at the most: a round one that would
/// have more is cut a little short.
struct ConvexHull: Sendable {
    /// Each face's way out, and how far along it the face is from `middle`.
    private(set) var planes: [SIMD4<Float>] = []
    /// What the planes are measured from: from far off they would lose their
    /// digits.
    let middle: SIMD3<Float>
    /// Its corners.
    private(set) var points: [SIMD3<Float>] = []

    private static let mostFaces = 255

    /// Nil if they are too few, or in one line across the axes. Those in one
    /// plane get a solid that is barely thick.
    init?(_ points: [SIMD3<Float>]) {
        guard points.count > 2, points.allSatisfy({ $0.x.isFinite && $0.y.isFinite && $0.z.isFinite }) else { return nil }
        let box = points.reduce(into: BoundingBox.empty) { $0.formUnion($1) }
        let size = box.extents, sides = [size.x, size.y, size.z]
        middle = box.center
        // What is flat along an axis becomes its own box, a little thick.
        if let least = sides.min(), least < 1e-6 {
            let shortest = sides.filter { $0 >= 1e-6 }.min()
            let half = SIMD3<Float>(sides.map { side in shortest.map { side < 1e-6 ? $0 * 0.05 : side * 0.5 } ?? 0.01 })
            let corners = (0..<8).map { box.center + half * SIMD3($0 & 1 == 0 ? -1 : 1, $0 & 2 == 0 ? -1 : 1, $0 & 4 == 0 ? -1 : 1) }
            for axis in 0..<3 {
                for side in [Float(-1), 1] {
                    var normal = SIMD4<Float>.zero
                    normal[axis] = side
                    normal.w = half[axis]
                    planes.append(normal)
                }
            }
            self.points = corners
            return
        }
        let most = Double(max(size.x, size.y, size.z)), center = SIMD3<Double>(middle)
        var places = points.map { SIMD3<Double>($0) - center }, solid: Solid
        do {
            solid = try Solid(places, size: most)
        } catch {
            guard let normal = error.normal, Set(points).count > 3 else { return nil }
            places = places.map { $0 + normal * (most * Solid.thin) } + places.map { $0 - normal * (most * Solid.thin) }
            guard let thick = try? Solid(places, size: most) else { return nil }
            solid = thick
        }
        solid.grow(to: Self.mostFaces)
        planes = solid.planes
        self.points = solid.corners.map { SIMD3<Float>(places[$0] + center) }
    }

    func hit(from origin: SIMD3<Float>, along direction: SIMD3<Float>, within limit: Float) -> ShapeHit? {
        let off = origin - middle
        var enter = -Float.infinity, leave = Float.infinity, normal = SIMD3<Float>.zero, isInside = true
        for plane in planes {
            let out = plane.xyz, above = dot(out, off) - plane.w, along = dot(out, direction)
            if above > 0 {
                isInside = false
                // Beside it, and not coming nearer.
                guard along < 0 else { return nil }
            }
            guard along != 0 else { continue }
            let distance = -above / along
            if along < 0 {
                if distance > enter { (enter, normal) = (distance, out) }
            } else {
                leave = min(leave, distance)
            }
        }
        if isInside { return .inside(direction) }
        guard enter <= leave, enter <= limit else { return nil }
        return ShapeHit(distance: enter, normal: normal)
    }
}

/// Quickhull: a solid of triangles that grows by the point farthest outside
/// it. In doubles, so that nearly flat ones stay whole.
private struct Solid {
    /// Of points with no solid round them. The normal of their plane, or nil
    /// if they are in one line.
    struct Flat: Error { var normal: SIMD3<Double>? }

    /// What is less thick than this, for its size, is flat.
    static let thin = 1e-4

    private struct Face {
        var corners: (Int, Int, Int)
        /// Across the edge from each corner to the next.
        var beside = [-1, -1, -1]
        var normal: SIMD3<Double>
        var offset: Double
        /// Faces in one plane count as one, by this number.
        var plane: Int
        /// The points outside it, and the farthest.
        var outside: [Int] = []
        var farthest = -1
        var distance = 0.0
        var isGone = false
    }

    private let points: [SIMD3<Double>]
    /// Nearer to a face than this is on it.
    private let least: Double
    private var faces: [Face] = []
    /// How many faces are in each plane, its first one's normal, and how many
    /// planes have any.
    private var inPlane: [Int] = []
    private var normals: [SIMD3<Double>] = []
    private var planeCount = 0

    /// Four points that make a solid, and the others by the face they are
    /// outside of.
    init(_ given: [SIMD3<Double>], size: Double) throws(Flat) {
        points = given
        least = size * 1e-6
        // The two farthest apart of those farthest along the axes.
        var ends: [Int] = []
        for axis in 0..<3 {
            var low = 0, high = 0
            for index in points.indices {
                if points[index][axis] < points[low][axis] { low = index }
                if points[index][axis] > points[high][axis] { high = index }
            }
            ends += [low, high]
        }
        var a = 0, b = 0, most = 0.0
        for i in ends { for j in ends {
            let apart = Self.dot(points[i] - points[j], points[i] - points[j])
            if apart > most { (a, b, most) = (i, j, apart) }
        } }
        guard most > 0 else { throw Flat() }
        let line = points[b] - points[a]
        func fromLine(_ index: Int) -> Double { let c = Self.cross(line, points[index] - points[a]); return Self.dot(c, c) }
        let c = points.indices.max { fromLine($0) < fromLine($1) } ?? 0
        guard fromLine(c).squareRoot() > least * most.squareRoot() else { throw Flat() }
        let across = Self.cross(line, points[c] - points[a]), normal = across / Self.dot(across, across).squareRoot()
        func fromPlane(_ index: Int) -> Double { Self.dot(normal, points[index] - points[a]) }
        let d = points.indices.max { abs(fromPlane($0)) < abs(fromPlane($1)) } ?? 0
        guard abs(fromPlane(d)) > size * Self.thin else { throw Flat(normal: normal) }
        let (p, q) = fromPlane(d) > 0 ? (c, b) : (b, c)
        // `d` is behind the first, and each of the others has one corner of
        // its three opposite.
        for corners in [(a, p, q), (a, d, p), (p, d, q), (q, d, a)] { add(corners, else: nil) }
        faces[0].beside = [1, 2, 3]
        faces[1].beside = [3, 2, 0]
        faces[2].beside = [1, 3, 0]
        faces[3].beside = [2, 1, 0]
        share(Array(points.indices), among: [0, 1, 2, 3])
    }

    private static func dot(_ a: SIMD3<Double>, _ b: SIMD3<Double>) -> Double { (a * b).sum() }
    private static func cross(_ a: SIMD3<Double>, _ b: SIMD3<Double>) -> SIMD3<Double> {
        SIMD3(a.y * b.z - a.z * b.y, a.z * b.x - a.x * b.z, a.x * b.y - a.y * b.x)
    }

    /// A face that is all but a line takes `other`'s plane.
    @discardableResult private mutating func add(_ corners: (Int, Int, Int), else other: Int?) -> Int {
        let a = points[corners.0], out = Self.cross(points[corners.1] - a, points[corners.2] - a), size = Self.dot(out, out).squareRoot()
        var normal = size > 0 ? out / size : SIMD3(0, 0, 0), offset = Self.dot(normal, a), plane = -1
        if let other {
            let beside = faces[other]
            if size <= least * least { (normal, offset) = (beside.normal, beside.offset) }
            // By the plane's first, or a gentle curve would be all one plane.
            if isAlike(normal, normals[beside.plane]) { plane = beside.plane }
        }
        if plane < 0 { plane = inPlane.count; inPlane.append(0); normals.append(normal) }
        faces.append(Face(corners: corners, normal: normal, offset: offset, plane: plane))
        count(plane, 1)
        return faces.count - 1
    }

    private func isAlike(_ a: SIMD3<Double>, _ b: SIMD3<Double>) -> Bool {
        let apart = a - b
        return Self.dot(apart, apart) < 1e-7
    }

    private mutating func count(_ plane: Int, _ change: Int) {
        if inPlane[plane] == 0 { planeCount += 1 }
        inPlane[plane] += change
        if inPlane[plane] == 0 { planeCount -= 1 }
    }

    private mutating func share(_ indices: [Int], among new: [Int]) {
        for index in indices {
            var best = -1, most = least
            for face in new {
                let above = Self.dot(faces[face].normal, points[index]) - faces[face].offset
                if above > most { (best, most) = (face, above) }
            }
            guard best >= 0 else { continue }
            faces[best].outside.append(index)
            if most > faces[best].distance { (faces[best].distance, faces[best].farthest) = (most, index) }
        }
    }

    mutating func grow(to mostFaces: Int) {
        // A point more is two faces more, as a rule.
        while planeCount + 2 <= mostFaces, let face = faces.indices.filter({ !faces[$0].isGone && faces[$0].farthest >= 0 }).max(by: { faces[$0].distance < faces[$1].distance }) {
            reach(faces[face].farthest, from: face)
        }
    }

    /// Takes away the faces a point sees, and joins it to the edge of the
    /// hole.
    private mutating func reach(_ point: Int, from first: Int) {
        var seen = [first], isSeen: Set<Int> = [first], next = 0
        /// The hole's edges, each from its first corner, with the face beyond.
        var edge: [Int: (to: Int, face: Int, side: Int)] = [:]
        while next < seen.count {
            for other in faces[seen[next]].beside where !isSeen.contains(other) {
                guard Self.dot(faces[other].normal, points[point]) - faces[other].offset > least else { continue }
                isSeen.insert(other)
                seen.append(other)
            }
            next += 1
        }
        for index in seen {
            let face = faces[index], corners = [face.corners.0, face.corners.1, face.corners.2]
            for side in 0..<3 where !isSeen.contains(face.beside[side]) {
                let other = face.beside[side]
                edge[corners[side]] = (corners[(side + 1) % 3], other, faces[other].beside.firstIndex(of: index) ?? 0)
            }
        }
        var orphans: [Int] = []
        for index in seen {
            orphans += faces[index].outside
            faces[index].outside = []
            faces[index].isGone = true
            count(faces[index].plane, -1)
        }
        guard let start = edge.keys.min() else { return }
        var new: [Int] = [], at = start
        repeat {
            guard let step = edge.removeValue(forKey: at) else { break }
            let made = add((at, step.to, point), else: step.face)
            faces[made].beside[0] = step.face
            faces[step.face].beside[step.side] = made
            new.append(made)
            at = step.to
        } while at != start
        for (index, face) in new.enumerated() {
            let following = new[(index + 1) % new.count]
            faces[face].beside[1] = following
            faces[following].beside[2] = face
        }
        share(orphans.filter { $0 != point }, among: new)
    }

    var corners: [Int] {
        Set(faces.lazy.filter { !$0.isGone }.flatMap { [$0.corners.0, $0.corners.1, $0.corners.2] }).sorted()
    }

    /// One for each plane, and one along each edge sharp enough for the two
    /// beside it, a hair off, to meet far outside it. All are moved out as far
    /// as the farthest corner.
    var planes: [SIMD4<Float>] {
        var largest: [Int: (size: Double, normal: SIMD3<Double>)] = [:]
        for face in faces where !face.isGone {
            let a = points[face.corners.0], out = Self.cross(points[face.corners.1] - a, points[face.corners.2] - a), size = Self.dot(out, out)
            if size >= largest[face.plane]?.size ?? 0 { largest[face.plane] = (size, face.normal) }
        }
        var normals = largest.sorted { $0.key < $1.key }.map(\.value.normal)
        for (index, face) in faces.enumerated() where !face.isGone {
            let around = [face.corners.0, face.corners.1, face.corners.2]
            for side in 0..<3 where face.beside[side] > index {
                let other = faces[face.beside[side]].normal
                guard Self.dot(face.normal, other) < -0.9 else { continue }
                let out = Self.cross(points[around[(side + 1) % 3]] - points[around[side]], face.normal - other), size = Self.dot(out, out).squareRoot()
                if size > 0 { normals.append(out / size) }
            }
        }
        let corners = corners.map { points[$0] }
        return normals.map { normal in
            SIMD4(SIMD3<Float>(normal), Float(corners.map { Self.dot(normal, $0) }.max() ?? 0))
        }
    }
}
#endif
