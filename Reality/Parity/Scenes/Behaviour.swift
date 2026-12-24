import Foundation
#if SPRITEKIT_SHIM
import RealityKitShim
#else
import AppKit
import RealityKit
import simd
#endif

/// Numbers both sides work out from the same calls: Apple's are kept in
/// `Pictures/behaviour.json`, and the port's tests hold it to them.
@MainActor enum Behaviour {
    static func measure() throws -> [String: [Float]] {
        var results: [String: [Float]] = [:]
        func record(_ name: String, _ values: [Float]) { results[name] = values }
        func vector(_ v: V3) -> [Float] { [v.x, v.y, v.z] }
        func matrix(_ m: float4x4) -> [Float] { [m.columns.0, m.columns.1, m.columns.2, m.columns.3].flatMap { [$0.x, $0.y, $0.z, $0.w] } }
        /// A quaternion and its opposite are the same turn.
        func turn(_ q: simd_quatf) -> [Float] {
            let v = q.vector
            let largest = [v.x, v.y, v.z, v.w].max { abs($0) < abs($1) } ?? 1
            return [v.x, v.y, v.z, v.w].map { largest < 0 ? -$0 : $0 }
        }
        func transform(_ t: Transform) -> [Float] { vector(t.scale) + turn(t.rotation) + vector(t.translation) }
        func box(_ b: BoundingBox) -> [Float] { b.isEmpty ? [] : vector(b.min) + vector(b.max) }

        let tilt = simd_quatf(angle: 0.7, axis: V3(1, 2, 3) / Float(14).squareRoot())
        let placed = Transform(scale: V3(1, 2, 3), rotation: tilt, translation: V3(4, 5, 6))
        record("matrix", matrix(placed.matrix))
        record("matrix and back", transform(Transform(matrix: placed.matrix)))
        let sheared = placed.matrix * Transform(scale: V3(2, 0.5, 1), rotation: simd_quatf(angle: 1, axis: V3(0, 0, 1)), translation: V3(1, 0, -1)).matrix
        record("sheared", transform(Transform(matrix: sheared)))
        record("mirrored", transform(Transform(matrix: Transform(scale: V3(-1, 1, 1), rotation: tilt, translation: V3(4, 5, 6)).matrix)))
        for (index, (from, to)) in [(V3(0, 1, 0), V3(0, 1, 0)), (V3(0, 1, 0), V3(0.6, 0, 0.8)), (V3(0.6, 0, 0.8), V3(-0.8, 0, -0.6)), (V3(1, 0, 0), V3(-0.999, 0.0447, 0))].enumerated() {
            record("a turn from one to another \(index)", turn(simd_quatf(from: from, to: to)))
        }
        record("pitch yaw roll", turn(Transform(pitch: 0.3, yaw: 0.4, roll: 0.5).rotation))

        // A child under two parents, the outer one stretched and turned.
        let outer = Entity(), inner = Entity(), other = Entity()
        outer.transform = placed
        inner.transform = Transform(scale: V3(1.2, 0.8, 1), rotation: simd_quatf(angle: 1, axis: V3(0, 0, 1)), translation: V3(0.5, 1, 2))
        other.transform = Transform(scale: V3(2, 2, 2), rotation: simd_quatf(angle: -0.6, axis: V3(0, 1, 0)), translation: V3(-1, 0, 3))
        outer.addChild(inner)
        let child = Entity()
        child.transform = Transform(scale: V3(1, 1.5, 1), rotation: simd_quatf(angle: 0.2, axis: V3(1, 0, 0)), translation: V3(0.1, 0.2, 0.3))
        inner.addChild(child)
        for (name, reference) in [("world", nil), ("outer", outer), ("other", other)] as [(String, Entity?)] {
            record("child in \(name)", matrix(child.transformMatrix(relativeTo: reference)))
            record("child's scale in \(name)", vector(child.scale(relativeTo: reference)))
            record("child's turn in \(name)", turn(child.orientation(relativeTo: reference)))
            record("child's place in \(name)", vector(child.position(relativeTo: reference)))
            record("a place to \(name)", vector(child.convert(position: V3(1, 2, 3), to: reference)))
            record("a place from \(name)", vector(child.convert(position: V3(1, 2, 3), from: reference)))
            record("a direction to \(name)", vector(child.convert(direction: V3(1, 2, 3), to: reference)))
            record("a direction from \(name)", vector(child.convert(direction: V3(1, 2, 3), from: reference)))
            record("a normal to \(name)", vector(child.convert(normal: V3(1, 2, 3), to: reference)))
            record("a normal from \(name)", vector(child.convert(normal: V3(1, 2, 3), from: reference)))
            record("a transform to \(name)", transform(child.convert(transform: placed, to: reference)))
            record("a transform from \(name)", transform(child.convert(transform: placed, from: reference)))
            let moved = child.clone(recursive: false)
            inner.addChild(moved)
            moved.setPosition(V3(1, 1, 1), relativeTo: reference)
            record("place set in \(name)", transform(moved.transform))
            moved.setOrientation(tilt, relativeTo: reference)
            record("then its turn in \(name)", transform(moved.transform))
            moved.setScale(V3(1, 2, 3), relativeTo: reference)
            record("then its scale in \(name)", transform(moved.transform))
            moved.setTransformMatrix(placed.matrix, relativeTo: reference)
            record("matrix set in \(name)", transform(moved.transform))
            moved.look(at: V3(1, 2, 3), from: V3(4, 6, 8), relativeTo: reference)
            record("facing in \(name)", transform(moved.transform))
            moved.removeFromParent()
        }
        let kept = child.clone(recursive: false)
        other.addChild(kept)
        kept.setParent(inner, preservingWorldTransform: true)
        record("kept in the world", transform(kept.transform))
        kept.removeFromParent(preservingWorldTransform: true)
        record("kept on leaving", transform(kept.transform))

        for (name, target, eye, forward) in [
            ("facing", V3(1, 2, 3), V3(4, 6, 8), Entity.ForwardDirection.negativeZ), ("facing with its back", V3(1, 2, 3), V3(4, 6, 8), .positiveZ),
            ("facing down", V3(0, 0, 0), V3(0, 10, 0), .negativeZ), ("facing up", V3(0, 20, 0), V3(0, 10, 0), .negativeZ),
            ("facing nearly down", V3(0, 0, 0), V3(0.001, 10, 0), .negativeZ), ("facing itself", V3(0, 10, 0), V3(0, 10, 0), .negativeZ),
        ] {
            let watcher = Entity()
            watcher.orientation = tilt
            watcher.look(at: target, from: eye, relativeTo: nil, forward: forward)
            record(name, turn(watcher.orientation))
        }

        // Bounds: of a mesh, through a parent, with a margin, and disabled.
        let model = ModelEntity(mesh: .generateBox(width: 1, height: 2, depth: 3))
        inner.addChild(model)
        model.orientation = tilt
        record("bounds in the world", box(model.visualBounds(relativeTo: nil)))
        record("bounds of all", box(outer.visualBounds(relativeTo: other)))
        record("bounds of one", box(outer.visualBounds(recursive: false, relativeTo: nil)))
        model.model?.boundsMargin = 0.5
        record("bounds with a margin", box(model.visualBounds(relativeTo: model)))
        model.isEnabled = false
        record("bounds disabled", box(outer.visualBounds(relativeTo: nil)))
        record("bounds of the active", box(outer.visualBounds(relativeTo: nil, excludeInactive: true)))
        let turned = BoundingBox(min: V3(-1, 0, 1), max: V3(2, 1, 1.5)).transformed(by: placed.matrix)
        record("a box turned", box(turned) + vector(turned.center) + vector(turned.extents) + [turned.boundingRadius])

        // Who holds an entity: one renderer or one parent, once.
        let renderer = try RealityRenderer(), second = try RealityRenderer()
        let crew = (0..<5).map { index in let entity = Entity(); entity.name = String(index); return entity }
        func names(_ entities: some Sequence<Entity>) -> [Float] { entities.compactMap { Float($0.name) } }
        for index in [0, 1, 0, 2, 3] { renderer.entities.append(crew[index]) }
        record("roots, one added twice", names(renderer.entities))
        crew[1].addChild(crew[0])
        record("roots, one now a child", names(renderer.entities))
        second.entities.append(crew[2])
        record("roots, one now another renderer's", names(renderer.entities) + [-1] + names(second.entities))
        renderer.entities.append(crew[0])
        record("a child now a root", names(renderer.entities) + [-1] + names(crew[1].children))
        for index in [2, 4] { renderer.entities.append(crew[index]) }
        renderer.entities.remove(crew[3])
        record("roots, one taken out", names(renderer.entities))
        renderer.entities.remove(at: 0)
        record("roots, the first taken out", names(renderer.entities))
        renderer.entities.insert(crew[3], beforeIndex: 1)
        record("roots, one put between", names(renderer.entities))
        renderer.entities.removeAll { $0.name == "3" }
        record("roots, some taken out", names(renderer.entities))
        crew[1].removeChild(crew[0])
        renderer.entities.removeAll()
        renderer.entities.append(crew[2])
        record("who is active", crew.map { $0.isActive ? 1 : 0 })
        for index in [0, 2, 3, 0] { crew[1].addChild(crew[index]) }
        record("children, one added twice", names(crew[1].children))
        crew[1].children.insert(crew[4], beforeIndex: 1)
        record("children, one put between", names(crew[1].children))
        record("a copy's children", [true, false].map { Float(Pair().clone(recursive: $0).children.count) })
        record("an empty box within", [BoundingBox(min: V3(0, 0, 0), max: V3(1, 1, 1)).contains(BoundingBox.empty) ? 1 : 0])

        typealias Shadow = DirectionalLightComponent.Shadow
        func shadow(_ shadow: Shadow) -> [Float] {
            let sides: Float = switch shadow.cullModeOverride { case nil: 0; case .some(.none): 1; case .front: 2; case .back: 3; default: 4 }
            return switch shadow.shadowProjection {
            case let .fixed(near, far, scale): [shadow.depthBias, sides, near, far, scale]
            case let .automatic(distance): [shadow.depthBias, sides, distance]
            @unknown default: []
            }
        }
        record("shadows as they come", [Shadow(), Shadow(maximumDistance: 7), Shadow(shadowProjection: .fixed(), depthBias: 2, cullMode: .front)].flatMap(shadow))
        let sun = DirectionalLight()
        func held() -> [Float] { [sun.shadow == nil ? 0 : 1, sun.components.has(Shadow.self) ? 1 : 0] }
        var all = held()
        for each in [Shadow(maximumDistance: 6), nil] {
            sun.shadow = each
            all += held()
        }
        func plane(_ plane: SpotLightComponent.Shadow.ShadowClippingPlane) -> Float { if case let .fixed(distance) = plane { distance } else { -1 } }
        let bulb = PointLight(), lamp = SpotLight()
        record("a point light as it comes", [bulb.light, PointLightComponent(color: .red, intensity: 5)].flatMap { [$0.intensity, $0.attenuationRadius, $0.attenuationFalloffExponent] })
        record("a spot light as it comes", [lamp.light, SpotLightComponent(color: .red, intensity: 5)].flatMap { [$0.intensity, $0.innerAngleInDegrees, $0.outerAngleInDegrees, $0.attenuationRadius, $0.attenuationFalloffExponent] })
        var cast = [lamp.shadow == nil ? 0 : 1, lamp.components.has(SpotLightComponent.Shadow.self) ? 1 : 0, Float(1)]
        if let shadow = lamp.shadow { cast += [shadow.depthBias, shadow.cullModeOverride == nil ? 0 : 1, plane(shadow.zNear), plane(shadow.zFar)] }
        lamp.shadow = .init()
        cast.append(lamp.components.has(SpotLightComponent.Shadow.self) ? 1 : 0)
        lamp.shadow = nil
        record("a spot light's shadow", cast + [lamp.shadow == nil ? 0 : 1, lamp.components.has(SpotLightComponent.Shadow.self) ? 1 : 0])
        record("a sun's shadow", all + [Shadow() == Shadow(maximumDistance: 5, depthBias: 1) ? 1 : 0, Shadow() == Shadow(maximumDistance: 6) ? 1 : 0])

        let place = LowLevelMesh.Attribute(semantic: .position, format: .float3, offset: 0), other3 = LowLevelMesh.Attribute(semantic: .normal, format: .float3, offset: 0)
        func isMade(_ vertices: Int, _ attributes: [LowLevelMesh.Attribute], _ indices: Int) -> Float {
            (try? LowLevelMesh(descriptor: .init(vertexCapacity: vertices, vertexAttributes: attributes, vertexLayouts: [.init(bufferIndex: 0, bufferStride: 12)], indexCapacity: indices))) == nil ? 0 : 1
        }
        record("meshes that can be made", [isMade(3, [place], 3), isMade(0, [place], 3), isMade(3, [other3], 3), isMade(3, [place], 0)])
        try measureInstances(record, box)
        try measurePoses(record, box)
        return results
    }
}

extension Behaviour {
    private static func measureInstances(_ record: (String, [Float]) -> Void, _ box: (BoundingBox) -> [Float]) throws {
        func descriptor(_ name: String, _ faces: MeshDescriptor.Materials) -> MeshDescriptor {
            var descriptor = MeshDescriptor(name: name)
            descriptor.positions = .init([V3(0, 0, 0), V3(0, 0, 1), V3(1, 0, 1)])
            descriptor.primitives = .triangles([0, 1, 2, 0, 1, 2])
            descriptor.materials = faces
            return descriptor
        }
        let two = try MeshResource.generate(from: [descriptor("a", .allFaces(0)), descriptor("a", .perFace([2, 1]))]), unnamed = try MeshResource.generate(from: [descriptor("", .perFace([1, 0]))])
        let low = try LowLevelMesh(descriptor: .init(vertexCapacity: 3, vertexAttributes: [.init(semantic: .position, format: .float3, offset: 0)], vertexLayouts: [.init(bufferIndex: 0, bufferStride: 12)], indexCapacity: 6))
        low.parts.replaceAll((0..<2).map { .init(indexOffset: $0 * 12, indexCount: 3, materialIndex: $0, bounds: BoundingBox(min: V3(0, 0, 0), max: V3(1, 1, 1))) })
        let names = [("a", "a"), ("a[1]", "MeshPart"), ("a[1]", "MeshPart[1]"), ("a", "MeshPart"), ("MeshModel", "MeshPart"), ("MeshModel", "MeshPart[1]"), ("Model", "Part0"), ("Model", "Part1")]
        for (name, mesh) in [("two models", two), ("one unnamed", unnamed), ("a low-level mesh", try MeshResource(from: low))] {
            record("the parts of \(name)", names.map { Float(mesh.meshPartIndex(modelID: $0.0, partID: $0.1) ?? -1) })
            for model in [nil, "a", "a[1]", "Model"] as [String?] {
                let component = try? MeshInstancesComponent(mesh: mesh, modelID: model, instances: LowLevelInstanceData(instanceCount: 1))
                record("instances of \(name)' \(model ?? "only")", component.map { component in (0..<4).map { component[partIndex: $0] == nil ? 0 : 1 } } ?? [])
            }
        }
        let data = try LowLevelInstanceData(instanceCount: 2, instanceCapacity: 4)
        var counts: [Float] = []
        func note() { data.withTransforms { counts += [Float(data.instanceCount), Float(data.instanceCapacity), Float($0.count)] } }
        note()
        for count in [3, 0, 4, 9] { data.instanceCount = count; note() }
        let over = try LowLevelInstanceData(instanceCount: 5, instanceCapacity: 2)
        record("how many instances", counts + [Float(over.instanceCount), Float(over.instanceCapacity)])
        data.instanceCount = 2
        data.withMutableTransforms { transforms in for index in 0..<4 { transforms[index] = Transform(yaw: Float(index)).matrix; transforms[index].columns.3.x = Float(index * 3) } }
        let ball = MeshResource.generateBox(size: 1), entity = ModelEntity(mesh: ball, materials: [])
        entity.scale = V3(1, 2, 1)
        entity.components.set(try MeshInstancesComponent(mesh: ball, instances: data))
        record("a box round instances", box(entity.visualBounds(relativeTo: nil)))
        entity.components.set(try MeshInstancesComponent(mesh: ball, instances: data, bounds: BoundingBox(min: V3(5, 5, 5), max: V3(6, 6, 6))))
        record("the box given for them", box(entity.visualBounds(relativeTo: nil)))
        entity.components.set(MeshInstancesComponent())
        record("a box round none", box(entity.visualBounds(relativeTo: nil)))
    }
}

extension Behaviour {
    private static func measurePoses(_ record: (String, [Float]) -> Void, _ box: (BoundingBox) -> [Float]) throws {
        typealias Skeleton = MeshResource.Skeleton
        func height(_ transforms: some Sequence<Transform>) -> [Float] { transforms.map(\.translation.y) }
        func up(_ y: Float) -> Transform { Transform(translation: V3(0, y, 0)) }
        let reed = Reed(joints: 3), mesh = try reed.mesh(), model = ModelEntity(mesh: mesh, materials: [])
        func numbers(_ names: [String]) -> [Float] { names.map { Float($0.split(separator: " ").last ?? "") ?? -1 } }
        record("a model's joints", numbers(model.jointNames) + height(model.jointTransforms))
        model.jointTransforms = [up(5), up(6)]
        record("joints, too few set", height(model.jointTransforms))
        model.jointTransforms = [up(7), up(8), up(9), up(10)]
        record("joints, too many set", height(model.jointTransforms))
        record("a box round what is posed", box(mesh.bounds) + box(model.visualBounds(relativeTo: nil)))
        record("a copy's joints", height(model.clone(recursive: true).jointTransforms))
        func held(_ entity: Entity) -> [Float] {
            (entity.components[SkeletalPosesComponent.self]?.poses).map { $0.flatMap { [Float($0.jointNames.count), $0.id == "/noSkeleton" ? 1 : 0] + height($0.jointTransforms) } } ?? [-1]
        }
        func set(_ poses: [SkeletalPose]) -> [Float] {
            model.components.set(SkeletalPosesComponent(poses: poses))
            return held(model)
        }
        let pair = SkeletalPose(id: "chain", joints: [("joint 2", up(1)), ("joint 9", up(2))]), many = SkeletalPose(id: "other", joints: (0..<4).map { ("\($0)", up(Float($0))) })
        record("poses, as they are kept", held(model) + set([pair]) + set([]) + set([many, pair]))
        func swapped(_ joints: Int) throws -> [Float] {
            let model = ModelEntity(mesh: mesh, materials: [])
            model.jointTransforms = [up(7), up(8), up(9)]
            model.model?.mesh = try Reed(joints: joints, height: 3).mesh()
            return held(model)
        }
        let partly = ModelEntity(mesh: mesh, materials: [])
        partly.components.set(SkeletalPosesComponent(poses: [pair]))
        partly.jointTransforms = [up(5), up(6), up(7)]
        record("joints, after fewer were set", height(partly.jointTransforms))
        partly.components.remove(SkeletalPosesComponent.self)
        partly.jointTransforms = [up(1), up(2), up(3)]
        let read = height(partly.jointTransforms)
        partly.jointTransforms = [up(1), up(2), up(3)]
        record("joints, after they were taken away", read + height(partly.jointTransforms))
        record("poses, another mesh set", try swapped(3) + swapped(2) + swapped(5))
        let plain = Entity()
        record("poses, before a model", [plain.components.has(SkeletalPosesComponent.self) ? 1 : 0])
        plain.components.set(ModelComponent(mesh: mesh, materials: []))
        record("poses, after one", (plain.components[SkeletalPosesComponent.self]?.poses).map { [Float($0.count)] + height($0.first?.jointTransforms ?? []) } ?? [])
        plain.components.remove(SkeletalPosesComponent.self)
        record("poses, taken away", [plain.components.has(SkeletalPosesComponent.self) ? 1 : 0])
        let without = ModelEntity(mesh: .generateBox(size: 1), materials: [])
        without.jointTransforms = [up(1)]
        record("a model without joints", [Float(without.jointNames.count), Float(without.jointTransforms.count)])

        // Those that are none: a child before its parent, two by one name, and
        // no joints.
        var contents = MeshResource.Contents()
        contents.models = [.init(id: "reed", parts: [reed.part()])]
        contents.skeletons = [.init(id: "chain", joints: reed.skeleton.joints.reversed().enumerated().map { index, joint in .init(name: joint.name, parentIndex: index == 2 ? nil : index + 1, inverseBindPoseMatrix: joint.inverseBindPoseMatrix, restPoseTransform: joint.restPoseTransform) })]
        record("joints, children first", [Float(ModelEntity(mesh: try .generate(from: contents), materials: []).jointNames.count)])
        for change in [{ $0.joints[2].name = $0.joints[0].name }, { $0.joints = [] }] as [(inout Skeleton) -> Void] {
            var skeleton = reed.skeleton
            change(&skeleton)
            contents.skeletons = [skeleton]
            record("joints of none \(skeleton.joints.count)", held(ModelEntity(mesh: try .generate(from: contents), materials: [])))
        }

        func described(_ name: String, _ materials: MeshDescriptor.Materials) -> MeshDescriptor {
            var one = MeshDescriptor(name: name)
            one.positions = .init([V3(0, 0, 0), V3(1, 0, 0), V3(0, 1, 0), V3(1, 1, 0)])
            one.primitives = .triangles([0, 1, 2, 1, 3, 2])
            one.materials = materials
            return one
        }
        let ids: [String: Float] = ["a": 1, "b": 2, "MeshPart": 3, "MeshPart[1]": 4]
        func parts(_ descriptors: [MeshDescriptor]) throws -> [Float] {
            var all: [Float] = []
            for part in try MeshResource.Model(id: "m", descriptors: descriptors).parts {
                let indices = part.triangleIndices?.count ?? -1, normal = (part.normals.map { Array($0) } ?? []).first?.z ?? -1
                all += [ids[part.id] ?? 0, Float(part.materialIndex), Float(part.positions.count), Float(indices), normal]
            }
            return all
        }
        let halves = MeshDescriptor.Materials.perFace([3, 1])
        record("parts of descriptors", try parts([described("a", .allFaces(2))]) + parts([described("", halves), described("b", .allFaces(0))]) + parts([described("a", halves)]))

        let bind = [Transform(translation: V3(0, -1, 0)).matrix, Transform(scale: V3(2, 2, 2), translation: V3(0, -3, 0)).matrix]
        func isMade(_ rest: [Transform]?, _ parents: [Int?]?) -> Float { Skeleton(id: "s", jointNames: ["a", "b"], inverseBindPoseMatrices: bind, restPoseTransforms: rest, parentIndices: parents) == nil ? 0 : 1 }
        record("skeletons that can be made", [isMade(nil, nil), isMade([up(1)], nil), isMade([up(1), up(2)], [nil]), isMade([up(1), up(2)], [nil, 0]), isMade([up(1), up(2)], [1, 7])])
        let made = Skeleton(id: "s", jointNames: ["a", "b"], inverseBindPoseMatrices: bind)
        record("a skeleton's rest", made.map { $0.joints.flatMap { [$0.restPoseTransform.translation.y, $0.restPoseTransform.scale.y, Float($0.parentIndex ?? -1)] } } ?? [])

        var pose = SkeletalPose(id: "p", joints: [("a", up(1)), ("b", up(2))])
        func said() -> [Float] { height(pose.jointTransforms) + [Float(pose.jointNames.count), pose["a"]?.translation.y ?? -1, pose["b"]?.translation.y ?? -1, pose["c"]?.translation.y ?? -1] }
        var all = said()
        pose["a"] = up(3)
        pose["c"] = up(4)
        pose["b"] = nil
        all += said()
        pose.jointNames = ["b", "c"]
        all += said()
        record("a pose, joint by joint", all)
        var set = SkeletalPosesComponent(poses: [pose, SkeletalPose(id: "q", joints: [("a", up(8))])]).poses
        func held() -> [Float] { [Float(set.count)] + set.map { $0.jointTransforms.first?.translation.y ?? -1 } + [set.default?.jointTransforms.first?.translation.y ?? -1, Float(set.index(of: "q") ?? -1), set.contains("p") ? 1 : 0, set.contains("r") ? 1 : 0] }
        all = held()
        set.default = SkeletalPose(id: "r", joints: [("a", up(5))])
        all += held()
        set.default = nil
        set["q"] = SkeletalPose(id: "q", joints: [("a", up(6))])
        set["x"] = SkeletalPose(id: "x", joints: [("a", up(6))])
        all += held() + [set.set(SkeletalPose(id: "y", joints: [])) == nil ? 0 : 1, set.set(SkeletalPose(id: "q", joints: [("a", up(9))]))?.jointTransforms.first?.translation.y ?? -1]
        all += held()
        record("a set of poses", all)
        var none = SkeletalPoseSet()
        none.default = pose
        record("a set of none", [Float(none.count)])

        var parts = MeshPartCollection([.init(id: "p", materialIndex: 1), .init(id: "q", materialIndex: 2), .init(id: "p", materialIndex: 3)])
        func listed() -> [Float] { parts.map { Float($0.materialIndex) } + [-1] }
        all = listed() + [parts.insert(.init(id: "p", materialIndex: 4)) ? 1 : 0] + listed()
        all += [Float(parts.update(.init(id: "p", materialIndex: 5))?.materialIndex ?? -1)] + listed() + [Float(parts.update(.init(id: "r", materialIndex: 6))?.materialIndex ?? -1)] + listed()
        // Apple's stops at a name looked up once one before it was removed.
        all += [Float(parts["q"]?.materialIndex ?? -1), Float(parts["s"]?.materialIndex ?? -1), Float(parts.remove(id: "r")?.materialIndex ?? -1), Float(parts.remove(id: "s")?.materialIndex ?? -1)] + listed()
        record("parts by name", all)
    }
}

/// An entity that comes with a child.
private final class Pair: Entity {
    required init() {
        super.init()
        addChild(Entity())
    }
}
