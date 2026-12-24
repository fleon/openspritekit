import Foundation
#if SPRITEKIT_SHIM
import RealityKitShim
#else
import AppKit
import RealityKit
import simd
#endif

/// Rays sent through the same shapes on both sides. Apple's answers are kept
/// in `Pictures/picking.json`, and the port's tests hold it to them.
@MainActor enum Picking {
    static let randomCount = ProcessInfo.processInfo.environment["PICKS"].flatMap(UInt64.init) ?? 60

    static func measure() async throws -> [String: [Float]] {
        var results: [String: [Float]] = [:]
        for seed in 0..<randomCount { results["random \(seed)"] = try await random(seed) }
        for (name, run) in cases {
            let stage = try Stage()
            try await run(stage)
            results[name] = stage.log
        }
        return results
    }

    /// Shapes of every kind, anywhere, and rays from all sides.
    static func random(_ seed: UInt64) async throws -> [Float] {
        var chance = Clips.Chance(state: seed &* 7919)
        let stage = try Stage()
        func number(_ range: ClosedRange<Int>) -> Float { Float(chance.whole(range)) / 16 }
        func vector(_ reach: Int) -> V3 { V3(number(-reach...reach), number(-reach...reach), number(-reach...reach)) }
        func turn() -> simd_quatf {
            let v = vector(16) + V3(0.03, 0, 0)
            return simd_quatf(angle: number(-48...48), axis: v / (v * v).sum().squareRoot())
        }
        func place(_ reach: Int) -> Transform {
            let even = number(8...32), scale = chance.roll(2) ? V3(repeating: 1) : chance.roll(2) ? V3(repeating: even) : V3(number(8...32), number(8...32), number(8...32))
            return Transform(scale: chance.roll(12) ? scale * V3(-1, 1, 1) : scale, rotation: chance.roll(3) ? simd_quatf(ix: 0, iy: 0, iz: 0, r: 1) : turn(), translation: vector(reach))
        }
        func shape() async throws -> ShapeResource {
            let made: ShapeResource
            switch chance.whole(0...5) {
            case 0: made = .generateSphere(radius: number(4...24))
            case 1: made = .generateBox(size: V3(number(4...40), number(4...40), number(4...40)))
            case 2: made = .generateCapsule(height: number(8...64), radius: number(2...16))
            case 3: made = try await .generateConvex(from: (0..<chance.whole(4...24)).map { _ in vector(20) })
            case 4: made = try await .generateStaticMesh(from: chance.roll(2) ? .generateBox(size: number(8...32)) : .generateCone(height: number(8...32), radius: number(8...24)))
            default:
                let points = (0..<12).map { _ in vector(24) }
                made = try await .generateStaticMesh(positions: points, faceIndices: (0..<30).map { _ in UInt16(chance.whole(0...11)) })
            }
            return chance.roll(2) ? made : chance.roll(2) ? made.offsetBy(translation: vector(16)) : made.offsetBy(rotation: turn(), translation: vector(16))
        }
        for _ in 0..<chance.whole(3...9) {
            let entity = Entity()
            entity.transform = place(48)
            var shapes: [ShapeResource] = []
            for _ in 0..<chance.pick([0, 1, 1, 1, 1, 2, 3]) { shapes.append(try await shape()) }
            let filter = chance.roll(4) ? CollisionFilter(group: .init(rawValue: UInt32(chance.whole(0...7))), mask: .init(rawValue: UInt32(chance.whole(0...3)))) : .default
            if !shapes.isEmpty { entity.components.set(CollisionComponent(shapes: shapes, mode: chance.roll(5) ? .trigger : .default, filter: filter)) }
            entity.isEnabled = !chance.roll(12)
            stage.add(entity, to: stage.entities.isEmpty || chance.roll(2) ? nil : chance.pick(stage.entities))
        }
        for _ in 0..<24 {
            // Towards one of them, or near it.
            let from = vector(160), reference = chance.roll(3) ? chance.pick(stage.entities) : nil
            var towards = chance.pick(stage.entities).position(relativeTo: nil) + vector(12)
            var origin = from
            if let reference {
                (origin, towards) = (reference.convert(position: from, from: nil), reference.convert(position: towards, from: nil))
                guard origin.x.isFinite else { continue }
            }
            let mask: CollisionGroup = chance.roll(4) ? .init(rawValue: UInt32(chance.whole(0...7))) : .all
            let query: CollisionCastQueryType = chance.pick([.all, .all, .nearest, .any])
            if chance.roll(2) {
                stage.hits(stage.scene.raycast(origin: origin, direction: towards - origin, length: chance.pick([0.5, 1, 4, 100]), query: query, mask: mask, relativeTo: reference), isAny: query == .any)
            } else {
                stage.hits(stage.scene.raycast(from: origin, to: towards, query: query, mask: mask, relativeTo: reference), isAny: query == .any)
            }
        }
        return stage.log
    }

    /// How many of 2,000 rays meet a mesh right at the edges its triangles share.
    static func edges(from distances: [Float], reach: Float = 100, query: CollisionCastQueryType = .nearest) async throws -> [Int] {
        let stage = try Stage()
        var met: [Int] = []
        var chance = Clips.Chance(state: 3)
        func number(_ reach: Float) -> Float { (Float(chance.whole(0...2000)) / 1000 - 1) * reach }
        let side = 9
        let positions = (0..<side * side).map { V3(Float($0 % side) - 4, Float($0 / side) - 4, 0) + V3(number(0.3), number(0.3), number(0.3)) }
        let faces = (0..<(side - 1) * (side - 1)).flatMap { cell -> [UInt16] in
            let at = cell / (side - 1) * side + cell % (side - 1)
            return [at, at + 1, at + side, at + 1, at + side + 1, at + side].map { UInt16($0) }
        }
        stage.add(try await .generateStaticMesh(positions: positions, faceIndices: faces))
        for distance in distances {
            met.append((0..<2000).filter { _ in
                let from = V3(number(1), number(1), 1) * distance, x = chance.whole(1...6), y = chance.whole(1...6), at = y * side + x
                let other = chance.pick([at + 1, at + side, at + side - 1]), part = Float(chance.whole(0...1000)) / 1000
                let towards = positions[at] + (positions[other] - positions[at]) * part
                return !stage.scene.raycast(origin: from, direction: towards - from, length: reach, query: query).isEmpty
            }.count)
        }
        return met
    }

    // MARK: By name

    private static let ball = ShapeResource.generateSphere(radius: 0.5), box = ShapeResource.generateBox(size: V3(1, 2, 3)), down = V3(0, 0, -1)

    private static let cases: [String: @MainActor (Stage) async throws -> Void] = [
        "at once": { stage in
            let entity = stage.add(ball)
            stage.cast(V3(0, 0, 5), down)
            entity.position.x = 3
            stage.cast(V3(0, 0, 5), down)
            stage.cast(V3(3, 0, 5), down)
            entity.removeFromParent()
            stage.cast(V3(3, 0, 5), down)
            stage.log.append(entity.scene == nil ? 1 : 0)
        },
        "rays that aren't": { stage in
            stage.add(ball)
            for direction in [V3.zero, V3(.nan, 0, 0), V3(0, 0, -.infinity)] as [V3] { stage.cast(V3(0, 0, 5), direction) }
            for length in [Float(0), -1, .infinity, .nan] { stage.cast(V3(0, 0, 5), down, length: length) }
            stage.cast(V3(.nan, 0, 5), down)
        },
        "lengths": { stage in
            stage.add(ball)
            for length in [Float(2), 3, 4.25, 4.5, 4.75, 9] {
                stage.cast(V3(0, 0, 5), down, length: length)
                stage.cast(V3(0, 0, 5), down * 2, length: length)
                stage.cast(V3(0, 0, 5), down / 4, length: length)
            }
        },
        "from inside": { stage in
            let hull = try await ShapeResource.generateConvex(from: corners), mesh = try await ShapeResource.generateStaticMesh(from: .generateBox(size: 1))
            for shape in [ball, box, .generateCapsule(height: 2, radius: 0.5), hull, mesh] {
                let entity = stage.add(shape)
                for scale in [V3(1, 1, 1), V3(2, 1, 3)] {
                    entity.scale = scale
                    stage.cast(V3(0.1, 0.2, 0.1), V3(1, 2, -1))
                    stage.cast(V3(0.1, 0.2, 0.1), down)
                }
                entity.removeFromParent()
            }
        },
        "scales": { stage in
            let hull = try await ShapeResource.generateConvex(from: corners)
            for shape in [ball, box, .generateCapsule(height: 2, radius: 0.3), hull] {
                for shape in [shape, shape.offsetBy(translation: V3(0.2, 0.1, 0.4)), shape.offsetBy(rotation: simd_quatf(angle: 0.6, axis: V3(0, 0, 1)), translation: V3(0.2, 0.1, 0.4))] {
                    let entity = stage.add(shape)
                    for scale in [V3(2, 2, 2), V3(2, 1, 1), V3(1, 2, 1), V3(1, 1, 3), V3(-1, 1, 1), V3(-1, -2, 1), V3(1, 0, 1), V3(-1, -1, -1)] {
                        entity.scale = scale
                        stage.cast(V3(0.13, 0.07, 8), down)
                        stage.cast(V3(8, 0.13, 0.07), V3(-1, 0, 0))
                    }
                    entity.removeFromParent()
                }
            }
        },
        // Beside something round every shape is held to the scale along x.
        "round ones and others": { stage in
            let mesh = try await ShapeResource.generateStaticMesh(from: .generateBox(size: 1)), turn = simd_quatf(angle: 0.8, axis: V3(1, 2, 3) / Float(14).squareRoot())
            for round in [ball, .generateCapsule(height: 1, radius: 0.2)] {
                for shape in [box, box.offsetBy(rotation: turn, translation: V3(0.4, 0.2, 0.3)), mesh] {
                    let entity = Entity()
                    entity.components.set(CollisionComponent(shapes: [shape, round.offsetBy(translation: V3(0, 0, -5))]))
                    entity.scale = V3(3, 2, 1)
                    stage.add(entity, to: nil)
                    stage.cast(V3(0.13, 0.07, 9), down)
                    stage.cast(V3(9, 0.13, 0.07), V3(-1, 0, 0))
                    stage.cast(V3(0.13, 9, 0.07), V3(0, -1, 0))
                    entity.removeFromParent()
                }
            }
        },
        "groups": { stage in
            let entity = stage.add(ball)
            for (group, mask) in [(1, 8), (1, 1), (2, 1), (4, .max), (0, .max), (.max, 2), (1, 0), (1, 1 << 31)] as [(UInt32, UInt32)] {
                entity.components[CollisionComponent.self]?.filter = CollisionFilter(group: .init(rawValue: group), mask: .init(rawValue: mask))
                for ray in [1, 2, 4, 8, 0, .max, 1 << 31] as [UInt32] { stage.log.append(Float(stage.scene.raycast(origin: V3(0, 0, 5), direction: down, mask: .init(rawValue: ray)).count)) }
            }
            stage.log += [CollisionGroup.default, .all, .sceneUnderstanding, CollisionFilter.default.group, CollisionFilter.default.mask, CollisionFilter.sensor.group, CollisionFilter.sensor.mask].map { Float($0.rawValue) }
        },
        "who can be met": { stage in
            let entity = stage.add(ball), child = Entity()
            child.components.set(CollisionComponent(shapes: [ball], mode: .trigger))
            child.position.z = -3
            stage.add(child, to: entity)
            stage.cast(V3(0, 0, 5), down)
            child.isEnabled = false
            stage.cast(V3(0, 0, 5), down)
            child.isEnabled = true
            entity.isEnabled = false
            stage.cast(V3(0, 0, 5), down)
            entity.isEnabled = true
            entity.components.set(CollisionComponent(shapes: []))
            stage.cast(V3(0, 0, 5), down)
            child.move(to: Transform(translation: V3(4, 0, 0)), relativeTo: nil, duration: 1, timingFunction: .linear)
            try stage.renderer.update(0.5)
            try stage.renderer.update(0.5)
            stage.cast(V3(child.position(relativeTo: nil).x, 0, 5), down)
        },
        "relative": { stage in
            stage.add(box)
            let base = Entity(), elsewhere = Entity()
            base.transform = Transform(scale: V3(2, 1, 0.5), rotation: simd_quatf(angle: 0.7, axis: V3(0, 1, 0)), translation: V3(0.3, 0, 4))
            stage.add(base, to: nil)
            for (origin, direction) in [(V3(0, 0, 3), V3(0, 0, -1)), (V3(1, 0.2, 3), V3(-0.4, 0, -2)), (V3(-3, 0, 0), V3(1, 0, -1))] {
                for length in [Float(1.5), 6, 100] { stage.cast(origin, direction, length: length, relativeTo: base) }
                stage.hits(stage.scene.raycast(from: origin, to: origin + direction * 9, relativeTo: base))
            }
            stage.cast(V3(0, 0, 5), down, relativeTo: elsewhere)
            // From a flat one nothing is met, nor from a disabled one.
            base.orientation = simd_quatf(ix: 0, iy: 0, iz: 0, r: 1)
            for scale in [V3(1, 1, 1), V3(1, 0, 1), V3(0, 0, 0), V3(1, 1, 0)] {
                base.scale = scale
                stage.cast(V3(0, 0, 3), down, relativeTo: base)
            }
            base.scale = V3(1, 1, 1)
            base.isEnabled = false
            stage.cast(V3(0, 0, 3), down, relativeTo: base)
        },
        "sizes and bounds": { stage in
            let turn = simd_quatf(angle: 1.2, axis: V3(0.3, 1, 0.2) / Float(1.13).squareRoot())
            let mesh = try await ShapeResource.generateStaticMesh(positions: corners, faceIndices: [0, 1, 2, 1, 3, 2])
            let shapes: [ShapeResource] = [
                ball, box, .generateCapsule(height: 3, radius: 0.4), .generateCapsule(height: 0.5, radius: 0.5), .generateCapsule(height: -1, radius: -1), .generateSphere(radius: 0), .generateSphere(radius: -2),
                .generateBox(size: V3(0, 1, -1)), .generateBox(width: 1, height: 2, depth: 3), try await .generateConvex(from: corners), mesh,
            ]
            for shape in shapes {
                stage.bounds(shape)
                stage.bounds(shape.offsetBy(translation: V3(1, 2, 3)))
                stage.bounds(shape.offsetBy(rotation: turn))
                stage.bounds(shape.offsetBy(translation: V3(1, 0, 0)).offsetBy(rotation: turn, translation: V3(0, 0.5, 0)))
            }
        },
        "hulls": { stage in
            @MainActor func hull(_ points: [V3]) async throws {
                guard let shape: ShapeResource = try? await .generateConvex(from: points) else { return stage.log.append(-1) }
                stage.bounds(shape)
                let entity = stage.add(shape)
                stage.cast(V3(0.1, 0.05, 5), down)
                stage.cast(V3(0.9, 0.9, 5), down)
                stage.cast(V3(5, 0.1, 0.05), V3(-1, 0, 0))
                entity.removeFromParent()
            }
            let cube = (0..<8).map { V3($0 & 1 == 0 ? -1 : 1, $0 & 2 == 0 ? -1 : 1, $0 & 4 == 0 ? -1 : 1) }
            let points: [[V3]] = [
                [], [.zero], [.zero, V3(1, 0, 0)], [.zero, V3(1, 0, 0), V3(0, 1, 0)], [.zero, V3(2, 0, 0), V3(2, 3, 0), V3(0, 3, 0)], [.zero, V3(1, 0, 0), V3(2, 0, 0), V3(3, 0, 0)],
                [V3](repeating: V3(1, 1, 1), count: 5), [.zero, V3(1, 0, 1), V3(0, 1, 0)], [V3(.nan, 0, 0), V3(1, 0, 0), V3(0, 1, 0), V3(0, 0, 1)], [V3(.infinity, 0, 0), V3(1, 0, 0), V3(0, 1, 0), V3(0, 0, 1)],
                cube, cube + cube.map { $0 * 0.5 }, cube + [V3(0, 0, 1.25)], [V3(-1, -1, 0), V3(1, -1, 0), V3(1, 1, 0), V3(-1, 1, 0), V3(0, 0, 0.02)], corners.map { $0 / 128 },
            ]
            for points in points { try await hull(points) }
            // Of a mesh: every instance of it.
            var contents = MeshResource.Contents(), part = MeshResource.Part(id: "part", materialIndex: 0)
            part.positions = .init(corners)
            part.triangleIndices = .init([0, 1, 2, 1, 3, 2])
            contents.models = [.init(id: "model", parts: [part])]
            contents.instances = [.init(id: "a", model: "model", at: Transform(translation: V3(0, 0, -2)).matrix), .init(id: "b", model: "model", at: Transform(translation: V3(0, 0, 2)).matrix)]
            let mesh = try MeshResource.generate(from: contents)
            for shape in [try await ShapeResource.generateConvex(from: mesh), try await .generateStaticMesh(from: mesh)] {
                stage.bounds(shape)
                stage.add(shape)
                stage.cast(V3(0.1, 0.05, 5), down)
            }
        },
        // Met in its middle, and nowhere far outside.
        "a hull barely thick": { stage in
            for place in [V3(0, 0, 0), V3(20, 0, 0)] {
                let shape: ShapeResource = try await .generateConvex(from: [V3(-0.75, 0, 0), V3(1, 0, -0.75), V3(0, 1e-4, 0.25), V3(1, 2e-4, 1), V3(0.75, 0, -0.75)].map { $0 + place })
                for (shape, middle) in [(shape, place), (shape.offsetBy(translation: V3(0, 30, 0)), place + V3(0, 30, 0))] {
                    let entity = stage.add(shape)
                    stage.cast(middle + V3(0.4, 5, 0), V3(0, -1, 0))
                    for radius in [Float(1.6), 6, 30] {
                        stage.log.append(Float((0..<64).filter { step in
                            let angle = Float(step) * .pi / 32
                            return !stage.scene.raycast(origin: middle + V3(cos(angle) * radius, 5, sin(angle) * radius), direction: V3(0, -1, 0)).isEmpty
                        }.count))
                    }
                    entity.removeFromParent()
                }
            }
        },
        // From farther off Apple's lets some through.
        "edges in a mesh": { stage in stage.log += try await edges(from: [3]).map(Float.init) },
        "meshes": { stage in
            let faces: [([V3], [UInt16])] = [([], []), ([.zero], []), (corners, [0, 1, 2, 0]), (corners, [0, 0, 1, 0, 1, 2]), (corners, [0, 1, 7])]
            for (positions, indices) in faces {
                guard let shape = try? await ShapeResource.generateStaticMesh(positions: positions, faceIndices: indices) else { stage.log.append(-1); continue }
                stage.bounds(shape)
            }
            let entity = stage.add(try await .generateStaticMesh(from: .generateBox(width: 1, height: 1, depth: 1, splitFaces: true)))
            for (from, to) in [(V3(0.1, 0.05, 5), down), (V3(5, 0.1, 0.05), V3(-1, 0, 0)), (V3(0.05, 5, 0.1), V3(0, -1, 0)), (V3(0.1, 0.05, -5), V3(0, 0, 1)), (V3(-5, -0.2, 0.05), V3(1, 0, 0))] { stage.cast(from, to) }
            entity.removeFromParent()
        },
        "made from models": { stage in
            @MainActor func made(_ entity: Entity) {
                entity.generateCollisionShapes(recursive: false)
                guard let collision = entity.components[CollisionComponent.self] else { return stage.log.append(-1) }
                stage.log.append(Float(collision.shapes.count))
                collision.shapes.forEach(stage.bounds)
                stage.log += [collision.isStatic ? 1 : 0, collision.mode == .default ? 0 : 1]
            }
            made(Entity())
            made(ModelEntity())
            made(ModelEntity(mesh: try .generate(from: MeshResource.Contents()), materials: []))
            for mesh in [MeshResource.generateBox(size: 1), .generatePlane(width: 1, depth: 2), .generateSphere(radius: 0.5), .generateCone(height: 1, radius: 1)] { made(ModelEntity(mesh: mesh, materials: [])) }
            // What has a component keeps it.
            let given = ModelEntity(mesh: .generateBox(size: 1), materials: [])
            given.collision = CollisionComponent(shapes: [], mode: .trigger)
            made(given)
            given.collision = CollisionComponent(shapes: [ball, ball])
            made(given)
            let above = Entity(), under = ModelEntity(mesh: .generateBox(size: 1), materials: [])
            above.addChild(under)
            above.generateCollisionShapes(recursive: false)
            stage.log.append(under.collision == nil ? 0 : 1)
            above.generateCollisionShapes(recursive: true, static: true)
            stage.log += [under.collision?.isStatic == true ? 1 : 0, above.components.has(CollisionComponent.self) ? 1 : 0]
        },
        "components": { stage in
            @MainActor func kept(_ component: CollisionComponent) { stage.log += [Float(component.collisionOptions.rawValue), component.isStatic ? 1 : 0, Float(component.filter.group.rawValue), component.mode == .default ? 0 : component.mode == .trigger ? 1 : 2] }
            kept(.init(shapes: [ball]))
            kept(.init(shapes: [ball], isStatic: true))
            kept(.init(shapes: [ball], mode: .trigger, collisionOptions: [.static, .fullContactInformation], filter: .sensor))
            var component = CollisionComponent(shapes: [ball], mode: .colliding, collisionOptions: .fullContactInformation)
            component.isStatic = true
            kept(component)
            component.isStatic = false
            kept(component)
            for other in [CollisionComponent(shapes: [ball]), .init(shapes: [.generateSphere(radius: 0.5)]), .init(shapes: [ball], isStatic: true), .init(shapes: [ball], mode: .trigger)] { stage.log.append(CollisionComponent(shapes: [ball]) == other ? 1 : 0) }
            stage.log += [InputTargetComponent().isEnabled ? 1 : 0, Float(InputTargetComponent().allowedInputTypes.rawValue), Float(InputTargetComponent.InputType.indirect.rawValue)]
        },
    ]

    private static let corners = [V3(-0.5, -0.5, -0.5), V3(0.6, -0.5, 0), V3(0, 0.7, 0), V3(0, 0.1, 1)]
}

/// One scene, its entities by number, and what its rays have met.
@MainActor private final class Stage {
    let renderer: RealityRenderer
    let scene: Scene
    private let root = Entity()
    private(set) var entities: [Entity] = []
    var log: [Float] = []

    init() throws {
        renderer = try RealityRenderer()
        renderer.entities.append(root)
        guard let scene = root.scene else { throw NoScene() }
        self.scene = scene
    }

    struct NoScene: Error {}

    @discardableResult func add(_ shape: ShapeResource) -> Entity {
        let entity = Entity()
        entity.components.set(CollisionComponent(shapes: [shape]))
        add(entity, to: nil)
        return entity
    }

    func add(_ entity: Entity, to parent: Entity?) {
        entities.append(entity)
        (parent ?? root).addChild(entity)
    }

    func bounds(_ shape: ShapeResource) {
        let box = shape.bounds
        log += [box.min.x, box.min.y, box.min.z, box.max.x, box.max.y, box.max.z]
    }

    func cast(_ origin: V3, _ direction: V3, length: Float = 100, relativeTo reference: Entity? = nil) {
        hits(scene.raycast(origin: origin, direction: direction, length: length, relativeTo: reference))
    }

    /// Those equally far away have no order to rely on, and any one is any.
    func hits(_ hits: [CollisionCastHit], isAny: Bool = false) {
        log += [-1000, Float(hits.count)]
        if isAny { return }
        let numbered = hits.map { hit -> [Float] in
            [
                (hit.distance * 500).rounded() / 500, Float(entities.firstIndex { $0 === hit.entity } ?? -1), Float(hit.shapeIndex), Float(hit.triangleHit?.faceIndex ?? -1),
                hit.triangleHit?.uv.x ?? 0, hit.triangleHit?.uv.y ?? 0, hit.distance, hit.position.x, hit.position.y, hit.position.z, hit.normal.x, hit.normal.y, hit.normal.z,
            ]
        }
        for hit in numbered.sorted(by: { $0.lexicographicallyPrecedes($1) }) { log += hit.dropFirst() }
    }
}
