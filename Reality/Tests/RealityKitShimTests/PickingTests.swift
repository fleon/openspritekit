import Foundation
@testable import RealityKitShim
@testable import RealityParity
import Testing

struct PickingTests {
    /// Runs in which Apple's does what the port leaves alone
    /// (`Docs/RealityKit.md`, "Not matched").
    private static let odd: Set<String> = ["random 41", "random 58"]

    /// Rays through shapes, against what Apple's met.
    @Test func matchesApple() async throws {
        let apple = try AppleNumbers.load("picking.json", as: [String: [Float]].self)
        let port = try await Picking.measure()
        #expect(apple.keys.sorted() == port.keys.sorted())
        for (name, numbers) in apple.sorted(by: { $0.key < $1.key }) {
            let mine = port[name] ?? [], off = zip(numbers, mine).enumerated().first { !(abs($0.element.0 - $0.element.1) <= 4e-3 * max(1, abs($0.element.0))) }?.offset
            let isAlike = off == nil && numbers.count == mine.count, start = max(0, (off ?? 0) - 6)
            #expect(isAlike != Self.odd.contains(name), "\(name): \(numbers.count) numbers for \(mine.count); at \(off ?? -1), Apple \(numbers.dropFirst(start).prefix(24)), port \(mine.dropFirst(start).prefix(24))")
        }
    }

    /// Every point is in its hull, every plane holds two corners at least,
    /// and a ray that passes outside the points' box meets nothing.
    @Test func hullsHoldTheirPoints() throws {
        var chance = Clips.Chance(state: 11)
        func number() -> Float { Float(chance.next() % 20001) / 10000 - 1 }
        for run in 0..<250 {
            let count = 4 + run / 2, isFlat = run % 5 < 2, height: Float = run % 10 == 0 ? 0.001 : run % 10 == 1 ? 1e-4 : run % 10 == 5 ? 3e-5 : 0, isCoarse = run % 3 == 0, far = SIMD3<Float>(repeating: run % 7 == 0 ? 500 : 0)
            let points = (0..<count).map { _ -> SIMD3<Float> in
                var point = SIMD3(number(), number(), number())
                if isCoarse { point = SIMD3((point.x * 3).rounded() / 3, (point.y * 3).rounded() / 3, (point.z * 3).rounded() / 3) }
                // Across the axes, so as not to be a box.
                if isFlat { point.y = point.y * height + point.x * 0.7 + point.z * 0.4 }
                return point + far
            }
            guard let hull = ConvexHull(points) else { #expect(isCoarse && Set(points).count < 5, "run \(run)"); continue }
            // As much as what is flat is thick.
            let slack: Float = far.x > 0 ? 2e-3 : isFlat ? 4e-4 : 1e-4, box = points.reduce(into: BoundingBox.empty) { $0.formUnion($1) }
            #expect(hull.planes.count <= 400)
            for plane in hull.planes {
                #expect(points.allSatisfy { dot(plane.xyz, $0 - hull.middle) - plane.w < slack }, "run \(run)")
                #expect(hull.points.filter { abs(dot(plane.xyz, $0 - hull.middle) - plane.w) < slack }.count > 1, "run \(run)")
            }
            #expect(points.allSatisfy { point in hull.points.contains { $0.x >= point.x - slack } })
            for axis in 0..<3 {
                var along = SIMD3<Float>.zero
                along[axis] = -1
                for _ in 0..<40 {
                    var aside = SIMD3(number(), number(), number()) * 8
                    aside[axis] = 0
                    let passing = box.center + aside, isBeside = (0..<3).contains { abs(passing[$0] - box.center[$0]) > box.extents[$0] * 0.5 + 0.02 }
                    let hit = hull.hit(from: passing - along * 5, along: along, within: 100)
                    #expect(!isBeside || hit == nil, "run \(run)")
                }
                #expect(hull.hit(from: points.reduce(.zero) { $0 + ($1 - hull.middle) / Float(count) } + hull.middle - along * 5, along: along, within: 100) != nil, "run \(run)")
            }
        }
    }

    /// A round one is cut short rather than made of thousands of planes.
    @Test func aRoundHullIsCutShort() throws {
        let points = (0..<6000).map { index -> SIMD3<Float> in
            let angle = Float(index) * 2.399963, z = 1 - 2 * (Float(index) + 0.5) / 6000, r = (1 - z * z).squareRoot()
            return SIMD3(cos(angle) * r, sin(angle) * r, z)
        }
        let hull = try #require(ConvexHull(points))
        #expect((240...256).contains(hull.planes.count))
        for point in points {
            let distance = try #require(hull.hit(from: point * 3, along: -point, within: 9)).distance
            // Apple's comes to 0.966 at the least.
            #expect((1.999...2.04).contains(distance))
        }
        // One of few planes keeps all its corners, however many it has.
        let sides = 200, drum = (0..<sides * 2).map { SIMD3(cos(Float($0 / 2) * 2 * .pi / Float(sides)), $0 % 2 == 0 ? -1 : 1, sin(Float($0 / 2) * 2 * .pi / Float(sides))) }
        let round = try #require(ConvexHull(drum))
        #expect(round.points.count == drum.count)
        #expect(round.planes.count == sides + 2)
    }

    /// The two faces of a thin one meet at so sharp an edge that where they do
    /// is anyone's guess: nothing is met beside it all the same.
    @Test func aThinHullEndsAtItsRim() throws {
        var chance = Clips.Chance(state: 23)
        func number() -> Float { Float(chance.next() % 20001) / 10000 - 1 }
        var made = 0
        for _ in 0..<4000 {
            let turn = simd_quatf(vector: SIMD4(number(), number(), number(), number() + 1.5)).normalized, thick = (number() + 2) * 1e-4
            let points = (0..<4 + Int(chance.next() % 9)).map { _ in turn.act(SIMD3(number(), number() * thick, number())) }
            guard let hull = ConvexHull(points) else { continue }
            made += 1
            let box = points.reduce(into: BoundingBox.empty) { $0.formUnion($1) }, out = turn.act(SIMD3(0, 1, 0))
            for _ in 0..<60 {
                let place = box.center + SIMD3(number(), number(), number()) * 3
                guard let hit = hull.hit(from: place + out * 5, along: -out, within: 10) else { continue }
                let met = place + out * (5 - hit.distance), beside = pointwiseMax(box.min - met, met - box.max)
                #expect(max(beside.x, beside.y, beside.z) < 0.02)
            }
        }
        #expect(made > 3900)
    }

    /// Points in one plane across the axes, the least of which there is a solid
    /// for.
    @Test func whatIsFlatIsBarelyThick() throws {
        let corner = [SIMD3<Float>(-1, -1, -1), SIMD3(1, -1, 1), SIMD3(1, 1, 1)]
        #expect(ConvexHull(corner) == nil)
        #expect(ConvexHull(corner + corner) == nil)
        #expect(ConvexHull((0..<6).map { SIMD3(1, 2, 3) * Float($0) }) == nil)
        let hull = try #require(ConvexHull(corner + [SIMD3(-1, 1, -1)]))
        let hit = try #require(hull.hit(from: SIMD3(0.2, 0.3, 5), along: SIMD3(0, 0, -1), within: 9))
        #expect(abs(hit.distance - 4.8) < 1e-3)
        #expect(hull.hit(from: SIMD3(1.1, 0.3, 5), along: SIMD3(0, 0, -1), within: 9) == nil)
    }

    /// Not one ray gets through a mesh between two of its triangles, however
    /// far off it begins.
    @Test func aMeshHasNoGaps() async throws {
        #expect(try await Picking.edges(from: [3, 30, 300, 3000]) == [2000, 2000, 2000, 2000])
        // One that ends right there meets it or doesn't, whoever asks.
        #expect(try await Picking.edges(from: [3, 30, 300], reach: 1) == Picking.edges(from: [3, 30, 300], reach: 1, query: .all))
    }

    /// Numbers of the game's that make no sense are no triangles.
    @MainActor @Test func aMeshOfNonsenseHasNoTriangles() throws {
        var descriptor = LowLevelMesh.Descriptor(vertexCapacity: 3, vertexAttributes: [.init(semantic: .position, format: .float3, offset: -4)], vertexLayouts: [.init(bufferIndex: 0, bufferStride: 12)], indexCapacity: 3)
        #expect(throws: (any Error).self) { try LowLevelMesh(descriptor: descriptor) }
        descriptor.vertexAttributes[0].offset = .max
        #expect(try MeshResource(from: LowLevelMesh(descriptor: descriptor)).triangles.positions.isEmpty)
        descriptor.vertexAttributes[0].offset = 0
        let mesh = try LowLevelMesh(descriptor: descriptor), box = BoundingBox(min: .zero, max: .one)
        for (offset, count, expected) in [(0, 3, 3), (0, .max, 3), (4, 3, 0), (-4, 3, 0), (0, -3, 0), (.max, .max, 0), (.min, .min, 0)] as [(Int, Int, Int)] {
            mesh.parts.replaceAll([.init(indexOffset: offset, indexCount: count, bounds: box)])
            #expect(try MeshResource(from: mesh).triangles.indices.count == expected)
        }
        // A strip that begins again.
        descriptor.indexCapacity = 8
        let strips = try LowLevelMesh(descriptor: descriptor)
        strips.withUnsafeMutableIndices { $0.copyBytes(from: ([0, 1, 2, .max, 2, 1, 0, 1] as [UInt32]).withUnsafeBytes(Array.init)) }
        strips.parts.replaceAll([.init(indexCount: 8, topology: .triangleStrip, bounds: box)])
        #expect(try MeshResource(from: strips).triangles.indices == [0, 1, 2, 2, 1, 0, 1, 1, 0])
    }

    /// The boxes in boxes leave no triangle out.
    @Test func aTreeFindsWhatLookingAtAllFinds() throws {
        var chance = Clips.Chance(state: 5)
        func vector(_ reach: Float) -> SIMD3<Float> { SIMD3(repeating: reach) * (SIMD3(Float(chance.next() % 2001), Float(chance.next() % 2001), Float(chance.next() % 2001)) / 1000 - 1) }
        let positions = (0..<300).map { _ in vector(4) }, indices = (0..<1800).map { _ in UInt32(chance.next() % 300) }
        let tree = try #require(TriangleTree(positions, indices))
        let each = (0..<600).map { TriangleTree(positions, Array(indices[$0 * 3..<$0 * 3 + 3])) }
        for _ in 0..<300 {
            let origin = vector(9), direction = vector(1)
            var found: [Int] = [], nearest: [Float] = [], all: [Float] = []
            tree.hits(from: origin, along: direction, within: 30, everywhere: true) { found.append($0.triangle!.index); all.append($0.distance) }
            tree.hits(from: origin, along: direction, within: 30, everywhere: false) { nearest.append($0.distance) }
            var expected: [Int] = []
            for (index, one) in each.enumerated() { one?.hits(from: origin, along: direction, within: 30, everywhere: true) { _ in expected.append(index) } }
            #expect(found.sorted() == expected)
            #expect(nearest == all.min().map { [$0] } ?? [])
        }
    }

    /// A scene is its renderer's for as long as there is one.
    @Test func aSceneFindsItsEntities() throws {
        var renderer: RealityRenderer? = try RealityRenderer()
        let parent = Entity(), child = Entity()
        child.name = "child"
        parent.addChild(child)
        #expect(parent.scene == nil)
        renderer?.entities.append(parent)
        let scene = try #require(child.scene)
        #expect(scene === renderer?.scene)
        #expect(scene.findEntity(named: "child") === child)
        #expect(scene.findEntity(id: child.id) === child)
        #expect(scene.findEntity(named: "nobody") == nil)
        renderer = nil
        #expect(scene.findEntity(named: "child") == nil)
        #expect(scene.raycast(origin: .zero, direction: SIMD3(1, 0, 0)).isEmpty)
    }
}
