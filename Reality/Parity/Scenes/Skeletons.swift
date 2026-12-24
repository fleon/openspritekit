import Foundation
#if SPRITEKIT_SHIM
import RealityKitShim
#else
import AppKit
import Metal
import RealityKit
import simd
#endif

private typealias Shadow = DirectionalLightComponent.Shadow

/// A tube that stands on the middle of its foot and hangs on a chain of
/// joints, one above another.
@MainActor struct Reed {
    var joints = 4
    var height: Float = 1.6
    var radius: Float = 0.16
    var sides = 16
    var rings = 24
    /// How many joints each vertex names: two of them share it, and past that
    /// all of them by how near they are, or the four nearest if it is 4.
    var influences = 2
    var hasFrame = true
    var hasBitangents = true
    /// Its weights' sum.
    var whole: Float = 1
    /// Where it stands in its mesh.
    var place: float4x4?
    /// Whether its joints come with a turn and a scale of their own.
    var isOdd = false

    var skeleton: MeshResource.Skeleton {
        let step = height / Float(joints)
        let rest = (0..<joints).map { index in
            isOdd ? Transform(scale: V3(1, 1.1, 0.9), rotation: Transform(pitch: 0.2, yaw: 0.5).rotation, translation: V3(0, index == 0 ? 0 : step, 0)) : Transform(translation: V3(0, index == 0 ? 0 : step, 0))
        }
        var world = Transform.identity.matrix
        return MeshResource.Skeleton(id: "chain", joints: (0..<joints).map { index in
            world = world * rest[index].matrix
            return .init(name: "joint \(index)", parentIndex: index == 0 ? nil : index - 1, inverseBindPoseMatrix: world.inverse, restPoseTransform: rest[index])
        })
    }

    func part(_ id: String = "reed", material: Int = 0) -> MeshResource.Part {
        var positions: [V3] = [], normals: [V3] = [], tangents: [V3] = [], uvs: [SIMD2<Float>] = [], indices: [UInt32] = [], hung: [MeshJointInfluence] = []
        for ring in 0...rings {
            let up = Float(ring) / Float(rings), along = up * Float(joints) - 0.5
            for side in 0...sides {
                let angle = Float(side) / Float(sides) * 2 * .pi, out = V3(cos(angle), 0, sin(angle))
                // Not quite across the normal, for what squares it up to show.
                positions.append(V3(0, up * height, 0) + out * radius * (1 - 0.4 * up))
                normals.append(out)
                tangents.append(V3(-sin(angle), 0.3, cos(angle)))
                uvs.append(SIMD2(Float(side) / Float(sides), up))
                if influences == 2 {
                    let low = max(0, min(joints - 1, Int(along.rounded(.down)))), high = min(joints - 1, low + 1), share = max(0, min(1, along - Float(low)))
                    hung += [.init(jointIndex: low, weight: (1 - share) * whole), .init(jointIndex: high, weight: share * whole)]
                } else if influences == 4 {
                    let low = Int(along.rounded(.down)), share = along - Float(low)
                    for (offset, weight) in [(-1, 0.15 * (1 - share)), (0, 0.85 * (1 - share) + 0.15 * share), (1, 0.85 * share + 0.15 * (1 - share)), (2, 0.15 * share)] {
                        hung.append(.init(jointIndex: max(0, min(joints - 1, low + offset)), weight: weight * whole))
                    }
                } else {
                    let near = (0..<influences).map { 1 / (0.1 + abs(Float($0 % joints) - along)) }, sum = near.reduce(0, +)
                    hung += near.enumerated().map { .init(jointIndex: $0 % joints, weight: $1 / sum * whole) }
                }
                guard ring < rings, side < sides else { continue }
                let a = UInt32(ring * (sides + 1) + side), b = a + 1, c = a + UInt32(sides) + 1, d = c + 1
                indices += [a, c, b, b, c, d]
            }
        }
        var part = MeshResource.Part(id: id, materialIndex: material)
        part[MeshBuffers.positions] = .init(positions)
        part[MeshBuffers.normals] = .init(normals)
        part[MeshBuffers.textureCoordinates] = .init(uvs)
        if hasFrame { part[MeshBuffers.tangents] = .init(tangents) }
        if hasFrame, hasBitangents { part[MeshBuffers.bitangents] = .init([V3](repeating: V3(0, 1, 0.1), count: positions.count)) }
        part.triangleIndices = .init(indices)
        part.skeletonID = "chain"
        part.jointInfluences = .init(influences: .init(hung), influencesPerVertex: influences)
        return part
    }

    func mesh() throws -> MeshResource {
        var contents = MeshResource.Contents()
        contents.models = [.init(id: "reed", parts: [part()])]
        if let place { contents.instances = [.init(id: "one", model: "reed", at: place)] }
        contents.skeletons = [skeleton]
        return try MeshResource.generate(from: contents)
    }

    /// Each joint turned some more, from its rest.
    func bend(_ pitch: Float, _ roll: Float = 0, scale: V3 = V3(1, 1, 1)) -> [Transform] {
        skeleton.joints.map { joint in
            var at = joint.restPoseTransform
            at.rotation = at.rotation * Transform(pitch: pitch, roll: roll).rotation
            at.scale *= scale
            return at
        }
    }
}

extension ParityScene {
    static let skeletons = [posed, posedAnew, posedLooks, posedAlike, played, contents]

    @MainActor private static func stage(_ renderer: RealityRenderer, height: Float) {
        renderer.cameraSettings.isToneMappingEnabled = false
        renderer.cameraSettings.colorBackground = .color(gray(0.1))
        renderer.orthographic(from: V3(2, 8, 9), to: V3(0, 0.4, 0), height: height)
        renderer.sun(from: V3(-4, 7, 3), lux: 1500, shadow: Shadow(shadowProjection: .fixed(zNear: 0.1, zFar: 30, orthographicScale: 14), depthBias: 1))
        renderer.add(.generatePlane(width: 11, depth: 8), [surface(color(0.8, 0.8, 0.75), roughness: 0.9)])
    }

    /// Reeds at rest and bent in several ways, one with nine joints to a
    /// vertex, some whose weights come to less than one, one that stands
    /// elsewhere in its mesh, and models stretched, mirrored and far from
    /// where their pose has them. Some are bent only after they were drawn.
    static let posed: ParityScene = {
        var late: [ModelEntity] = []
        var scene = ParityScene(name: "posed", width: 320, height: 256) { renderer in
            late = []
            stage(renderer, height: 7)
            let clay = surface(color(0.85, 0.5, 0.3), roughness: 0.4), reed = Reed(), mesh = try reed.mesh()
            let own = try ShaderPairs.material("passed") { $0.baseColor.tint = color(0.4, 0.8, 0.9); $0.roughness = 0.5 }
            let holes = try ShaderPairs.material("holes", SIMD4(4, 0, 0, 0)) { $0.faceCulling = .none }
            renderer.add(mesh, [clay], at: V3(-4, 0, -1.8))
            renderer.add(mesh, [clay], at: V3(-3, 0, -1.8)).jointTransforms = reed.bend(0.3)
            renderer.add(mesh, [own], at: V3(-2, 0, -1.8)).jointTransforms = reed.bend(0.1, 0.4)
            renderer.add(mesh, [holes], at: V3(-0.6, 0, -1.8)).jointTransforms = reed.bend(-0.2, 0.3)
            renderer.add(mesh, [clay], at: V3(0.6, 0, -1.8)).jointTransforms = reed.bend(0.1, 0.2, scale: V3(1.3, 0.8, 1))
            let stretched = renderer.add(mesh, [clay], at: V3(1.8, 0, -1.8))
            stretched.transform = Transform(scale: V3(1.6, 0.8, 0.7), rotation: Transform(yaw: 0.7).rotation, translation: V3(1.8, 0, -1.8))
            stretched.jointTransforms = reed.bend(0.3)
            let mirrored = renderer.add(mesh, [clay], at: V3(3, 0, -1.8))
            mirrored.scale = V3(-1, 1, 1)
            mirrored.jointTransforms = reed.bend(0.1, 0.4)

            let nine = Reed(joints: 9, influences: 9), many = try nine.mesh(), odd = Reed(influences: 4, isOdd: true), light = Reed(whole: 0.7)
            renderer.add(many, [clay], at: V3(-4, 0, 0.4)).jointTransforms = nine.bend(0.12, 0.05)
            renderer.add(try odd.mesh(), [clay], at: V3(-3, 0, 0.4)).jointTransforms = odd.bend(0.2, 0.1)
            renderer.add(try light.mesh(), [clay], at: V3(-2, 0.3, 0.4)).jointTransforms = light.bend(0.2)
            // Its joints begin where it stands, and one holds all the others.
            let placed = Reed(place: Transform(scale: V3(1, 0.7, 1), rotation: Transform(roll: -0.3).rotation, translation: V3(0.4, 0.2, 0)).matrix)
            renderer.add(try placed.mesh(), [own], at: V3(-1.2, 0, 0.4)).jointTransforms = placed.bend(0.2)
            // Its entity is out of view, and its pose has it back in.
            var far = reed.bend(0.2)
            far[0].translation.x = -40
            renderer.add(mesh, [clay], at: V3(41, 0, 0.4)).jointTransforms = far
            for x in [Float(2), 3] { late.append(renderer.add(mesh, [x == 2 ? clay : holes], at: V3(x, 0, 0.4))) }
            late[1].jointTransforms = reed.bend(0.5)

            // Two skeletons, of which each moves a part, and a part with none
            // in a model of its own: with them it would keep them at rest.
            var contents = MeshResource.Contents()
            var second = Reed(joints: 3, height: 1.2, radius: 0.1).part("second", material: 1), third = Reed(height: 0.5, radius: 0.3).part("third", material: 2)
            second.skeletonID = "other"
            third.skeletonID = nil
            var other = Reed(joints: 3, height: 1.2).skeleton
            other.id = "other"
            contents.models = [.init(id: "all", parts: [reed.part(), second]), .init(id: "foot", parts: [third])]
            contents.skeletons = [reed.skeleton, other]
            let both = renderer.add(try .generate(from: contents), [clay, own, surface(color(0.3, 0.5, 0.3), roughness: 0.8)], at: V3(-3, 0, 2.4))
            both.jointTransforms = reed.bend(0.1, 0.3)
            if var poses = both.components[SkeletalPosesComponent.self], poses.poses.count == 2 {
                poses.poses[1].jointTransforms = JointTransforms(Reed(joints: 3, height: 1.2).bend(0.1, -0.5))
                both.components.set(poses)
            }
            // Copies of one that is posed.
            let copies = renderer.add(mesh, [own], at: V3(-0.5, 0, 2.4)), data = try LowLevelInstanceData(instanceCount: 3)
            data.withMutableTransforms { places in for i in 0..<3 { places[i] = Transform(scale: V3(1, 1 - Float(i) * 0.2, 1), rotation: Transform(yaw: Float(i)).rotation, translation: V3(Float(i) * 1.1, 0, 0)).matrix } }
            copies.jointTransforms = reed.bend(0.1, 0.25)
            copies.components.set(try MeshInstancesComponent(mesh: mesh, instances: data))
        }
        scene.change = { _ in
            let reed = Reed()
            late[0].jointTransforms = reed.bend(0.4)
            late[1].jointTransforms = Array(reed.bend(-0.3).prefix(3))
        }
        return scene
    }()

    /// Reeds held in the middle of clips: between two frames, two clips
    /// mixed, one added to another, one for some joints only, in a sequence,
    /// and a clip that moves the reed itself while another bends it.
    static let played = ParityScene(name: "played", width: 320, height: 192) { renderer in
        stage(renderer, height: 5)
        let clay = surface(color(0.85, 0.5, 0.3), roughness: 0.4), reed = Reed(), mesh = try reed.mesh(), names = reed.skeleton.joints.map(\.name)
        @MainActor func clip(_ poses: [[Transform]], _ names: [String] = names, isAdditive: Bool = false) throws -> AnimationResource {
            try .generate(with: SampledAnimation<JointTransforms>(jointNames: names, frames: poses.map { JointTransforms($0) }, frameInterval: 0.5, isAdditive: isAdditive, bindTarget: .jointTransforms))
        }
        let left = try clip([reed.bend(0, 0.1), reed.bend(0.1, 0.4)]), right = try clip([reed.bend(0, -0.1), reed.bend(0.2, -0.5, scale: V3(1.1, 1, 1.1))])
        let curl = try clip([[Transform]](repeating: (0..<4).map { _ in Transform(pitch: 0.3) }, count: 2), isAdditive: true), tip = try clip([Array(reed.bend(0.7).suffix(2)), Array(reed.bend(0.9).suffix(2))], Array(names.suffix(2)))
        @MainActor func hold(_ model: ModelEntity, _ clip: AnimationResource, at time: TimeInterval, layer: Int = 0, _ blend: Float = 1) {
            let playing = model.playAnimation(clip, blendLayerOffset: layer, startsPaused: true)
            playing.time = time
            playing.blendFactor = blend
        }
        @MainActor func stand(_ x: Float, _ z: Float) -> ModelEntity { renderer.add(mesh, [clay], at: V3(x, 0, z)) }
        for (index, time) in [0, 0.2, 0.35, 0.5].enumerated() { hold(stand(Float(index) * 1.1 - 3.6, -1), left, at: time) }
        for (index, blend) in [Float(0.25), 0.5, 0.75].enumerated() {
            let model = stand(Float(index) * 1.1 + 0.9, -1)
            hold(model, left, at: 0.4)
            hold(model, right, at: 0.3, layer: 1, blend)
        }
        for (index, blend) in [Float(0.5), 1].enumerated() {
            let model = stand(Float(index) * 1.1 - 3.6, 1)
            hold(model, left, at: 0.4)
            hold(model, curl, at: 0.1, layer: 1, blend)
        }
        let topped = stand(-1.2, 1)
        hold(topped, left, at: 0.4)
        hold(topped, tip, at: 0.25, layer: 1)
        hold(stand(0, 1), try .sequence(with: [left, right]), at: 1.3)
        let walker = stand(1, 1)
        hold(walker, right, at: 0.4)
        hold(walker, try .generate(with: SampledAnimation<Transform>(frames: [Transform(translation: V3(1, 0, 1)), Transform(scale: V3(1, 1.2, 1), rotation: Transform(yaw: 1.5).rotation, translation: V3(3.4, 0, 1))], frameInterval: 0.5, bindTarget: .transform)), at: 0.35)
    }

    /// Poses that don't fit: named otherwise, or fewer than there are joints or
    /// skeletons; skeletons that are none; and what stays of a pose once it is
    /// taken away, or the mesh or the whole model is another.
    static let posedAnew: ParityScene = {
        var shown: [ModelEntity] = []
        let two = Reed(joints: 2, sides: 12, rings: 12), four = Reed(sides: 12, rings: 12), six = Reed(joints: 6, sides: 12, rings: 12), short = Reed(height: 1, sides: 12, rings: 12)
        @MainActor func clay(_ index: Int = 0) -> any Material { surface([color(0.85, 0.5, 0.3), color(0.3, 0.5, 0.8)][index], roughness: 0.4) }
        @MainActor func pose(_ reed: Reed, _ roll: Float, _ name: String = "joint") -> SkeletalPose { .init(id: "chain", joints: reed.bend(0, roll).enumerated().map { ("\(name) \($0)", $1) }) }
        /// A tall one, and a wide one that hangs on a skeleton of its own.
        @MainActor func both(_ change: (inout MeshResource.Skeleton) -> Void = { _ in }) throws -> MeshResource {
            var contents = MeshResource.Contents(), wide = Reed(height: 1, radius: 0.24, sides: 12, rings: 12).part("wide", material: 1), other = four.skeleton
            other.id = "other"
            wide.skeletonID = "other"
            change(&other)
            contents.models = [.init(id: "both", parts: [four.part(), wide])]
            contents.skeletons = [four.skeleton, other]
            return try .generate(from: contents)
        }
        var scene = ParityScene(name: "posed-anew", width: 320, height: 288) { renderer in
            renderer.cameraSettings.isToneMappingEnabled = false
            renderer.cameraSettings.colorBackground = .color(gray(0.1))
            renderer.orthographic(from: V3(0, 0, 10), to: V3(0, -1, 0), height: 8.2)
            renderer.sun(from: V3(-3, 5, 6), lux: 1000)
            var count = 0
            /// One more in the rows of seven, bent from the start.
            @MainActor func stand(_ mesh: MeshResource, _ reed: Reed? = nil) -> ModelEntity {
                let model = renderer.add(mesh, [clay(), clay(1)], at: V3(Float(count % 7) * 1.3 - 3.6, 1.3 - Float(count / 7) * 2.1, 0))
                count += 1
                if let reed { model.jointTransforms = reed.bend(0, 0.25) }
                return model
            }
            let mesh = try four.mesh()
            stand(mesh).components.set(SkeletalPosesComponent(poses: [pose(four, 0.25, "bone")]))
            stand(mesh).components.set(SkeletalPosesComponent(poses: [SkeletalPose(id: "chain", joints: zip(["joint 3", "joint 2", "joint 1", "joint 0"], four.bend(0, 0.25).reversed()).map { ($0, $1) })]))
            stand(mesh, four).components.set(SkeletalPosesComponent(poses: [.init(id: "chain", joints: [("joint 0", Transform())])]))
            stand(mesh, four).components.set(SkeletalPosesComponent(poses: []))
            stand(mesh, four).components.remove(SkeletalPosesComponent.self)
            stand(try two.mesh(), two).model?.mesh = try six.mesh()
            stand(try both()).components.set(SkeletalPosesComponent(poses: [pose(four, 0.25)]))
            for change in [{ $0.joints[2].name = $0.joints[1].name }, { $0.joints = [] }] as [(inout MeshResource.Skeleton) -> Void] {
                stand(try both(change)).components.set(SkeletalPosesComponent(poses: [pose(four, 0.25), pose(four, -0.25)]))
            }
            shown = [
                stand(mesh, four), stand(try two.mesh(), two), stand(try two.mesh(), two), stand(mesh, four), stand(mesh, four),
                stand(mesh, four), stand(try both(), four), stand(mesh, four), stand(mesh, four), stand(try two.mesh(), two),
                stand(try two.mesh(), two), stand(mesh, four), stand(try two.mesh(), two), stand(mesh, four), stand(mesh, four),
            ]
            let part = stand(mesh)
            part.components.set(SkeletalPosesComponent(poses: [.init(id: "chain", joints: [("joint 0", Transform())])]))
            part.jointTransforms = four.bend(0, 0.25)
        }
        scene.change = { renderer in
            shown[0].components.remove(SkeletalPosesComponent.self)
            // The pose comes too soon, but for one that was taken away first.
            shown[1].model?.mesh = try six.mesh()
            shown[1].jointTransforms = six.bend(0, 0.25)
            shown[2].components.remove(SkeletalPosesComponent.self)
            shown[2].model?.mesh = try six.mesh()
            shown[2].jointTransforms = six.bend(0, 0.25)
            shown[3].model?.mesh = try short.mesh()
            shown[4].model?.mesh = try both()
            shown[5].model = nil
            shown[5].model = ModelComponent(mesh: try four.mesh(), materials: [clay(1)])
            shown[6].model?.mesh = try four.mesh()
            shown[7].components.remove(SkeletalPosesComponent.self)
            shown[7].model?.materials = [clay(1)]
            shown[8].components.remove(SkeletalPosesComponent.self)
            shown[8].components.set(SkeletalPosesComponent(poses: [.init(id: "chain", joints: [("joint 0", four.bend(0, 0.25)[0])])]))
            shown[9].model?.mesh = try six.mesh()
            let copy = shown[9].clone(recursive: true)
            renderer.entities.removeAll { $0 === shown[9] }
            renderer.entities.append(copy)
            copy.jointTransforms = six.bend(0, 0.25)
            // Shed by a pool, with and without another number of joints.
            for (index, reed) in [(10, six), (11, four)] {
                shown[index].model = nil
                shown[index].components.remove(SkeletalPosesComponent.self)
                shown[index].model = ModelComponent(mesh: try reed.mesh(), materials: [clay(1)])
            }
            shown[10].jointTransforms = six.bend(0, 0.25)
            // There and back before anything was drawn.
            shown[12].model?.mesh = try six.mesh()
            shown[12].model?.mesh = try two.mesh()
            shown[12].jointTransforms = two.bend(0, -0.25)
            // Never drawn, so what was before it stays.
            shown[13].jointTransforms = four.bend(0, -0.25)
            shown[13].components.remove(SkeletalPosesComponent.self)
            shown[14].components.remove(SkeletalPosesComponent.self)
            let left = shown[14].clone(recursive: true)
            renderer.entities.removeAll { $0 === shown[14] }
            renderer.entities.append(left)
        }
        return scene
    }()

    /// What a shader is told of what is posed, and normal maps on it.
    static let posedLooks = ParityScene(name: "posed-looks", width: 320, height: 224) { renderer in
        renderer.cameraSettings.isToneMappingEnabled = false
        renderer.cameraSettings.colorBackground = .color(gray(0.1))
        renderer.orthographic(from: V3(0, 1, 10), to: V3(0, 0, 0), height: 5)
        renderer.sun(from: V3(-3, 5, 6), lux: 1000)
        let framed = Reed(radius: 0.25, place: Transform(rotation: Transform(yaw: 0.4).rotation, translation: V3(0.1, 0, 0)).matrix), bare = Reed(radius: 0.25, hasFrame: false), alone = Reed(radius: 0.25, hasBitangents: false)
        for (row, reed) in [framed, bare].enumerated() {
            let mesh = try reed.mesh()
            for (index, reading) in [Float(0), 1, 2, 4, 5, 6, 12].enumerated() {
                renderer.add(mesh, [try ShaderPairs.material("reading", SIMD4(reading, 0, 0, 0), lit: false)], at: V3(Float(index) * 0.8 - 3, Float(row) * -1.4 + 0.6, 0)).jointTransforms = reed.bend(0.1, 0.12)
            }
        }
        for (index, reed) in [framed, bare, alone].enumerated() {
            renderer.add(try reed.mesh(), [try ShaderPairs.material("waves", SIMD4(20, 0.4, 0.3, 0.4))], at: V3(Float(index) * 0.8 - 3, -2.2, 0)).jointTransforms = reed.bend(0.1, 0.12)
        }
        // One with nothing but its places and joints, beside one part that has
        // all: it is one mesh, and each lacks what it lacks.
        var lacking = MeshResource.Contents(), nothing = bare.part("nothing", material: 1)
        nothing[MeshBuffers.normals] = nil
        nothing[MeshBuffers.textureCoordinates] = nil
        lacking.models = [.init(id: "both", parts: [Reed(height: 0.3, radius: 0.3).part(material: 0), nothing])]
        lacking.skeletons = [bare.skeleton]
        let mesh = try MeshResource.generate(from: lacking)
        for (index, reading) in [Float(0), 2, 6].enumerated() {
            let material = try ShaderPairs.material("reading", SIMD4(reading, 0, 0, 0), lit: false)
            renderer.add(mesh, [material, material], at: V3(Float(index) * 0.8 - 0.6, -0.8, -3)).jointTransforms = bare.bend(0.1, 0.12)
        }
        var glass = surface(color(0.3, 0.6, 1), roughness: 0.4)
        glass.blending = .transparent(opacity: 0.5)
        for index in 0..<4 { renderer.add(try framed.mesh(), [glass], at: V3(Float(index) * 0.5 - 0.2, -2.2, Float(index % 2))).jointTransforms = framed.bend(0.1, 0.1) }
        renderer.add(try framed.mesh(), [UnlitMaterial(color: color(0.9, 0.4, 0.2))], at: V3(2.4, -2.2, 0)).jointTransforms = framed.bend(0.1, 0.12)
    }

    /// Many alike but for their places and poses, which the port draws at
    /// once.
    static let posedAlike = ParityScene(name: "posed-alike", width: 320, height: 256) { renderer in
        stage(renderer, height: 7)
        let reed = Reed(sides: 12, rings: 12), mesh = try reed.mesh(), clay = surface(color(0.85, 0.5, 0.3), roughness: 0.4)
        let holes = try ShaderPairs.material("holes", SIMD4(4, 0, 0, 0)) { $0.faceCulling = .none }, own = try ShaderPairs.material("reading", SIMD4(12, 0, 0, 0), lit: false)
        for index in 0..<40 {
            let turn = Float(index)
            let model = renderer.add(mesh, [index < 24 ? clay : index < 32 ? holes : own])
            model.transform = Transform(scale: V3(1, index % 7 == 3 ? 0.7 : 1, 1), rotation: Transform(yaw: turn).rotation, translation: V3(Float(index % 8) * 1.15 - 4, 0, Float(index / 8) * 1.2 - 2.4))
            model.jointTransforms = reed.bend(0.35 * sin(turn * 1.3), 0.3 * cos(turn * 0.7))
        }
    }

    /// Meshes made of contents with no joints: a model that stands in several
    /// places and one in none, copies in their stead, a part that lacks its
    /// indices, one its normals, and one its bitangents.
    static let contents = ParityScene(name: "contents", width: 256, height: 160) { renderer in
        stage(renderer, height: 5)
        let clay = surface(color(0.85, 0.5, 0.3), roughness: 0.4), green = surface(color(0.3, 0.6, 0.3), roughness: 0.7), reed = Reed(height: 1, radius: 0.2)
        func plain(_ part: MeshResource.Part, _ change: (inout MeshResource.Part) -> Void = { _ in }) -> MeshResource.Part {
            var part = part
            part.skeletonID = nil
            part.jointInfluences = nil
            change(&part)
            return part
        }
        func at(_ x: Float, _ scale: Float = 1) -> float4x4 { Transform(scale: V3(scale, 1, 1), rotation: Transform(roll: x * 0.2).rotation, translation: V3(x, 0, 0)).matrix }
        var contents = MeshResource.Contents()
        contents.models = [
            .init(id: "reed", parts: [plain(reed.part("a")), plain(Reed(height: 0.4, radius: 0.35).part("b", material: 1))]),
            .init(id: "unused", parts: [plain(reed.part("c"))]), .init(id: "wide", parts: [plain(Reed(height: 0.6, radius: 0.4).part("d", material: 1))]),
        ]
        contents.instances = [.init(id: "1", model: "reed", at: at(-0.6)), .init(id: "2", model: "wide", at: at(1.4)), .init(id: "3", model: "reed", at: at(0.5, -1)), .init(id: "4", model: "nothing")]
        let mesh = try MeshResource.generate(from: contents), own = try ShaderPairs.material("reading", SIMD4(4, 0, 0, 0), lit: false)
        renderer.add(mesh, [clay, green], at: V3(-2, 0, -1))
        renderer.add(mesh, [own, own], at: V3(1.8, 0, -1))
        let data = try LowLevelInstanceData(instanceCount: 2)
        data.withMutableTransforms { $0[0] = at(0); $0[1] = at(0.9) }
        var component = MeshInstancesComponent()
        for index in [0, 1] { component[partIndex: index] = .init(data: data) }
        renderer.add(mesh, [clay, green], at: V3(-2.6, 0, 1)).components.set(component)
        let lacking = [
            plain(reed.part()) { part in
                let indices = part.triangleIndices.map { Array($0) } ?? [], places = Array(part.positions), ways = part.normals.map { Array($0) } ?? []
                part = MeshResource.Part(id: "loose", materialIndex: 0)
                part[MeshBuffers.positions] = .init(indices.map { places[Int($0)] })
                part[MeshBuffers.normals] = .init(indices.map { ways[Int($0)] })
            },
            plain(reed.part()) { $0[MeshBuffers.normals] = nil },
        ]
        for (index, part) in lacking.enumerated() {
            var contents = MeshResource.Contents()
            contents.models = [.init(id: "one", parts: [part])]
            renderer.add(try .generate(from: contents), [clay], at: V3(Float(index) * 0.8, 0, 1))
        }
        for (index, reading) in [Float(1), 2, 6].enumerated() {
            var contents = MeshResource.Contents()
            contents.models = [.init(id: "one", parts: [plain(Reed(height: 1, radius: 0.2, hasBitangents: index == 2).part()) { if reading == 6 { $0[MeshBuffers.textureCoordinates] = nil } }])]
            renderer.add(try .generate(from: contents), [try ShaderPairs.material("reading", SIMD4(reading, 0, 0, 0), lit: false)], at: V3(1.6 + Float(index) * 0.7, 0, 1))
        }
    }
}
