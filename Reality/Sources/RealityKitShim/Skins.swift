#if SPRITEKIT_SHIM
import SpriteKitShim

/// Which joints move each vertex of a part, and by how much: the largest first
/// and none twice, so that most vertices need only look at a few.
struct VertexInfluences {
    /// The most a vertex has: more than these are left out, and those kept
    /// take their share.
    static let most = 8

    /// How many each vertex has room for.
    private(set) var perVertex = 4
    private(set) var joints: [UInt16] = []
    private(set) var weights: [Float] = []
    /// Round all that each joint moves, in the mesh as it was made.
    private(set) var boxes: [(joint: Int, box: BoundingBox)] = []
    /// Whether every vertex's weights come to one and none is less than none:
    /// then it is within its joints' boxes, however they are posed.
    private(set) var isWhole = true

    init(_ given: MeshResource.JointInfluences, count: Int, joints jointCount: Int, positions: [SIMD3<Float>]) {
        let all = given.influences.elements
        var kept: [(joint: Int, weight: Float)] = [], rows: [[(joint: Int, weight: Float)]] = []
        rows.reserveCapacity(count)
        var reach = [BoundingBox](repeating: .empty, count: jointCount)
        for vertex in 0..<count {
            kept.removeAll(keepingCapacity: true)
            for each in all[vertex * given.perVertex..<(vertex + 1) * given.perVertex] where each.weight != 0 {
                // A joint there isn't draws its share to the middle.
                guard (0..<jointCount).contains(each.jointIndex) else { isWhole = false; continue }
                if let index = kept.firstIndex(where: { $0.joint == each.jointIndex }) { kept[index].weight += each.weight } else { kept.append((each.jointIndex, each.weight)) }
            }
            kept.sort { abs($0.weight) != abs($1.weight) ? abs($0.weight) > abs($1.weight) : $0.joint < $1.joint }
            if kept.count > Self.most {
                let sum = kept.reduce(0) { $0 + $1.weight }
                kept.removeLast(kept.count - Self.most)
                let left = kept.reduce(0) { $0 + $1.weight }
                if left != 0 { for index in kept.indices { kept[index].weight *= sum / left } }
            }
            if abs(kept.reduce(0) { $0 + $1.weight } - 1) > 1e-3 || kept.contains(where: { $0.weight < 0 }) { isWhole = false }
            for each in kept { reach[each.joint].formUnion(positions[vertex]) }
            if kept.count > perVertex { perVertex = Self.most }
            rows.append(kept)
        }
        joints.reserveCapacity(count * perVertex)
        weights.reserveCapacity(count * perVertex)
        for row in rows {
            for index in 0..<perVertex {
                joints.append(index < row.count ? UInt16(row[index].joint) : 0)
                weights.append(index < row.count ? row[index].weight : 0)
            }
        }
        boxes = reach.enumerated().filter { !$1.isEmpty }.map { ($0, $1) }
    }
}

/// The skeletons of a mesh, and what hangs its vertices on them.
package final class MeshSkin {
    /// For each vertex its joints and then their weights. Nil if no part has
    /// any.
    package let vertices: MeshBytes?
    /// 4 or 8.
    package let perVertex: Int
    package let stride: Int
    /// Joints are bytes, or numbers of 16 bits.
    package let hasShortJoints: Bool
    /// Weights are in 16 bits, for 0 to 1, or floats.
    package let hasFloatWeights: Bool
    package var weightsOffset: Int { perVertex * (hasShortJoints ? 2 : 1) }

    let skeletons: [MeshResource.Skeleton]
    let names: [[String]]
    /// Where each one's joints begin among all of them.
    let firstJoints: [Int]
    let jointCount: Int

    /// Of all the vertices, in the order they are laid out.
    init(_ parts: [MeshData], skeletons: [MeshResource.Skeleton]) {
        self.skeletons = skeletons
        names = skeletons.map { $0.joints.map(\.name) }
        var starts: [Int] = [], count = 0
        for skeleton in skeletons {
            starts.append(count)
            count += skeleton.joints.count
        }
        (firstJoints, jointCount) = (starts, count)
        let all = parts.compactMap(\.influences)
        perVertex = all.map(\.perVertex).max() ?? 4
        hasShortJoints = all.contains { $0.joints.contains { $0 > 255 } }
        hasFloatWeights = all.contains { $0.weights.contains { !(0...1).contains($0) } }
        let jointSize = hasShortJoints ? 2 : 1, weightSize = hasFloatWeights ? 4 : 2
        stride = perVertex * (jointSize + weightSize)
        guard !all.isEmpty else { vertices = nil; return }
        let bytes = MeshBytes(count: stride * parts.reduce(0) { $0 + $1.positions.count })
        bytes.modify { [stride, perVertex, hasShortJoints, hasFloatWeights] bytes in
            var offset = 0
            for part in parts {
                guard let influences = part.influences else { offset += part.positions.count * stride; continue }
                for vertex in part.positions.indices {
                    for index in 0..<influences.perVertex {
                        let from = vertex * influences.perVertex + index, joint = influences.joints[from], weight = influences.weights[from]
                        if hasShortJoints { bytes.storeBytes(of: joint, toByteOffset: offset + index * 2, as: UInt16.self) } else { bytes.storeBytes(of: UInt8(joint), toByteOffset: offset + index, as: UInt8.self) }
                        let at = offset + perVertex * jointSize + index * weightSize
                        if hasFloatWeights { bytes.storeBytes(of: weight, toByteOffset: at, as: Float.self) } else { bytes.storeBytes(of: UInt16((weight * 65535).rounded()), toByteOffset: at, as: UInt16.self) }
                    }
                    offset += stride
                }
            }
        }
        vertices = bytes
    }
}

/// A pose, worked out: what each joint does to the vertices that hang on it.
/// Kept from frame to frame with its entity, while the pose stays.
@MainActor final class PosedSkin {
    let skin: MeshSkin
    /// Three rows of four a joint.
    private(set) var joints: [SIMD4<Float>]
    /// Another each time it changes, and no other's.
    private(set) var version: UInt64 = 0
    private var matrices: [float4x4]
    private var poses: [SkeletalPose]?
    private var boxes: [Int: BoundingBox] = [:]
    private static var versions: UInt64 = 0

    init(_ skin: MeshSkin) {
        self.skin = skin
        joints = [SIMD4<Float>](repeating: SIMD4(), count: skin.jointCount * 3)
        matrices = [float4x4](repeating: .identity, count: skin.jointCount)
    }

    /// Takes the poses, the first for the first skeleton. Those it has are
    /// told by where they are in memory: holding on to them makes any change
    /// be made elsewhere.
    func take(_ new: [SkeletalPose]) {
        if let poses, poses.count == new.count, zip(poses, new).allSatisfy({ $0.isSame(as: $1) }) { return }
        poses = new
        Self.versions += 1
        version = Self.versions
        boxes.removeAll(keepingCapacity: true)
        for (index, skeleton) in skin.skeletons.enumerated() { work(out: skeleton, index, new.indices.contains(index) ? new[index] : nil) }
    }

    private func work(out skeleton: MeshResource.Skeleton, _ index: Int, _ pose: SkeletalPose?) {
        let first = skin.firstJoints[index], names = skin.names[index]
        // By name only where the names aren't the skeleton's own.
        var places: [Int?]?
        if let pose, !isSameArray(pose.names, names), pose.names != names {
            let known = Dictionary(zip(pose.names, pose.names.indices), uniquingKeysWith: { first, _ in first })
            places = names.map { known[$0] }
        }
        let given = pose?.jointTransforms.all ?? []
        for (number, joint) in skeleton.joints.enumerated() {
            let place = places.map { $0[number] } ?? number
            let local = (place.flatMap { $0 < given.count ? given[$0] : nil } ?? joint.restPoseTransform).matrix
            let whole = joint.parentIndex.map { matrices[first + $0] * local } ?? local
            matrices[first + number] = whole
            let rows = (whole * joint.inverseBindPoseMatrix).transpose.columns
            (joints[(first + number) * 3], joints[(first + number) * 3 + 1], joints[(first + number) * 3 + 2]) = (rows.0, rows.1, rows.2)
        }
    }

    /// Round a part as it is posed. Empty for one that may be anywhere.
    func bounds(of part: LowLevelMesh.Detail.Skin, at index: Int) -> BoundingBox {
        guard part.isWhole else { return .empty }
        if let box = boxes[index] { return box }
        var bounds = BoundingBox.empty
        let first = skin.firstJoints[part.skeleton]
        for (joint, box) in part.boxes {
            let at = (first + joint) * 3, middle = SIMD4((box.min + box.max) * 0.5, 1), half = SIMD4((box.max - box.min) * 0.5, 0)
            let (x, y, z) = (joints[at], joints[at + 1], joints[at + 2])
            let centre = SIMD3((x * middle).sum(), (y * middle).sum(), (z * middle).sum())
            let reach = SIMD3((magnitude(x) * half).sum(), (magnitude(y) * half).sum(), (magnitude(z) * half).sum())
            bounds.formUnion(BoundingBox(min: centre - reach, max: centre + reach))
        }
        boxes[index] = bounds
        return bounds
    }

    private func magnitude(_ v: SIMD4<Float>) -> SIMD4<Float> { v.replacing(with: -v, where: v .< 0) }
}

/// Whether both are one array, never whether two hold the same.
func isSameArray<T>(_ a: [T], _ b: [T]) -> Bool {
    a.count == b.count && a.withUnsafeBufferPointer { a in b.withUnsafeBufferPointer { b in a.baseAddress == b.baseAddress } }
}

extension SkeletalPose {
    func isSame(as other: Self) -> Bool { isSameArray(jointTransforms.all, other.jointTransforms.all) && isSameArray(names, other.names) }
}

extension Entity {
    /// Its mesh's skeletons as they are posed now.
    func posed(_ skin: MeshSkin) -> PosedSkin {
        let posed: PosedSkin
        if let held = posedSkin, held.skin === skin { posed = held } else {
            posed = PosedSkin(skin)
            posedSkin = posed
        }
        posed.take(components[SkeletalPosesComponent.self]?.poses.all ?? [])
        return posed
    }
}
#endif
