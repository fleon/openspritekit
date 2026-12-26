#if !SPRITEKIT_SHIM
import Metal
import simd
#endif
import RealityKitShim
import SpriteKitShim

/// A mesh to be drawn many times over by a geometry modifier that places each
/// copy itself, from the copy's number (`Docs/RealityKit.md`, "Copies before
/// iOS 26").
///
/// Where the system has instancing, that is what draws them. Before iOS 26 the
/// copies are laid one after another in one mesh, each vertex with its copy's
/// number, so that a group is still one draw.
@available(iOS 18.0, tvOS 26.0, macCatalyst 18.0, *)
public final class RepeatedMesh {
    /// Whether the system draws copies by itself.
    public static var isInstanced: Bool {
        #if SPRITEKIT_SHIM
        return true
        #else
        if isMergedForTests { return false }
        if #available(iOS 26.0, tvOS 26.0, macCatalyst 26.0, *) { return true }
        return false
        #endif
    }
    /// Has a newer system of Apple's take the older ones' way, to compare the
    /// two. Set it before any mesh or modifier is made.
    public static var isMergedForTests = false

    /// The most copies a group has.
    public let capacity: Int
    /// The mesh once.
    public let single: MeshResource
    let source: LowLevelMesh
    let bounds: BoundingBox
    /// All the copies, which every full group shares.
    private var full: Merged?
    /// The largest that no group has now: one that fills up takes the shared
    /// one, and may soon be short of a copy again.
    private var spare: Merged?

    /// `bounds` is round all the copies of a group wherever they may go, in the
    /// entity's space: what is in view is asked of it. `mesh` is not to change
    /// after this, and has triangles, lines or points, not strips. It may not
    /// use `uv7`.
    public init(_ mesh: LowLevelMesh, capacity: Int, bounds: BoundingBox) throws {
        guard capacity > 0 else { throw RepeatedMeshError("a mesh can't be repeated \(capacity) times") }
        source = mesh
        self.capacity = capacity
        self.bounds = bounds
        guard !mesh.descriptor.vertexAttributes.contains(where: { $0.semantic == .uv7 }) else { throw RepeatedMeshError("uv7 is for the copies' numbers") }
        guard mesh.parts.allSatisfy({ [.triangle, .line, .point].contains($0.topology) }) else { throw RepeatedMeshError("strips can't be repeated") }
        single = try MeshResource(from: mesh)
    }

    /// The modifier of that name `MESH_COPIES` made, for the way copies are drawn here.
    public static func modifier(named name: String, in library: any MTLLibrary) -> CustomMaterial.GeometryModifier {
        .init(named: isInstanced ? name : name + "Merged", in: library)
    }

    /// A group of copies, none of them shown yet.
    public func makeGroup(materials: [any Material]) throws -> MeshCopies { try MeshCopies(of: self, materials: materials) }

    // MARK: Before iOS 26

    /// The mesh several times over, of which the first few are drawn.
    final class Merged {
        let mesh: LowLevelMesh
        let resource: MeshResource
        let room: Int

        init(_ mesh: LowLevelMesh, room: Int) throws {
            self.mesh = mesh
            self.room = room
            resource = try MeshResource(from: mesh)
        }
    }

    /// One for `count` copies: the shared one if that is all there are.
    func merged(_ count: Int) throws -> Merged {
        if count == capacity {
            if let full { return full }
            let made = try merge(capacity)
            show(capacity, of: made)
            full = made
            return made
        }
        if let one = spare, one.room >= count {
            spare = nil
            return one
        }
        // Twice as many each time, so that a growing group is seldom made anew.
        var room = 4
        while room < count { room *= 2 }
        return try merge(min(room, capacity))
    }

    func isShared(_ merged: Merged) -> Bool { merged === full }

    /// One the last frame didn't draw, as whoever takes it next changes its parts.
    func giveBack(_ merged: Merged) {
        if !isShared(merged), merged.room > spare?.room ?? 0 { spare = merged }
    }

    /// Never of one the last frame drew: RealityKit may still be drawing that
    /// frame, and on iOS 18 it crashes if the parts of a mesh change under it.
    func show(_ count: Int, of merged: Merged) {
        let size = Self.size(merged.mesh.descriptor.indexType)
        var start = 0
        merged.mesh.parts.replaceAll(source.parts.map { part in
            defer { start += part.indexCount * merged.room * size }
            return .init(indexOffset: start, indexCount: part.indexCount * count, topology: part.topology, materialIndex: part.materialIndex, bounds: bounds)
        })
    }

    private static func size(_ type: MTLIndexType) -> Int { type == .uint16 ? 2 : 4 }

    private func merge(_ copies: Int) throws -> Merged {
        let from = source.descriptor, vertices = from.vertexCapacity
        var descriptor = from
        // A layout a buffer, each with the copies behind one another, and the numbers in a last one.
        descriptor.vertexLayouts = from.vertexLayouts.enumerated().map { .init(bufferIndex: $0, bufferStride: $1.bufferStride) } + [.init(bufferIndex: from.vertexLayouts.count, bufferStride: MemoryLayout<Float>.stride)]
        descriptor.vertexAttributes.append(.init(semantic: .uv7, format: .float, layoutIndex: from.vertexLayouts.count, offset: 0))
        descriptor.vertexCapacity = vertices * copies
        descriptor.indexCapacity = source.parts.reduce(0) { $0 + $1.indexCount } * copies
        descriptor.indexType = descriptor.vertexCapacity > Int(UInt16.max) ? .uint32 : from.indexType
        let mesh = try LowLevelMesh(descriptor: descriptor)
        for (index, layout) in from.vertexLayouts.enumerated() {
            let size = vertices * layout.bufferStride
            source.withUnsafeBytes(bufferIndex: layout.bufferIndex) { bytes in
                let one = UnsafeRawBufferPointer(rebasing: bytes[layout.bufferOffset...].prefix(size))
                mesh.replaceUnsafeMutableBytes(bufferIndex: index) { all in
                    for copy in 0..<copies { UnsafeMutableRawBufferPointer(rebasing: all[(copy * size)...]).copyMemory(from: one) }
                }
            }
        }
        mesh.replaceUnsafeMutableBytes(bufferIndex: from.vertexLayouts.count) { bytes in
            let numbers = bytes.bindMemory(to: Float.self)
            for index in 0..<vertices * copies { numbers[index] = Float(index / vertices) }
        }
        source.withUnsafeIndices { one in
            mesh.replaceUnsafeMutableIndices { all in
                switch (from.indexType, descriptor.indexType) {
                case (.uint16, .uint16): repeatIndices(one.bindMemory(to: UInt16.self), copies: copies, vertices: vertices, into: all.bindMemory(to: UInt16.self))
                case (.uint16, _): repeatIndices(one.bindMemory(to: UInt16.self), copies: copies, vertices: vertices, into: all.bindMemory(to: UInt32.self))
                default: repeatIndices(one.bindMemory(to: UInt32.self), copies: copies, vertices: vertices, into: all.bindMemory(to: UInt32.self))
                }
            }
        }
        return try Merged(mesh, room: copies)
    }

    /// Part after part, each with its copies one after another, so that fewer
    /// are drawn by drawing less of it.
    private func repeatIndices<One: FixedWidthInteger, All: FixedWidthInteger>(_ one: UnsafeBufferPointer<One>, copies: Int, vertices: Int, into all: UnsafeMutableBufferPointer<All>) {
        var at = 0
        for part in source.parts {
            // An offset is in bytes.
            let start = part.indexOffset / MemoryLayout<One>.size
            for copy in 0..<copies {
                let first = All(copy * vertices)
                for index in start..<start + part.indexCount {
                    all[at] = All(truncatingIfNeeded: one[index]) + first
                    at += 1
                }
            }
        }
    }
}

/// A group of a `RepeatedMesh`'s copies, numbered from 0, that one entity draws.
@available(iOS 18.0, tvOS 26.0, macCatalyst 18.0, *)
public final class MeshCopies {
    public let entity: ModelEntity
    public let mesh: RepeatedMesh
    private let show: (MeshCopies, Int) throws -> Void
    private(set) var merged: RepeatedMesh.Merged?
    /// The group's other mesh, which takes the next number of copies: the last frame didn't draw it.
    private var resting: RepeatedMesh.Merged?

    /// How many are drawn: the first so many. With none the entity is turned off.
    public private(set) var count = 0

    init(of mesh: RepeatedMesh, materials: [any Material]) throws {
        self.mesh = mesh
        entity = ModelEntity(mesh: mesh.single, materials: materials)
        entity.isEnabled = false
        if #available(iOS 26.0, tvOS 26.0, macCatalyst 26.0, *), RepeatedMesh.isInstanced {
            let instances = try LowLevelInstanceData(instanceCount: mesh.capacity)
            instances.withMutableTransforms { all in for index in all.indices { all[index] = matrix_identity_float4x4 } }
            entity.components.set(try MeshInstancesComponent(mesh: mesh.single, instances: instances, bounds: mesh.bounds))
            show = { _, count in if instances.instanceCount != count { instances.instanceCount = count } }
        } else {
            show = { try $0.showMerged($1) }
        }
    }

    /// Shows the first `count`, up to the mesh's `capacity`. Cheap where that is what it shows already.
    /// Call it once a frame at most: before iOS 26 a group has two meshes, which take turns.
    public func show(_ count: Int) throws {
        let count = min(max(count, 0), mesh.capacity)
        guard count != self.count else { return }
        if count > 0 { try show(self, count) }
        if entity.isEnabled != (count > 0) { entity.isEnabled = count > 0 }
        self.count = count
    }

    func showMerged(_ count: Int) throws {
        let next: RepeatedMesh.Merged
        if count < mesh.capacity, let resting, resting.room >= count {
            // One with too much room is kept.
            next = resting
        } else {
            next = try mesh.merged(count)
            if let resting { mesh.giveBack(resting) }
        }
        if !mesh.isShared(next) { mesh.show(count, of: next) }
        // The one all full groups share never changes, so it needn't rest.
        resting = merged.flatMap { mesh.isShared($0) ? nil : $0 }
        merged = next
        entity.model?.mesh = next.resource
    }
}

nonisolated struct RepeatedMeshError: Error, CustomStringConvertible {
    let description: String
    init(_ description: String) { self.description = description }
}
