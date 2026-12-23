#if SPRITEKIT_SHIM
import SpriteKitShim

// The module's own vector arithmetic. Not public: a game's free functions
// (`normalize`, `simd_cross`) are the `simd` module's.

func dot(_ a: SIMD3<Float>, _ b: SIMD3<Float>) -> Float { (a * b).sum() }

func length(_ v: SIMD3<Float>) -> Float { dot(v, v).squareRoot() }

func cross(_ a: SIMD3<Float>, _ b: SIMD3<Float>) -> SIMD3<Float> {
    SIMD3(a.y * b.z - a.z * b.y, a.z * b.x - a.x * b.z, a.x * b.y - a.y * b.x)
}

/// Nil for a vector too short to have a direction.
func direction(_ v: SIMD3<Float>, longerThan limit: Float = 0) -> SIMD3<Float>? {
    let l = length(v)
    return l > limit ? v / l : nil
}

extension SIMD4 where Scalar == Float {
    var xyz: SIMD3<Float> { SIMD3(x, y, z) }
}

extension simd_float4x4 {
    static let identity = simd_float4x4(1)

    var upperLeft: simd_float3x3 { simd_float3x3(columns.0.xyz, columns.1.xyz, columns.2.xyz) }

    func transform(point p: SIMD3<Float>) -> SIMD3<Float> { (self * SIMD4(p, 1)).xyz }
    func transform(direction d: SIMD3<Float>) -> SIMD3<Float> { (self * SIMD4(d, 0)).xyz }

    /// What turns this matrix's normals: its inverse, transposed.
    var normalMatrix: simd_float3x3 { upperLeft.inverse.transpose }
}

#if canImport(Darwin)
/// simd's name for it. The 2D shim leaves the name to Apple's own type on a
/// Mac, where its tests compare the two.
public typealias simd_quatf = Quaternion
#endif
#endif
