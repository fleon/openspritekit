import Foundation

// `import simd`'s functions of vectors, by the names Swift has them under
// (`normalize`) and those that C has (`simd_normalize`). What each gives for a
// vector of no length, or past an end, is what Apple's gives.

@inlinable public func dot<T: SIMD>(_ x: T, _ y: T) -> T.Scalar where T.Scalar: FloatingPoint { (x * y).sum() }
@inlinable public func length_squared<T: SIMD>(_ x: T) -> T.Scalar where T.Scalar: FloatingPoint { dot(x, x) }
@inlinable public func length<T: SIMD>(_ x: T) -> T.Scalar where T.Scalar: FloatingPoint { dot(x, x).squareRoot() }
@inlinable public func distance_squared<T: SIMD>(_ x: T, _ y: T) -> T.Scalar where T.Scalar: FloatingPoint { length_squared(x - y) }
@inlinable public func distance<T: SIMD>(_ x: T, _ y: T) -> T.Scalar where T.Scalar: FloatingPoint { length(x - y) }
/// Not numbers, for a vector of no length.
@inlinable public func normalize<T: SIMD>(_ x: T) -> T where T.Scalar: FloatingPoint { x / length(x) }
@inlinable public func cross<S: FloatingPoint & SIMDScalar>(_ x: SIMD3<S>, _ y: SIMD3<S>) -> SIMD3<S> {
    SIMD3(x.y * y.z - x.z * y.y, x.z * y.x - x.x * y.z, x.x * y.y - x.y * y.x)
}
@inlinable public func project<T: SIMD>(_ x: T, _ y: T) -> T where T.Scalar: FloatingPoint { y * (dot(x, y) / dot(y, y)) }
@inlinable public func reflect<T: SIMD>(_ x: T, n: T) -> T where T.Scalar: FloatingPoint { x - n * (2 * dot(x, n)) }
@inlinable public func refract<T: SIMD>(_ x: T, n: T, eta: T.Scalar) -> T where T.Scalar: FloatingPoint {
    let along = dot(x, n), left = 1 - eta * eta * (1 - along * along)
    return left >= 0 ? x * eta - n * (eta * along + left.squareRoot()) : T()
}

@inlinable public func mix<T: SIMD>(_ x: T, _ y: T, t: T) -> T where T.Scalar: FloatingPoint { x + (y - x) * t }
@inlinable public func mix<T: SIMD>(_ x: T, _ y: T, t: T.Scalar) -> T where T.Scalar: FloatingPoint { x + (y - x) * t }
@inlinable public func clamp<T: SIMD>(_ x: T, min low: T, max high: T) -> T where T.Scalar: FloatingPoint { x.clamped(lowerBound: low, upperBound: high) }
@inlinable public func clamp<T: SIMD>(_ x: T, min low: T.Scalar, max high: T.Scalar) -> T where T.Scalar: FloatingPoint { clamp(x, min: T(repeating: low), max: T(repeating: high)) }
@inlinable public func step<T: SIMD>(_ x: T, edge: T) -> T where T.Scalar: FloatingPoint { T().replacing(with: 1, where: x .>= edge) }
@inlinable public func smoothstep<T: SIMD>(_ x: T, edge0: T, edge1: T) -> T where T.Scalar: FloatingPoint {
    let t = clamp((x - edge0) / (edge1 - edge0), min: 0, max: 1)
    return t * t * (3 - 2 * t)
}

@inlinable public func abs<T: SIMD>(_ x: T) -> T where T.Scalar: FloatingPoint { x.replacing(with: -x, where: x .< 0) }
@inlinable public func sign<T: SIMD>(_ x: T) -> T where T.Scalar: FloatingPoint { T().replacing(with: 1, where: x .> 0).replacing(with: -1, where: x .< 0) }
@inlinable public func floor<T: SIMD>(_ x: T) -> T where T.Scalar: FloatingPoint { x.rounded(.down) }
@inlinable public func ceil<T: SIMD>(_ x: T) -> T where T.Scalar: FloatingPoint { x.rounded(.up) }
@inlinable public func trunc<T: SIMD>(_ x: T) -> T where T.Scalar: FloatingPoint { x.rounded(.towardZero) }
@inlinable public func fract<T: SIMD>(_ x: T) -> T where T.Scalar: FloatingPoint { x - x.rounded(.down) }
@inlinable public func min<T: SIMD>(_ x: T, _ y: T) -> T where T.Scalar: FloatingPoint { pointwiseMin(x, y) }
@inlinable public func min<T: SIMD>(_ x: T, _ y: T.Scalar) -> T where T.Scalar: FloatingPoint { pointwiseMin(x, T(repeating: y)) }
@inlinable public func max<T: SIMD>(_ x: T, _ y: T) -> T where T.Scalar: FloatingPoint { pointwiseMax(x, y) }
@inlinable public func max<T: SIMD>(_ x: T, _ y: T.Scalar) -> T where T.Scalar: FloatingPoint { pointwiseMax(x, T(repeating: y)) }
@inlinable public func reduce_add<T: SIMD>(_ x: T) -> T.Scalar where T.Scalar: FloatingPoint { x.sum() }
@inlinable public func reduce_min<T: SIMD>(_ x: T) -> T.Scalar where T.Scalar: FloatingPoint { x.min() }
@inlinable public func reduce_max<T: SIMD>(_ x: T) -> T.Scalar where T.Scalar: FloatingPoint { x.max() }
@inlinable public func recip<T: SIMD>(_ x: T) -> T where T.Scalar: FloatingPoint { 1 / x }
@inlinable public func rsqrt<T: SIMD>(_ x: T) -> T where T.Scalar: FloatingPoint { 1 / x.squareRoot() }

@inlinable public func simd_length_squared<T: SIMD>(_ x: T) -> T.Scalar where T.Scalar: FloatingPoint { length_squared(x) }
@inlinable public func simd_distance<T: SIMD>(_ x: T, _ y: T) -> T.Scalar where T.Scalar: FloatingPoint { distance(x, y) }
@inlinable public func simd_distance_squared<T: SIMD>(_ x: T, _ y: T) -> T.Scalar where T.Scalar: FloatingPoint { distance_squared(x, y) }
@inlinable public func simd_project<T: SIMD>(_ x: T, _ y: T) -> T where T.Scalar: FloatingPoint { project(x, y) }
@inlinable public func simd_reflect<T: SIMD>(_ x: T, _ n: T) -> T where T.Scalar: FloatingPoint { reflect(x, n: n) }
@inlinable public func simd_refract<T: SIMD>(_ x: T, _ n: T, _ eta: T.Scalar) -> T where T.Scalar: FloatingPoint { refract(x, n: n, eta: eta) }
@inlinable public func simd_clamp<T: SIMD>(_ x: T, _ low: T, _ high: T) -> T where T.Scalar: FloatingPoint { clamp(x, min: low, max: high) }
@inlinable public func simd_step<T: SIMD>(_ edge: T, _ x: T) -> T where T.Scalar: FloatingPoint { step(x, edge: edge) }
@inlinable public func simd_smoothstep<T: SIMD>(_ edge0: T, _ edge1: T, _ x: T) -> T where T.Scalar: FloatingPoint { smoothstep(x, edge0: edge0, edge1: edge1) }
@inlinable public func simd_abs<T: SIMD>(_ x: T) -> T where T.Scalar: FloatingPoint { abs(x) }
@inlinable public func simd_sign<T: SIMD>(_ x: T) -> T where T.Scalar: FloatingPoint { sign(x) }
@inlinable public func simd_fract<T: SIMD>(_ x: T) -> T where T.Scalar: FloatingPoint { fract(x) }
@inlinable public func simd_reduce_add<T: SIMD>(_ x: T) -> T.Scalar where T.Scalar: FloatingPoint { x.sum() }
@inlinable public func simd_reduce_min<T: SIMD>(_ x: T) -> T.Scalar where T.Scalar: FloatingPoint { x.min() }
@inlinable public func simd_reduce_max<T: SIMD>(_ x: T) -> T.Scalar where T.Scalar: FloatingPoint { x.max() }
@inlinable public func simd_mix(_ x: Float, _ y: Float, _ t: Float) -> Float { x + (y - x) * t }
