@testable import PlatformReality
import RealityKitShim
import SpriteKitShim
import Testing

/// How copies are laid out for Apple's systems before iOS 26. What it looks
/// like there is `Scripts/copies.sh`'s to say.
struct RepeatedMeshTests {
    private let box = BoundingBox(min: SIMD3(-9, -9, -9), max: SIMD3(9, 9, 9))

    /// Four corners in one buffer from its 8th byte, their uvs in another; two
    /// parts, of two triangles and one.
    private func square() throws -> LowLevelMesh {
        let mesh = try LowLevelMesh(descriptor: .init(vertexCapacity: 4, vertexAttributes: [.init(semantic: .position, format: .float3, offset: 0), .init(semantic: .uv0, format: .float2, layoutIndex: 1, offset: 0)], vertexLayouts: [.init(bufferIndex: 1, bufferOffset: 8, bufferStride: 12), .init(bufferIndex: 0, bufferStride: 8)], indexCapacity: 9, indexType: .uint16))
        mesh.withUnsafeMutableBytes(bufferIndex: 1) { bytes in for index in 0..<12 { bytes.storeBytes(of: Float(index), toByteOffset: 8 + index * 4, as: Float.self) } }
        mesh.withUnsafeMutableBytes(bufferIndex: 0) { bytes in for index in 0..<8 { bytes.storeBytes(of: Float(100 + index), toByteOffset: index * 4, as: Float.self) } }
        mesh.withUnsafeMutableIndices { bytes in for (index, vertex) in [0, 1, 2, 2, 1, 3, 3, 0, 1].enumerated() { bytes.storeBytes(of: UInt16(vertex), toByteOffset: index * 2, as: UInt16.self) } }
        mesh.parts.replaceAll([.init(indexCount: 6, bounds: box), .init(indexOffset: 12, indexCount: 3, materialIndex: 1, bounds: box)])
        return mesh
    }

    private func floats(_ mesh: LowLevelMesh, _ buffer: Int) -> [Float] {
        var values: [Float] = []
        mesh.withUnsafeBytes(bufferIndex: buffer) { values = Array($0.bindMemory(to: Float.self)) }
        return values
    }

    @Test func copiesLieOneAfterAnother() throws {
        let merged = try RepeatedMesh(square(), capacity: 3, bounds: box).merged(3)
        #expect(floats(merged.mesh, 0) == (0..<3).flatMap { _ in (0..<12).map(Float.init) })
        #expect(floats(merged.mesh, 1) == (0..<3).flatMap { _ in (100..<108).map(Float.init) })
        #expect(floats(merged.mesh, 2) == [0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 2, 2])
        var indices: [UInt16] = []
        merged.mesh.withUnsafeIndices { indices = Array($0.bindMemory(to: UInt16.self)) }
        #expect(indices == [0, 1, 2, 2, 1, 3, 4, 5, 6, 6, 5, 7, 8, 9, 10, 10, 9, 11, 3, 0, 1, 7, 4, 5, 11, 8, 9])
        #expect(merged.mesh.parts.map(\.indexOffset) == [0, 36])
        #expect(merged.mesh.parts.map(\.indexCount) == [18, 9])
        #expect(merged.mesh.parts.map(\.materialIndex) == [0, 1])
    }

    @Test func fewerAreDrawnByDrawingLessOfIt() throws {
        let repeated = try RepeatedMesh(square(), capacity: 64, bounds: box), merged = try repeated.merged(5)
        #expect(merged.room == 8)
        repeated.show(5, of: merged)
        #expect(merged.mesh.parts.map(\.indexOffset) == [0, 96])
        #expect(merged.mesh.parts.map(\.indexCount) == [30, 15])
    }

    @Test func fullGroupsShareOne() throws {
        let repeated = try RepeatedMesh(square(), capacity: 6, bounds: box), partial = try repeated.merged(5)
        #expect(partial.room == 6)
        #expect(try repeated.merged(6) === repeated.merged(6))
        #expect(try repeated.merged(5) !== partial)
        repeated.giveBack(partial)
        #expect(try repeated.merged(3) === partial)
    }

    /// Past 65,535 vertices sixteen bits don't reach.
    @Test func indicesGrow() throws {
        let merged = try RepeatedMesh(square(), capacity: 20000, bounds: box).merged(20000)
        #expect(merged.mesh.descriptor.indexType == .uint32)
        var last: UInt32 = 0
        merged.mesh.withUnsafeIndices { last = $0.bindMemory(to: UInt32.self).last ?? 0 }
        #expect(last == 19999 * 4 + 1)
    }

    @Test func aGroupShowsSoMany() throws {
        let group = try RepeatedMesh(square(), capacity: 6, bounds: box).makeGroup(materials: [UnlitMaterial(), UnlitMaterial()])
        #expect(!group.entity.isEnabled)
        try group.show(9)
        #expect(group.count == 6 && group.entity.isEnabled)
        #expect(group.entity.components[MeshInstancesComponent.self]?[partIndex: 0]?.data.instanceCount == 6)
        try group.show(0)
        #expect(group.count == 0 && !group.entity.isEnabled)
    }

    /// The last frame may still be being drawn, so what it draws doesn't change.
    @Test func whatIsDrawnIsLeftAlone() throws {
        let repeated = try RepeatedMesh(square(), capacity: 16, bounds: box)
        let groups = try (0..<3).map { _ in try repeated.makeGroup(materials: [UnlitMaterial(), UnlitMaterial()]) }
        for (one, two, three) in [(1, 3, 2), (2, 5, 2), (3, 16, 9), (4, 9, 16), (9, 2, 1), (16, 1, 9), (5, 16, 9), (3, 4, 2)] {
            let drawn = groups.compactMap { group in group.merged.map { ($0, $0.mesh.parts.map(\.indexCount)) } }
            for (group, count) in zip(groups, [one, two, three]) { try group.showMerged(count) }
            for (merged, parts) in drawn { #expect(merged.mesh.parts.map(\.indexCount) == parts) }
            #expect(groups.map { $0.merged?.mesh.parts.map(\.indexCount) } == [one, two, three].map { [6 * $0, 3 * $0] })
        }
    }

    @Test func whatCantBeRepeated() throws {
        let strip = try square()
        strip.parts.replaceAll([.init(indexCount: 9, topology: .triangleStrip, bounds: box)])
        #expect(throws: (any Error).self) { try RepeatedMesh(strip, capacity: 2, bounds: box) }
        #expect(throws: (any Error).self) { try RepeatedMesh(square(), capacity: 0, bounds: box) }
    }
}
