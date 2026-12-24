#if SPRITEKIT_SHIM
import SpriteKitShim

public enum CollisionCastQueryType: Hashable, Sendable {
    /// Only the nearest.
    case nearest
    /// All there are, the nearest first.
    case all
    /// Any one: Apple's gives the nearest, and so does this.
    case any
}

/// Where a ray met one of an entity's shapes.
public struct CollisionCastHit: Equatable {
    /// Which triangle of a mesh it met, and where in it: how much of its
    /// second and third corners there is in the place.
    public struct TriangleHit: Equatable, Sendable {
        public let faceIndex: Int
        public let uv: SIMD2<Float>
    }

    public let entity: Entity
    public let position: SIMD3<Float>
    public let normal: SIMD3<Float>
    /// From where the ray began.
    public let distance: Float
    /// For a static mesh alone.
    public let triangleHit: TriangleHit?
    /// Which of the component's shapes.
    public let shapeIndex: Int
}

/// What a renderer shows, for asking what is where in it.
@preconcurrency @MainActor public class Scene {
    public let name: String
    private weak var renderer: RealityRenderer?

    private static var count = 0

    init(_ renderer: RealityRenderer) {
        Self.count += 1
        name = "RealityRenderer.scene-\(Self.count)"
        self.renderer = renderer
    }

    public func findEntity(named name: String) -> Entity? {
        for root in renderer?.roots ?? [] {
            if let found = root.findEntity(named: name) { return found }
        }
        return nil
    }

    public func findEntity(id: Entity.ID) -> Entity? {
        var left = renderer?.roots ?? []
        while let entity = left.popLast() {
            if entity.id == id { return entity }
            left += entity.childEntities
        }
        return nil
    }

    /// What a ray meets of the shapes in the entities' `CollisionComponent`s
    /// as everything is now, with no frame needed in between. `length` counts
    /// in lengths of `direction`, and what comes back is in the space of
    /// `referenceEntity`, as the ray is.
    public func raycast(
        origin: SIMD3<Float>, direction: SIMD3<Float>, length: Float = 100, query: CollisionCastQueryType = .all, mask: CollisionGroup = .all, relativeTo referenceEntity: Entity? = nil
    ) -> [CollisionCastHit] {
        guard let renderer else { return [] }
        var ray = Ray(origin: origin, direction: direction, limit: 0, isForAll: query == .all, mask: mask)
        let reference = referenceEntity?.worldMatrix
        if let referenceEntity, let reference {
            guard referenceEntity.isActive, referenceEntity.root.renderer === renderer else { return [] }
            // From a flat one there is no way back.
            let axes = reference.upperLeft, most = RealityKitShim.length(axes.columns.0) * RealityKitShim.length(axes.columns.1) * RealityKitShim.length(axes.columns.2)
            guard abs(axes.determinant) > most * 1e-6 else { return [] }
            ray.origin = reference.transform(point: origin)
            ray.direction = reference.transform(direction: direction)
        }
        let size = RealityKitShim.length(ray.direction)
        ray.limit = length * size
        guard size > 0, ray.limit > 0, ray.limit.isFinite, dot(ray.origin, ray.origin).isFinite else { return [] }
        ray.direction /= size
        for root in renderer.roots { root.cast(&ray, in: .identity) }
        // Of those as far away the later one is the nearest, as Apple's.
        var hits = ray.hits
        if ray.isForAll { hits.sort { $0.distance < $1.distance } }
        guard let reference else { return hits }
        let back = reference.inverse, turned = back.normalMatrix
        return hits.map { hit in
            let position = back.transform(point: hit.position)
            return CollisionCastHit(
                entity: hit.entity, position: position, normal: turned * hit.normal, distance: RealityKitShim.length(position - origin), triangleHit: hit.triangleHit, shapeIndex: hit.shapeIndex
            )
        }
    }

    public func raycast(
        from startPosition: SIMD3<Float>, to endPosition: SIMD3<Float>, query: CollisionCastQueryType = .all, mask: CollisionGroup = .all, relativeTo referenceEntity: Entity? = nil
    ) -> [CollisionCastHit] {
        raycast(origin: startPosition, direction: endPosition - startPosition, length: 1, query: query, mask: mask, relativeTo: referenceEntity)
    }
}

/// A ray in the world, and what it has met.
struct Ray {
    var origin: SIMD3<Float>
    /// Of length 1.
    var direction: SIMD3<Float>
    /// Nothing farther counts. The nearest so far, if only that is asked for.
    var limit: Float
    let isForAll: Bool
    let mask: CollisionGroup
    var hits: [CollisionCastHit] = []

    /// Whether it passes within `radius` of a place.
    func passes(_ place: SIMD3<Float>, within radius: Float) -> Bool {
        let off = place - origin, along = min(max(dot(off, direction), 0), limit), aside = off - direction * along
        return dot(aside, aside) <= radius * radius
    }
}

extension Entity {
    /// The scene of the renderer that has it. Nil in none.
    public var scene: Scene? { root.renderer?.scene }

    fileprivate func cast(_ ray: inout Ray, in parent: float4x4) {
        guard isEnabled else { return }
        let matrix = parent * transform.matrix
        if hasOtherComponents, let collision = components[CollisionComponent.self] { meet(&ray, collision, matrix) }
        for child in childEntities { child.cast(&ray, in: matrix) }
    }

    private func meet(_ ray: inout Ray, _ collision: CollisionComponent, _ matrix: float4x4) {
        // Its own mask only matters if it has nothing in it, as Apple's.
        guard !collision.filter.group.isDisjoint(with: ray.mask), !collision.filter.mask.isEmpty else { return }
        let axes = matrix.upperLeft, place = matrix.columns.3.xyz
        let largest = max(length(axes.columns.0), length(axes.columns.1), length(axes.columns.2))
        // Most are nowhere near. A little more than they reach, for rounding.
        let near = collision.shapes.contains { ray.passes(place, within: $0.reach * largest * 1.001 + 1e-4 + length(place - ray.origin) * 1e-5) }
        // One turned inside out isn't met at all, as on Apple.
        guard near, axes.determinant > 0 else { return }
        let world = Transform(matrix: matrix), turn = simd_float3x3(world.rotation), unturn = turn.transpose
        // What is round knows one scale, and holds the entity's others to it.
        let scale = collision.shapes.contains { $0.form.isRound } ? SIMD3(repeating: world.scale.x) : world.scale
        let origin = unturn * (ray.origin - place), direction = unturn * ray.direction
        for (index, shape) in collision.shapes.enumerated() {
            let back = shape.turn.transpose
            shape.form.hits(from: back * (origin - shape.place * scale), along: back * direction, within: ray.limit, scale: scale, everywhere: ray.isForAll) { hit in
                // Of those as far away the later one stays.
                guard ray.isForAll || hit.distance <= ray.limit else { return }
                let normal = turn * (shape.turn * hit.normal), size = length(normal)
                let found = CollisionCastHit(
                    entity: self, position: ray.origin + ray.direction * hit.distance, normal: size > 0 ? normal / size : normal, distance: hit.distance,
                    triangleHit: hit.triangle.map { .init(faceIndex: $0.index, uv: $0.uv) }, shapeIndex: index
                )
                if ray.isForAll {
                    ray.hits.append(found)
                } else {
                    ray.hits = [found]
                    ray.limit = hit.distance
                }
            }
        }
    }
}
#endif
