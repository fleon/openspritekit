#if SPRITEKIT_SHIM
import Foundation
import SpriteKitShim

/// A scale, then a turn, then a move.
public struct Transform: Component, Equatable, Hashable, Codable, Sendable {
    public static let identity = Transform()

    public var scale: SIMD3<Float>
    public var rotation: simd_quatf
    public var translation: SIMD3<Float>

    public init() { self.init(scale: SIMD3(1, 1, 1)) }

    public init(scale: SIMD3<Float> = SIMD3(1, 1, 1), rotation: simd_quatf = simd_quatf(ix: 0, iy: 0, iz: 0, r: 1), translation: SIMD3<Float> = SIMD3(0, 0, 0)) {
        self.scale = scale
        self.rotation = rotation
        self.translation = translation
    }

    /// Turns by `pitch` about x, `yaw` about y and `roll` about z, in radians:
    /// roll first, then pitch, then yaw.
    public init(pitch x: Float = 0, yaw y: Float = 0, roll z: Float = 0) {
        let turn = simd_quatf(angle: y, axis: SIMD3(0, 1, 0)) * simd_quatf(angle: x, axis: SIMD3(1, 0, 0)) * simd_quatf(angle: z, axis: SIMD3(0, 0, 1))
        self.init(rotation: turn)
    }

    /// The scale is each column's length, and the turn is what's left with
    /// the skew taken out: x keeps its direction, and y its plane with x. A
    /// mirrored matrix comes out scaled by a negative number on all three
    /// axes, whichever it was mirrored in.
    public init(matrix: float4x4) {
        var m = matrix.upperLeft
        let isMirrored = !(m.determinant > 0)
        if isMirrored { m = simd_float3x3(-m.columns.0, -m.columns.1, -m.columns.2) }
        let size = SIMD3(length(m.columns.0), length(m.columns.1), length(m.columns.2))
        var turn = simd_quatf(ix: 0, iy: 0, iz: 0, r: 1)
        if let x = direction(m.columns.0), let y = direction(m.columns.1 - x * dot(x, m.columns.1)) {
            turn = simd_quatf(simd_float3x3(x, y, cross(x, y)))
        }
        self.init(scale: isMirrored ? -size : size, rotation: turn, translation: matrix.columns.3.xyz)
    }

    public var matrix: float4x4 {
        get {
            let turn = simd_float3x3(rotation).columns
            return float4x4(SIMD4(turn.0 * scale.x, 0), SIMD4(turn.1 * scale.y, 0), SIMD4(turn.2 * scale.z, 0), SIMD4(translation, 1))
        }
        set { self = Transform(matrix: newValue) }
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(scale)
        hasher.combine(rotation.vector)
        hasher.combine(translation)
    }

    private enum CodingKeys: String, CodingKey { case scale, rotation, translation }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            scale: try values.decode(SIMD3<Float>.self, forKey: .scale),
            rotation: simd_quatf(vector: try values.decode(SIMD4<Float>.self, forKey: .rotation)),
            translation: try values.decode(SIMD3<Float>.self, forKey: .translation)
        )
    }

    public func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(scale, forKey: .scale)
        try values.encode(rotation.vector, forKey: .rotation)
        try values.encode(translation, forKey: .translation)
    }
}
#endif
