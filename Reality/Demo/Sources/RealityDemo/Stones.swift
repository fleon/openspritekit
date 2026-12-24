import Foundation
import PlatformReality
import SpriteKitShim

/// `-Stones <count>`: a field of stones in place of the posts, to see a whole
/// scene of millions of triangles: 2,976 each, of twelve shapes, every one an
/// entity of its own.
@available(iOS 26.0, macCatalyst 26.0, *)
@MainActor enum Stones {
    static let count = argument("-Stones").flatMap(Int.init) ?? 0

    static func field() throws -> Entity {
        let field = Entity(), shapes = try (0..<12).map(shape)
        let materials = [SKColor(red: 0.62, green: 0.6, blue: 0.57, alpha: 1), SKColor(red: 0.5, green: 0.53, blue: 0.58, alpha: 1), SKColor(red: 0.68, green: 0.58, blue: 0.48, alpha: 1)].map { Stage.plain($0, roughness: 0.85) }
        // Closer together the more there are.
        let step = 14 / Float(max(count, 1)).squareRoot()
        for index in 0..<count {
            let stone = ModelEntity(mesh: shapes[index % shapes.count], materials: [materials[index * 7 % materials.count]])
            let angle = Float(index) * 2.399963, reach = 4.8 + step * Float(index).squareRoot(), size = 0.12 + 0.03 * Float(index * 5 % 8)
            stone.position = SIMD3(cos(angle) * reach, size * 0.3, sin(angle) * reach)
            stone.orientation = simd_quatf(angle: Float(index), axis: SIMD3(0, 1, 0))
            stone.scale = SIMD3(size * 1.2, size * 0.8, size)
            field.addChild(stone)
        }
        return field
    }

    /// A ball whose surface goes in and out in a few waves.
    private static func shape(_ index: Int) throws -> MeshResource {
        let sides = 48, rings = 32
        let waves: [(depth: Float, along: SIMD3<Float>, from: Float)] = (0..<5).map { wave in
            let turn = Float(index * 5 + wave) * 2.399963, up = Float(wave - 2) * 0.4
            return (0.13 / Float(wave + 1), SIMD3(cos(turn), up, sin(turn)) * Float(wave + 2), turn)
        }
        var descriptor = MeshDescriptor(name: "stone"), positions: [SIMD3<Float>] = [], normals: [SIMD3<Float>] = [], indices: [UInt32] = []
        for ring in 0...rings {
            for side in 0...sides {
                let down = Float(ring) / Float(rings) * .pi, round = Float(side % sides) / Float(sides) * 2 * .pi
                let out = SIMD3(sin(down) * cos(round), cos(down), sin(down) * sin(round))
                var reach: Float = 1, slope = SIMD3<Float>()
                for wave in waves {
                    let at = (out * wave.along).sum() + wave.from
                    reach += wave.depth * sin(at)
                    slope += wave.depth * cos(at) * wave.along
                }
                positions.append(out * reach)
                let normal = out * reach - (slope - out * (out * slope).sum())
                normals.append(normal / (normal * normal).sum().squareRoot())
                guard ring < rings, side < sides else { continue }
                let a = UInt32(ring * (sides + 1) + side), under = a + UInt32(sides) + 1
                if ring > 0 { indices += [a, a + 1, under] }
                if ring < rings - 1 { indices += [a + 1, under + 1, under] }
            }
        }
        descriptor.positions = .init(positions)
        descriptor.normals = .init(normals)
        descriptor.primitives = .triangles(indices)
        return try .generate(from: [descriptor])
    }
}

/// What a launch argument is followed by.
func argument(_ name: String) -> String? {
    CommandLine.arguments.firstIndex(of: name).flatMap { CommandLine.arguments.dropFirst($0 + 1).first }
}
