#if SPRITEKIT_SHIM
import Foundation
import SpriteKitShim

/// An axis-aligned box. An empty one is inside out, from +∞ to −∞, so a
/// union with it is the other box.
public struct BoundingBox: Hashable, Sendable, Codable {
    public static let empty = BoundingBox()

    public var min = SIMD3<Float>(repeating: .infinity)
    public var max = SIMD3<Float>(repeating: -.infinity)

    public init() {}

    public init(min: SIMD3<Float>, max: SIMD3<Float>) {
        self.min = min
        self.max = max
    }

    public var isEmpty: Bool { min.x > max.x || min.y > max.y || min.z > max.z }
    public var center: SIMD3<Float> { isEmpty ? SIMD3() : (min + max) * 0.5 }
    public var extents: SIMD3<Float> { isEmpty ? SIMD3() : max - min }
    public var boundingRadius: Float { length(extents) * 0.5 }

    public func union(_ point: SIMD3<Float>) -> BoundingBox {
        BoundingBox(min: pointwiseMin(min, point), max: pointwiseMax(max, point))
    }

    public mutating func formUnion(_ point: SIMD3<Float>) { self = union(point) }

    public func union(_ other: BoundingBox) -> BoundingBox {
        BoundingBox(min: pointwiseMin(min, other.min), max: pointwiseMax(max, other.max))
    }

    public mutating func formUnion(_ other: BoundingBox) { self = union(other) }

    public func contains(_ point: SIMD3<Float>) -> Bool {
        all(point .>= min) && all(point .<= max)
    }

    public func contains(_ boundingBox: BoundingBox) -> Bool {
        !boundingBox.isEmpty && all(boundingBox.min .>= min) && all(boundingBox.max .<= max)
    }

    public func intersects(_ boundingBox: BoundingBox) -> Bool {
        all(boundingBox.min .<= max) && all(boundingBox.max .>= min)
    }

    /// The box round this one's eight corners, transformed.
    public func transformed(by transform: float4x4) -> BoundingBox {
        guard !isEmpty else { return self }
        let middle = transform.transform(point: (min + max) * 0.5)
        let half = (max - min) * 0.5
        let m = transform.upperLeft.columns
        let reach = magnitude(m.0) * half.x + magnitude(m.1) * half.y + magnitude(m.2) * half.z
        return BoundingBox(min: middle - reach, max: middle + reach)
    }

    public mutating func transform(by transform: float4x4) { self = transformed(by: transform) }

    public func distanceSquared(toPoint point: SIMD3<Float>) -> Float {
        let outside = point - point.clamped(lowerBound: min, upperBound: max)
        return dot(outside, outside)
    }

    private func magnitude(_ v: SIMD3<Float>) -> SIMD3<Float> { SIMD3(abs(v.x), abs(v.y), abs(v.z)) }
}
#endif
