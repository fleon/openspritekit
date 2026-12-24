#if canImport(Darwin)
import simd
import SimdFunctions
import Testing

/// Apple's own answer and the runtime's, for the same vectors.
@Suite struct SimdFunctionsTests {
    private typealias V3 = SIMD3<Float>
    private let a = V3(1, 2, 3), b = V3(-0.5, 4, 0.25), z = V3(), e = V3(0.2, 0.5, 0.9)

    /// Alike to the last digit but one, or both not a number.
    private func expect(_ apple: V3, _ ours: V3, _ name: String) {
        for i in 0..<3 {
            #expect(apple[i] == ours[i] || (apple[i].isNaN && ours[i].isNaN) || Swift.abs(apple[i] - ours[i]) <= apple[i].ulp * 2, "\(name): \(apple), not \(ours)")
        }
    }

    private func expect(_ apple: Float, _ ours: Float, _ name: String) { expect(V3(repeating: apple), V3(repeating: ours), name) }

    @Test func lengths() {
        expect(simd.dot(a, b), SimdFunctions.dot(a, b), "dot")
        expect(simd.cross(a, b), SimdFunctions.cross(a, b), "cross")
        expect(simd.length(a), SimdFunctions.length(a), "length")
        expect(simd.length_squared(a), SimdFunctions.length_squared(a), "length_squared")
        expect(simd.distance(a, b), SimdFunctions.distance(a, b), "distance")
        expect(simd.distance_squared(a, b), SimdFunctions.distance_squared(a, b), "distance_squared")
        expect(simd.normalize(a), SimdFunctions.normalize(a), "normalize")
        expect(simd.normalize(z), SimdFunctions.normalize(z), "normalize of nothing")
        expect(simd.project(a, b), SimdFunctions.project(a, b), "project")
    }

    @Test func directions() {
        let n = simd.normalize(b), i = simd.normalize(a)
        expect(simd.reflect(a, n: n), SimdFunctions.reflect(a, n: n), "reflect")
        expect(simd.refract(i, n: -n, eta: 0.7), SimdFunctions.refract(i, n: -n, eta: 0.7), "refract")
        expect(simd.refract(i, n: n, eta: 5), SimdFunctions.refract(i, n: n, eta: 5), "refract past the last angle")
    }

    @Test func steps() {
        expect(simd.mix(a, b, t: 0.25), SimdFunctions.mix(a, b, t: 0.25), "mix")
        expect(simd.mix(a, b, t: e), SimdFunctions.mix(a, b, t: e), "mix by each")
        expect(simd.clamp(a, min: 1.5, max: 2.5), SimdFunctions.clamp(a, min: 1.5, max: 2.5), "clamp")
        expect(simd.clamp(a, min: b, max: b + 1), SimdFunctions.clamp(a, min: b, max: b + 1), "clamp by each")
        expect(simd.step(a, edge: V3(1, 2.5, 2)), SimdFunctions.step(a, edge: V3(1, 2.5, 2)), "step")
        expect(simd.smoothstep(e, edge0: z, edge1: V3(repeating: 0.8)), SimdFunctions.smoothstep(e, edge0: z, edge1: V3(repeating: 0.8)), "smoothstep")
    }

    @Test func eachPart() {
        expect(simd.abs(b), SimdFunctions.abs(b), "abs")
        expect(simd.sign(V3(-2, 0, 3)), SimdFunctions.sign(V3(-2, 0, 3)), "sign")
        expect(simd.floor(b), SimdFunctions.floor(b), "floor")
        expect(simd.ceil(b), SimdFunctions.ceil(b), "ceil")
        expect(simd.trunc(b), SimdFunctions.trunc(b), "trunc")
        expect(simd.fract(b), SimdFunctions.fract(b), "fract")
        for odd in [V3(-1e-9, -0.0, .nan), V3(.infinity, -.infinity, 1)] {
            expect(simd.fract(odd), SimdFunctions.fract(odd), "fract of \(odd)")
            expect(1 / simd.abs(odd), 1 / SimdFunctions.abs(odd), "abs of \(odd)")
            expect(simd.step(odd, edge: V3()), SimdFunctions.step(odd, edge: V3()), "step of \(odd)")
            expect(simd.step(V3(), edge: odd), SimdFunctions.step(V3(), edge: odd), "step from \(odd)")
        }
        #expect(simd.fract(SIMD2<Double>(-1e-17, 0.5)) == SimdFunctions.fract(SIMD2<Double>(-1e-17, 0.5)))
        expect(simd.recip(a), SimdFunctions.recip(a), "recip")
        expect(simd.rsqrt(a), SimdFunctions.rsqrt(a), "rsqrt")
        expect(simd.min(a, b), SimdFunctions.min(a, b), "min")
        expect(simd.max(a, 1.5), SimdFunctions.max(a, 1.5), "max")
        expect(simd.reduce_add(a), SimdFunctions.reduce_add(a), "reduce_add")
        expect(simd.reduce_min(b), SimdFunctions.reduce_min(b), "reduce_min")
        expect(simd.reduce_max(b), SimdFunctions.reduce_max(b), "reduce_max")
    }
}
#endif
