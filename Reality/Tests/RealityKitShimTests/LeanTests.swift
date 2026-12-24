@testable import RealityGLES
import RealityKitShim
@testable import RealityParity
import Testing

/// What the port leaves out or makes smaller for a phone's sake.
@MainActor struct LeanTests {
    /// A `half` that is declared is in 16 bits, and one that is built is not.
    @Test(arguments: [
        ("half x = half(1.0);", "mediump float x = half(1.0);"),
        ("half3 mix2(half3 a, const half b) {", "mediump vec3 mix2(mediump vec3 a, const mediump float b) {"),
        ("in half4 c, out half2x2 m", "in mediump vec4 c, out mediump mat2 m"),
        ("highp half3 a; mediump half b;", "highp half3 a; mediump half b;"),
        ("highp\nhalf3 a;\nhalf b;", "highp\nhalf3 a;\nmediump float b;"),
        ("highp /* big */ half3 x;", "highp /* big */ half3 x;"),
        ("x = 1.0; // stays highp\nhalf y;", "x = 1.0; // stays highp\nmediump float y;"),
        ("// half a metre\nhalf /* a */ x; /**/ half y;", "// half a metre\nmediump float /* a */ x; /**/ mediump float y;"),
        ("#define tone(x) \\\n  half3 y = x;\nhalf b;", "#define tone(x) \\\n  half3 y = x;\nmediump float b;"),
        ("#define tone half3 (1.0)", "#define tone half3 (1.0)"),
        ("behalf of; half_way there; x * half;", "behalf of; half_way there; x * half;"),
    ])
    func aDeclaredHalfIsInSixteenBits(_ metal: String, _ glsl: String) {
        #expect(Shaders.halved(metal) == glsl)
    }

    @Test func aHalfOfTheGamesOwnIsLeftAlone() {
        #expect(Shaders.halved("#define half highp float\nhalf x; half2 y;") == "#define half highp float\nhalf x; mediump vec2 y;")
        for define in ["#define MP mediump", "#define MP mediump // phones", "#define MP mediump /* phones\n too */", "# define MP \\\n mediump"] {
            #expect(Shaders.halved(define + "\nMP half3 x;\nhalf y;") == define + "\nMP half3 x;\nmediump float y;")
        }
    }

    /// Two triangles of a square that share no vertex, and a vertex none uses.
    private func square(_ indexType: MTLIndexType, stride: Int = 24, last: UInt32 = 5) throws -> LowLevelMesh {
        let mesh = try LowLevelMesh(descriptor: .init(
            vertexCapacity: 7, vertexAttributes: [.init(semantic: .normal, format: .float3, offset: 0), .init(semantic: .position, format: .float3, offset: stride - 12)],
            vertexLayouts: [.init(bufferIndex: 0, bufferStride: stride)], indexCapacity: 6, indexType: indexType
        ))
        let places: [SIMD3<Float>] = [[0, 0, 0], [1, 0, 0], [0, 0, 1], [0, 0, 1], [1, 0, 0], [1, 0, 1], [9, 9, 9]]
        mesh.withUnsafeMutableBytes(bufferIndex: 0) { bytes in
            for (index, place) in places.enumerated() {
                for axis in 0..<3 { bytes.storeBytes(of: place[axis], toByteOffset: index * stride + stride - 12 + axis * 4, as: Float.self) }
            }
        }
        mesh.withUnsafeMutableIndices { bytes in
            for (index, vertex) in [0, 1, 2, 3, 4, last].enumerated() {
                if indexType == .uint16 { bytes.storeBytes(of: UInt16(vertex), toByteOffset: index * 2, as: UInt16.self) } else { bytes.storeBytes(of: vertex, toByteOffset: index * 4, as: UInt32.self) }
            }
        }
        return mesh
    }

    /// What comes of it, a few indices at a time.
    private func join(_ mesh: LowLevelMesh) throws -> JoinedPlaces? {
        var joined = try #require(JoinedPlaces(mesh))
        while true {
            var budget = 4
            switch joined.go(on: &budget) {
            case .unfinished: #expect(budget == 0)
            case .finished: return joined
            case .useless: return nil
            }
        }
    }

    /// For a shadow each place is there once, in the triangles' order.
    @Test func anOutlineHasEachPlaceOnce() throws {
        let places: [Float] = [0, 0, 0, 1, 0, 0, 0, 0, 1, 1, 0, 1]
        let short = try #require(try join(square(.uint16)))
        #expect(short.places.map(Float.init(bitPattern:)) == places)
        #expect(short.indices.withUnsafeBytes { Array($0.bindMemory(to: UInt16.self)) } == [0, 1, 2, 2, 1, 3])
        let long = try #require(try join(square(.uint32)))
        #expect(long.places == short.places)
        #expect(long.indices.withUnsafeBytes { Array($0.bindMemory(to: UInt32.self)) } == [0, 1, 2, 2, 1, 3])
    }

    @Test func aMeshWhoseIndicesRunPastItsVerticesHasNoOutline() throws {
        #expect(try join(square(.uint32, last: 7)) == nil)
    }
}
