import Foundation

// `import simd`'s functions of vectors, by the names Swift has them under
// (`normalize`) and those that C has (`simd_normalize`). What each gives for a
// vector of no length, or past an end, is what Apple's gives. Each is compiled
// into what calls it, so that a game that calls none carries none.

@_alwaysEmitIntoClient public func dot<T: SIMD>(_ x: T, _ y: T) -> T.Scalar where T.Scalar: FloatingPoint { (x * y).sum() }
@_alwaysEmitIntoClient public func length_squared<T: SIMD>(_ x: T) -> T.Scalar where T.Scalar: FloatingPoint { dot(x, x) }
@_alwaysEmitIntoClient public func length<T: SIMD>(_ x: T) -> T.Scalar where T.Scalar: FloatingPoint { dot(x, x).squareRoot() }
@_alwaysEmitIntoClient public func distance_squared<T: SIMD>(_ x: T, _ y: T) -> T.Scalar where T.Scalar: FloatingPoint { length_squared(x - y) }
@_alwaysEmitIntoClient public func distance<T: SIMD>(_ x: T, _ y: T) -> T.Scalar where T.Scalar: FloatingPoint { length(x - y) }
/// Not numbers, for a vector of no length.
@_alwaysEmitIntoClient public func normalize<T: SIMD>(_ x: T) -> T where T.Scalar: FloatingPoint { x / length(x) }
@_alwaysEmitIntoClient public func cross<S: FloatingPoint & SIMDScalar>(_ x: SIMD3<S>, _ y: SIMD3<S>) -> SIMD3<S> {
    SIMD3(x.y * y.z - x.z * y.y, x.z * y.x - x.x * y.z, x.x * y.y - x.y * y.x)
}
@_alwaysEmitIntoClient public func project<T: SIMD>(_ x: T, _ y: T) -> T where T.Scalar: FloatingPoint { y * (dot(x, y) / dot(y, y)) }
@_alwaysEmitIntoClient public func reflect<T: SIMD>(_ x: T, n: T) -> T where T.Scalar: FloatingPoint { x - n * (2 * dot(x, n)) }
@_alwaysEmitIntoClient public func refract<T: SIMD>(_ x: T, n: T, eta: T.Scalar) -> T where T.Scalar: FloatingPoint {
    let along = dot(x, n), left = 1 - eta * eta * (1 - along * along)
    return left >= 0 ? x * eta - n * (eta * along + left.squareRoot()) : T()
}

@_alwaysEmitIntoClient public func mix<T: SIMD>(_ x: T, _ y: T, t: T) -> T where T.Scalar: FloatingPoint { x + (y - x) * t }
@_alwaysEmitIntoClient public func mix<T: SIMD>(_ x: T, _ y: T, t: T.Scalar) -> T where T.Scalar: FloatingPoint { x + (y - x) * t }
@_alwaysEmitIntoClient public func clamp<T: SIMD>(_ x: T, min low: T, max high: T) -> T where T.Scalar: FloatingPoint { x.clamped(lowerBound: low, upperBound: high) }
@_alwaysEmitIntoClient public func clamp<T: SIMD>(_ x: T, min low: T.Scalar, max high: T.Scalar) -> T where T.Scalar: FloatingPoint { clamp(x, min: T(repeating: low), max: T(repeating: high)) }
@_alwaysEmitIntoClient public func step<T: SIMD>(_ x: T, edge: T) -> T where T.Scalar: FloatingPoint { T(repeating: 1).replacing(with: 0, where: x .< edge) }
@_alwaysEmitIntoClient public func smoothstep<T: SIMD>(_ x: T, edge0: T, edge1: T) -> T where T.Scalar: FloatingPoint {
    let t = clamp((x - edge0) / (edge1 - edge0), min: 0, max: 1)
    return t * t * (3 - 2 * t)
}

@_alwaysEmitIntoClient public func abs<T: SIMD>(_ x: T) -> T where T.Scalar: FloatingPoint { x.replacing(with: T() - x, where: x .<= 0) }
@_alwaysEmitIntoClient public func sign<T: SIMD>(_ x: T) -> T where T.Scalar: FloatingPoint { T().replacing(with: 1, where: x .> 0).replacing(with: -1, where: x .< 0) }
@_alwaysEmitIntoClient public func floor<T: SIMD>(_ x: T) -> T where T.Scalar: FloatingPoint { x.rounded(.down) }
@_alwaysEmitIntoClient public func ceil<T: SIMD>(_ x: T) -> T where T.Scalar: FloatingPoint { x.rounded(.up) }
@_alwaysEmitIntoClient public func trunc<T: SIMD>(_ x: T) -> T where T.Scalar: FloatingPoint { x.rounded(.towardZero) }
/// Under 1, always, whatever the rounding, and for what isn't a number too.
@_alwaysEmitIntoClient public func fract<T: SIMD>(_ x: T) -> T where T.Scalar: FloatingPoint {
    let part = x - x.rounded(.down), most = T(repeating: T.Scalar(1).nextDown)
    return most.replacing(with: part, where: part .< most)
}
@_alwaysEmitIntoClient public func min<T: SIMD>(_ x: T, _ y: T) -> T where T.Scalar: FloatingPoint { pointwiseMin(x, y) }
@_alwaysEmitIntoClient public func min<T: SIMD>(_ x: T, _ y: T.Scalar) -> T where T.Scalar: FloatingPoint { pointwiseMin(x, T(repeating: y)) }
@_alwaysEmitIntoClient public func max<T: SIMD>(_ x: T, _ y: T) -> T where T.Scalar: FloatingPoint { pointwiseMax(x, y) }
@_alwaysEmitIntoClient public func max<T: SIMD>(_ x: T, _ y: T.Scalar) -> T where T.Scalar: FloatingPoint { pointwiseMax(x, T(repeating: y)) }
@_alwaysEmitIntoClient public func reduce_add<T: SIMD>(_ x: T) -> T.Scalar where T.Scalar: FloatingPoint { x.sum() }
@_alwaysEmitIntoClient public func reduce_min<T: SIMD>(_ x: T) -> T.Scalar where T.Scalar: FloatingPoint { x.min() }
@_alwaysEmitIntoClient public func reduce_max<T: SIMD>(_ x: T) -> T.Scalar where T.Scalar: FloatingPoint { x.max() }
@_alwaysEmitIntoClient public func recip<T: SIMD>(_ x: T) -> T where T.Scalar: FloatingPoint { 1 / x }
@_alwaysEmitIntoClient public func rsqrt<T: SIMD>(_ x: T) -> T where T.Scalar: FloatingPoint { 1 / x.squareRoot() }

@_alwaysEmitIntoClient public func simd_length_squared<T: SIMD>(_ x: T) -> T.Scalar where T.Scalar: FloatingPoint { length_squared(x) }
@_alwaysEmitIntoClient public func simd_distance<T: SIMD>(_ x: T, _ y: T) -> T.Scalar where T.Scalar: FloatingPoint { distance(x, y) }
@_alwaysEmitIntoClient public func simd_distance_squared<T: SIMD>(_ x: T, _ y: T) -> T.Scalar where T.Scalar: FloatingPoint { distance_squared(x, y) }
@_alwaysEmitIntoClient public func simd_project<T: SIMD>(_ x: T, _ y: T) -> T where T.Scalar: FloatingPoint { project(x, y) }
@_alwaysEmitIntoClient public func simd_reflect<T: SIMD>(_ x: T, _ n: T) -> T where T.Scalar: FloatingPoint { reflect(x, n: n) }
@_alwaysEmitIntoClient public func simd_refract<T: SIMD>(_ x: T, _ n: T, _ eta: T.Scalar) -> T where T.Scalar: FloatingPoint { refract(x, n: n, eta: eta) }
@_alwaysEmitIntoClient public func simd_clamp<T: SIMD>(_ x: T, _ low: T, _ high: T) -> T where T.Scalar: FloatingPoint { clamp(x, min: low, max: high) }
@_alwaysEmitIntoClient public func simd_step<T: SIMD>(_ edge: T, _ x: T) -> T where T.Scalar: FloatingPoint { step(x, edge: edge) }
@_alwaysEmitIntoClient public func simd_smoothstep<T: SIMD>(_ edge0: T, _ edge1: T, _ x: T) -> T where T.Scalar: FloatingPoint { smoothstep(x, edge0: edge0, edge1: edge1) }
@_alwaysEmitIntoClient public func simd_abs<T: SIMD>(_ x: T) -> T where T.Scalar: FloatingPoint { abs(x) }
@_alwaysEmitIntoClient public func simd_sign<T: SIMD>(_ x: T) -> T where T.Scalar: FloatingPoint { sign(x) }
@_alwaysEmitIntoClient public func simd_fract<T: SIMD>(_ x: T) -> T where T.Scalar: FloatingPoint { fract(x) }
@_alwaysEmitIntoClient public func simd_reduce_add<T: SIMD>(_ x: T) -> T.Scalar where T.Scalar: FloatingPoint { x.sum() }
@_alwaysEmitIntoClient public func simd_reduce_min<T: SIMD>(_ x: T) -> T.Scalar where T.Scalar: FloatingPoint { x.min() }
@_alwaysEmitIntoClient public func simd_reduce_max<T: SIMD>(_ x: T) -> T.Scalar where T.Scalar: FloatingPoint { x.max() }
@_alwaysEmitIntoClient public func simd_mix(_ x: Float, _ y: Float, _ t: Float) -> Float { x + (y - x) * t }
