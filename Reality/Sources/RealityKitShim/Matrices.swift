#if SPRITEKIT_SHIM
import Foundation

// The arithmetic of Apple's `simd` matrices and quaternions, for 3D: a 2D
// game's sources rarely need more than the types (`Simd.swift`), and what
// isn't called is stripped from the app's library.

public typealias float2x2 = simd_float2x2
public typealias float3x3 = simd_float3x3
public typealias float4x4 = simd_float4x4

public var matrix_identity_float3x3: simd_float3x3 { simd_float3x3(SIMD3(1, 0, 0), SIMD3(0, 1, 0), SIMD3(0, 0, 1)) }
public var matrix_identity_float4x4: simd_float4x4 { simd_float4x4(1) }

extension simd_float4x4 {
    public init(diagonal: SIMD4<Float>) {
        self.init(SIMD4(diagonal.x, 0, 0, 0), SIMD4(0, diagonal.y, 0, 0), SIMD4(0, 0, diagonal.z, 0), SIMD4(0, 0, 0, diagonal.w))
    }

    public init(_ columns: [SIMD4<Float>]) {
        precondition(columns.count == 4, "a 4×4 matrix has four columns")
        self.init(columns[0], columns[1], columns[2], columns[3])
    }

    public init(rows: [SIMD4<Float>]) {
        self = simd_float4x4(rows).transpose
    }

    /// The turn `q` makes.
    public init(_ q: Quaternion) {
        let turn = simd_float3x3(q).columns
        self.init(SIMD4(turn.0, 0), SIMD4(turn.1, 0), SIMD4(turn.2, 0), SIMD4(0, 0, 0, 1))
    }

    public subscript(column: Int, row: Int) -> Float {
        get { self[column][row] }
        set { self[column][row] = newValue }
    }

    public static func * (m: simd_float4x4, v: SIMD4<Float>) -> SIMD4<Float> {
        m.columns.0 * v.x + m.columns.1 * v.y + m.columns.2 * v.z + m.columns.3 * v.w
    }

    public static func * (v: SIMD4<Float>, m: simd_float4x4) -> SIMD4<Float> { m.transpose * v }

    public static func * (a: simd_float4x4, b: simd_float4x4) -> simd_float4x4 {
        simd_float4x4(a * b.columns.0, a * b.columns.1, a * b.columns.2, a * b.columns.3)
    }

    public static func * (s: Float, m: simd_float4x4) -> simd_float4x4 {
        simd_float4x4(m.columns.0 * s, m.columns.1 * s, m.columns.2 * s, m.columns.3 * s)
    }

    public static func * (m: simd_float4x4, s: Float) -> simd_float4x4 { s * m }

    public static func *= (a: inout simd_float4x4, b: simd_float4x4) { a = a * b }

    public var transpose: simd_float4x4 {
        let (a, b, c, d) = columns
        return simd_float4x4(SIMD4(a.x, b.x, c.x, d.x), SIMD4(a.y, b.y, c.y, d.y), SIMD4(a.z, b.z, c.z, d.z), SIMD4(a.w, b.w, c.w, d.w))
    }

    /// The six 2×2 determinants of the first two columns, then of the last
    /// two, which both the determinant and the inverse are made of.
    private var minors: (SIMD4<Float>, SIMD2<Float>, SIMD4<Float>, SIMD2<Float>) {
        let (a, b, c, d) = columns
        return (
            SIMD4(a.x * b.y - a.y * b.x, a.x * b.z - a.z * b.x, a.x * b.w - a.w * b.x, a.y * b.z - a.z * b.y),
            SIMD2(a.y * b.w - a.w * b.y, a.z * b.w - a.w * b.z),
            SIMD4(c.x * d.y - c.y * d.x, c.x * d.z - c.z * d.x, c.x * d.w - c.w * d.x, c.y * d.z - c.z * d.y),
            SIMD2(c.y * d.w - c.w * d.y, c.z * d.w - c.w * d.z)
        )
    }

    public var determinant: Float {
        let (s, t, u, v) = minors
        return s.x * v.y - s.y * v.x + s.z * u.w + s.w * u.z - t.x * u.y + t.y * u.x
    }

    public var inverse: simd_float4x4 {
        let (a, b, c, d) = columns
        let (s, t, u, v) = minors
        let scale = 1 / (s.x * v.y - s.y * v.x + s.z * u.w + s.w * u.z - t.x * u.y + t.y * u.x)
        let c0 = SIMD4(
            b.y * v.y - b.z * v.x + b.w * u.w,
            -a.y * v.y + a.z * v.x - a.w * u.w,
            d.y * t.y - d.z * t.x + d.w * s.w,
            -c.y * t.y + c.z * t.x - c.w * s.w
        )
        let c1 = SIMD4(
            -b.x * v.y + b.z * u.z - b.w * u.y,
            a.x * v.y - a.z * u.z + a.w * u.y,
            -d.x * t.y + d.z * s.z - d.w * s.y,
            c.x * t.y - c.z * s.z + c.w * s.y
        )
        let c2 = SIMD4(
            b.x * v.x - b.y * u.z + b.w * u.x,
            -a.x * v.x + a.y * u.z - a.w * u.x,
            d.x * t.x - d.y * s.z + d.w * s.x,
            -c.x * t.x + c.y * s.z - c.w * s.x
        )
        let c3 = SIMD4(
            -b.x * u.w + b.y * u.y - b.z * u.x,
            a.x * u.w - a.y * u.y + a.z * u.x,
            -d.x * s.w + d.y * s.y - d.z * s.x,
            c.x * s.w - c.y * s.y + c.z * s.x
        )
        return simd_float4x4(c0 * scale, c1 * scale, c2 * scale, c3 * scale)
    }
}

extension simd_float3x3 {
    public init(diagonal: SIMD3<Float>) {
        self.init(SIMD3(diagonal.x, 0, 0), SIMD3(0, diagonal.y, 0), SIMD3(0, 0, diagonal.z))
    }

    public init(_ columns: [SIMD3<Float>]) {
        precondition(columns.count == 3, "a 3×3 matrix has three columns")
        self.init(columns[0], columns[1], columns[2])
    }

    /// The turn `q` makes.
    public init(_ q: Quaternion) {
        // `act` on each axis, multiplied out: every entity's place asks for
        // it each frame.
        let v = q.vector, (x, y, z, r) = (v.x, v.y, v.z, v.w)
        let (xx, yy, zz, rr) = (x * x, y * y, z * z, r * r)
        self.init(
            SIMD3(rr + xx - yy - zz, 2 * (x * y + r * z), 2 * (x * z - r * y)),
            SIMD3(2 * (x * y - r * z), rr - xx + yy - zz, 2 * (y * z + r * x)),
            SIMD3(2 * (x * z + r * y), 2 * (y * z - r * x), rr - xx - yy + zz)
        )
    }

    public static func * (m: simd_float3x3, v: SIMD3<Float>) -> SIMD3<Float> {
        m.columns.0 * v.x + m.columns.1 * v.y + m.columns.2 * v.z
    }

    public static func * (a: simd_float3x3, b: simd_float3x3) -> simd_float3x3 {
        simd_float3x3(a * b.columns.0, a * b.columns.1, a * b.columns.2)
    }

    public var transpose: simd_float3x3 {
        let (a, b, c) = columns
        return simd_float3x3(SIMD3(a.x, b.x, c.x), SIMD3(a.y, b.y, c.y), SIMD3(a.z, b.z, c.z))
    }

    /// The rows of the inverse, before the division by the determinant.
    private var adjugate: simd_float3x3 {
        func cross(_ p: SIMD3<Float>, _ q: SIMD3<Float>) -> SIMD3<Float> {
            SIMD3(p.y * q.z - p.z * q.y, p.z * q.x - p.x * q.z, p.x * q.y - p.y * q.x)
        }
        return simd_float3x3(cross(columns.1, columns.2), cross(columns.2, columns.0), cross(columns.0, columns.1))
    }

    public var determinant: Float { (columns.0 * adjugate.columns.0).sum() }

    public var inverse: simd_float3x3 {
        let rows = adjugate
        let scale = 1 / (columns.0 * rows.columns.0).sum()
        return simd_float3x3(rows.columns.0 * scale, rows.columns.1 * scale, rows.columns.2 * scale).transpose
    }
}

extension Quaternion {
    public init() { self.init(vector: SIMD4()) }

    public init(real: Float, imag: SIMD3<Float>) { self.init(vector: SIMD4(imag, real)) }

    /// The turn a matrix with orthonormal columns makes.
    public init(_ m: simd_float3x3) {
        let (a, b, c) = m.columns
        let trace = a.x + b.y + c.z
        if trace > 0 {
            let s = 2 * (1 + trace).squareRoot()
            self.init(ix: (b.z - c.y) / s, iy: (c.x - a.z) / s, iz: (a.y - b.x) / s, r: s / 4)
        } else if a.x >= b.y, a.x >= c.z {
            let s = 2 * (1 + a.x - b.y - c.z).squareRoot()
            self.init(ix: s / 4, iy: (a.y + b.x) / s, iz: (a.z + c.x) / s, r: (b.z - c.y) / s)
        } else if b.y >= c.z {
            let s = 2 * (1 - a.x + b.y - c.z).squareRoot()
            self.init(ix: (a.y + b.x) / s, iy: s / 4, iz: (b.z + c.y) / s, r: (c.x - a.z) / s)
        } else {
            let s = 2 * (1 - a.x - b.y + c.z).squareRoot()
            self.init(ix: (a.z + c.x) / s, iy: (b.z + c.y) / s, iz: s / 4, r: (a.y - b.x) / s)
        }
    }

    /// The turn in a matrix whose upper left 3×3 is one.
    public init(_ m: simd_float4x4) {
        let (a, b, c, _) = m.columns
        self.init(simd_float3x3(SIMD3(a.x, a.y, a.z), SIMD3(b.x, b.y, b.z), SIMD3(c.x, c.y, c.z)))
    }

    /// The shortest turn that takes one direction to another, both of length 1.
    /// Of opposite ones any is as short.
    public init(from: SIMD3<Float>, to: SIMD3<Float>) {
        func cross(_ p: SIMD3<Float>, _ q: SIMD3<Float>) -> SIMD3<Float> {
            SIMD3(p.y * q.z - p.z * q.y, p.z * q.x - p.x * q.z, p.x * q.y - p.y * q.x)
        }
        // By way of the direction halfway, where nothing cancels out.
        let sum = from + to, size = (sum * sum).sum()
        if size > 1e-6 {
            let half = sum / size.squareRoot()
            self.init(vector: SIMD4(cross(from, half), (from * half).sum()))
        } else {
            let aside = cross(from, abs(from.x) < 0.6 ? SIMD3(1, 0, 0) : SIMD3(0, 1, 0))
            self.init(vector: SIMD4(aside / (aside * aside).sum().squareRoot(), 0))
        }
    }

    public var length: Float { (vector * vector).sum().squareRoot() }
    public var conjugate: Quaternion { Quaternion(vector: vector * SIMD4(-1, -1, -1, 1)) }
    public var inverse: Quaternion { Quaternion(vector: conjugate.vector / (vector * vector).sum()) }

    /// How far it turns, in radians.
    public var angle: Float { 2 * Float(atan2(Double((imag * imag).sum().squareRoot()), Double(real))) }

    /// What it turns about.
    public var axis: SIMD3<Float> { imag / (imag * imag).sum().squareRoot() }
}
#endif
