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
            let mine = port[name] ?? [], off = zip(numbers, mine).enumerated().first { abs($0.element.0 - $0.element.1) > 4e-3 * max(1, abs($0.element.0)) }?.offset
            let isAlike = off == nil && numbers.count == mine.count, start = max(0, (off ?? 0) - 6)
            #expect(isAlike != Self.odd.contains(name), "\(name): \(numbers.count) numbers for \(mine.count); at \(off ?? -1), Apple \(numbers.dropFirst(start).prefix(24)), port \(mine.dropFirst(start).prefix(24))")
        }
    }

    /// Every point is in its hull, every plane holds three corners, and there
    /// are no more planes than Apple's allows.
    @Test func hullsHoldTheirPoints() throws {
        var chance = Clips.Chance(state: 11)
        func number() -> Float { Float(chance.next() % 20001) / 10000 - 1 }
        for run in 0..<200 {
            let count = 4 + run / 2, isFlat = run % 5 == 0, isCoarse = run % 3 == 0, far = SIMD3<Float>(repeating: run % 7 == 0 ? 500 : 0)
            let points = (0..<count).map { _ -> SIMD3<Float> in
                var point = SIMD3(number(), number(), number())
                if isFlat { point.y *= 0.001 }
                if isCoarse { point = SIMD3((point.x * 3).rounded() / 3, (point.y * 3).rounded() / 3, (point.z * 3).rounded() / 3) }
                return point + far
            }
            guard let hull = ConvexHull(points) else { #expect(isCoarse || isFlat); continue }
            let slack: Float = far.x > 0 ? 2e-3 : 1e-4
            #expect(hull.planes.count <= 255)
            for plane in hull.planes {
                #expect(points.allSatisfy { dot(plane.xyz, $0) - plane.w < slack }, "run \(run)")
                #expect(hull.points.filter { abs(dot(plane.xyz, $0) - plane.w) < slack }.count > 2, "run \(run)")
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
        #expect((240...255).contains(hull.planes.count))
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
