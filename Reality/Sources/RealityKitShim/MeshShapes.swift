#if SPRITEKIT_SHIM
import Foundation
import SpriteKitShim

// Apple's shapes, vertex for vertex and in its order, as `MeshResource.contents`
// gives them (`Parity/Apple/meshes.swift`): a shader that reads `uv0` or a tangent sees
// the same on both sides, and so does a silhouette.
extension MeshData {
    /// How many sides a round shape has.
    private static let sides = 64
    /// How many a rounded corner has, over its quarter turn.
    private static let cornerSides = 16

    /// A turn of `step` of `sides` about y, from +x towards −z.
    private static func turn(_ step: Int) -> (cos: Float, sin: Float) {
        let angle = Double(step) / Double(sides) * 2 * .pi
        return (Float(cos(angle)), Float(sin(angle)))
    }

    // MARK: Boxes

    /// Six faces: front, top, back, bottom, right, left, each a part of its
    /// own if split.
    static func box(_ size: SIMD3<Float>, cornerRadius: Float, splitFaces: Bool) -> [MeshData] {
        let half = size * 0.5
        let faces: [(x: SIMD3<Float>, y: SIMD3<Float>)] = [
            (SIMD3(1, 0, 0), SIMD3(0, 1, 0)), (SIMD3(1, 0, 0), SIMD3(0, 0, -1)), (SIMD3(-1, 0, 0), SIMD3(0, 1, 0)),
            (SIMD3(1, 0, 0), SIMD3(0, 0, 1)), (SIMD3(0, 0, -1), SIMD3(0, 1, 0)), (SIMD3(0, 0, 1), SIMD3(0, 1, 0)),
        ]
        let radius = min(max(cornerRadius, 0), half.min())
        let parts = faces.enumerated().map { index, face in
            var mesh = radius > 0
                ? roundedFace(x: face.x, y: face.y, half: half, radius: radius)
                : flatFace(x: face.x, y: face.y, half: half, goesRound: splitFaces)
            mesh.material = splitFaces ? index : 0
            return mesh
        }
        return splitFaces ? parts : [parts.dropFirst().reduce(into: parts[0]) { $0.append($1) }]
    }

    /// Its corners go row by row, or round the edge in a split box, as
    /// Apple's do.
    private static func flatFace(x: SIMD3<Float>, y: SIMD3<Float>, half: SIMD3<Float>, goesRound: Bool) -> MeshData {
        let normal = cross(x, y)
        var mesh = MeshData()
        for uv in goesRound ? [SIMD2<Float>(0, 0), SIMD2(1, 0), SIMD2(1, 1), SIMD2(0, 1)] : [SIMD2(0, 0), SIMD2(1, 0), SIMD2(0, 1), SIMD2(1, 1)] {
            let corner = normal + x * (uv.x * 2 - 1) + y * (uv.y * 2 - 1)
            mesh.add(corner * half, normal: normal, tangent: x, bitangent: y, uv)
        }
        if goesRound { mesh.quad(0, 1, 2, 3) } else { mesh.quad(0, 1, 3, 2) }
        return mesh
    }

    /// A face of a box with rounded edges: a grid whose first and last
    /// `cornerSides` rows and columns bend round to the box's corners, where
    /// three faces meet.
    private static func roundedFace(x: SIMD3<Float>, y: SIMD3<Float>, half: SIMD3<Float>, radius: Float) -> MeshData {
        let normal = cross(x, y)
        let inner = half - SIMD3(repeating: radius)
        let side = (cornerSides + 1) * 2
        /// How far a row or column leans out, −1 at the edge to 0 on the flat
        /// and on to 1, and where it is in the texture.
        func step(_ i: Int, across length: Float) -> (lean: Float, uv: Float) {
            let bend = radius / length
            let near = Float(min(i, side - 1 - i)) / Float(cornerSides)
            return i <= cornerSides ? (near - 1, near * bend) : (1 - near, 1 - near * bend)
        }
        let width = abs(dot(x, half)) * 2, height = abs(dot(y, half)) * 2
        /// Where the box's flat faces' corner is, on this side of the face.
        func pick(_ axis: SIMD3<Float>, _ i: Int) -> SIMD3<Float> { axis * (i <= cornerSides ? -1 : 1) }
        var mesh = MeshData()
        for row in 0..<side {
            let v = step(row, across: height)
            for column in 0..<side {
                let u = step(column, across: width)
                let s = abs(u.lean), t = abs(v.lean)
                let sideways = pick(x, column), upward = pick(y, row)
                let toSide = (direction(normal + sideways) ?? normal), toTop = (direction(normal + upward) ?? normal)
                let toCorner = direction(normal + sideways + upward) ?? normal
                let flat = normal * (1 - s) + toSide * s
                let bent = toTop * (1 - s) + toCorner * s
                let n = direction(flat * (1 - t) + bent * t) ?? normal
                let tangent = direction(x - n * dot(x, n)) ?? x
                mesh.add(
                    (normal + sideways + upward) * inner + n * radius,
                    normal: n,
                    tangent: tangent,
                    bitangent: cross(n, tangent),
                    SIMD2(u.uv, v.uv)
                )
            }
        }
        for row in 0..<side - 1 {
            for column in 0..<side - 1 {
                let i = row * side + column
                mesh.quad(i, i + 1, i + side + 1, i + side)
            }
        }
        return mesh
    }

    // MARK: Planes

    /// A plane facing `x × y`. Rounded, it is the four corners' centres, then
    /// the edge, anticlockwise from the bottom left.
    static func plane(x: SIMD3<Float>, y: SIMD3<Float>, size: SIMD2<Float>, cornerRadius: Float) -> MeshData {
        let normal = cross(x, y), half = size * 0.5
        var mesh = MeshData()
        func add(_ p: SIMD2<Float>) {
            mesh.add(x * p.x + y * p.y, normal: normal, tangent: x, bitangent: y, p / size + SIMD2(repeating: 0.5))
        }
        let radius = min(max(cornerRadius, 0), half.min())
        let inner = half - SIMD2(repeating: radius)
        for corner in [SIMD2<Float>(-1, -1), SIMD2(1, -1), SIMD2(-1, 1), SIMD2(1, 1)] { add(corner * inner) }
        mesh.quad(0, 1, 3, 2)
        guard radius > 0 else { return mesh }
        add(SIMD2(-inner.x, -half.y))
        // Each corner's arc: its centre, and the way it starts.
        let corners: [(sign: SIMD2<Float>, from: Float)] = [(SIMD2(1, -1), -0.5), (SIMD2(1, 1), 0), (SIMD2(-1, 1), 0.5), (SIMD2(-1, -1), 1)]
        for corner in corners {
            for step in 0...cornerSides {
                // The last arc ends where the edge began.
                if corner.from == 1, step == cornerSides { break }
                let angle = (corner.from + Float(step) / Float(cornerSides) / 2) * .pi
                add(corner.sign * inner + SIMD2(Float(cos(Double(angle))), Float(sin(Double(angle)))) * radius)
            }
        }
        let centres = [1, 3, 2, 0], before = [0, 1, 3, 2]
        for corner in 0..<4 {
            let first = 5 + corner * (cornerSides + 1)
            mesh.quad(first - 1, first, centres[corner], before[corner])
            for step in 0..<cornerSides {
                let next = first + step + 1
                mesh.triangle(centres[corner], first + step, next < mesh.positions.count ? next : 4)
            }
        }
        return mesh
    }

    // MARK: Round

    /// Rings from the south pole to the north, with a vertex a side at each
    /// pole so the texture has somewhere to end.
    static func sphere(radius: Float) -> MeshData {
        var mesh = MeshData()
        func ring(_ stack: Int, isPole: Bool) {
            let angle = Double(stack) / Double(sides) * .pi
            let up = isPole ? (stack == 0 ? Float(-1) : 1) : Float(-cos(angle)), out = isPole ? 0 : Float(sin(angle))
            for side in 0..<(isPole ? sides : sides + 1) {
                let (c, s) = turn(side)
                let normal = SIMD3(c * out, up, -s * out)
                mesh.add(normal * radius, normal: normal, tangent: SIMD3(-s, 0, -c), bitangent: SIMD3(-c * up, out, s * up),
                         SIMD2((Float(side) + (isPole ? 0.5 : 0)) / Float(sides), Float(stack) / Float(sides)))
            }
        }
        ring(0, isPole: true)
        for stack in 1..<sides { ring(stack, isPole: false) }
        ring(sides, isPole: true)
        for side in 0..<sides { mesh.triangle(side, sides + side + 1, sides + side) }
        for stack in 0..<sides - 2 {
            for side in 0..<sides {
                let i = sides + stack * (sides + 1) + side
                mesh.quad(i, i + 1, i + sides + 2, i + sides + 1)
            }
        }
        let last = sides + (sides - 2) * (sides + 1)
        for side in 0..<sides { mesh.triangle(last + side, last + side + 1, last + sides + 1 + side) }
        return mesh
    }

    static func cone(height: Float, radius: Float) -> MeshData {
        var mesh = MeshData()
        let slope = (height * height + radius * radius).squareRoot()
        func normal(_ side: Int) -> SIMD3<Float> {
            let (c, s) = turn(side)
            return SIMD3(c * height, radius, -s * height) / slope
        }
        func add(_ side: Int, _ position: SIMD3<Float>, _ uv: SIMD2<Float>) {
            let (c, s) = turn(side), n = normal(side), tangent = SIMD3(-s, 0, -c)
            mesh.add(position, normal: n, tangent: tangent, bitangent: cross(n, tangent), uv)
        }
        for side in 0...sides {
            let (c, s) = turn(side)
            add(side, SIMD3(c * radius, -height / 2, -s * radius), SIMD2(Float(side) / Float(sides), 0))
        }
        for side in 0..<sides { add(side, SIMD3(0, height / 2, 0), SIMD2(0.5, 1)) }
        for side in 0..<sides { mesh.triangle(side, side + 1, sides + 1 + side) }
        mesh.addCap(y: -height / 2, radius: radius, isTop: false)
        return mesh
    }

    static func cylinder(height: Float, radius: Float) -> MeshData {
        var mesh = MeshData()
        for v in [Float(0), 1] {
            for side in 0...sides {
                let (c, s) = turn(side)
                mesh.add(SIMD3(c * radius, height * (v - 0.5), -s * radius), normal: SIMD3(c, 0, -s), tangent: SIMD3(-s, 0, -c), bitangent: SIMD3(0, 1, 0), SIMD2(Float(side) / Float(sides), v))
            }
        }
        for side in 0..<sides { mesh.quad(side, side + 1, side + sides + 2, side + sides + 1) }
        mesh.addCap(y: -height / 2, radius: radius, isTop: false)
        mesh.addCap(y: height / 2, radius: radius, isTop: true)
        return mesh
    }

    /// A disc: its centre, then its edge, anticlockwise seen from outside.
    private mutating func addCap(y: Float, radius: Float, isTop: Bool) {
        let normal = SIMD3<Float>(0, isTop ? 1 : -1, 0), towards: Float = isTop ? -1 : 1
        let centre = positions.count
        add(SIMD3(0, y, 0), normal: normal, tangent: SIMD3(1, 0, 0), bitangent: SIMD3(0, 0, towards), SIMD2(0.5, 0.5))
        for side in 0..<Self.sides {
            let (c, s) = Self.turn(side)
            add(SIMD3(c * radius, y, s * radius * towards), normal: normal, tangent: SIMD3(1, 0, 0), bitangent: SIMD3(0, 0, towards), SIMD2(c * 0.5 + 0.5, s * 0.5 + 0.5))
        }
        for side in 0..<Self.sides { triangle(centre, centre + 1 + side, centre + 1 + (side + 1) % Self.sides) }
    }
}
#endif
