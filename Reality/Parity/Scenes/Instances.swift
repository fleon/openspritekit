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

@MainActor private func placed(_ places: [Transform], capacity: Int? = nil) throws -> LowLevelInstanceData {
    let data = try LowLevelInstanceData(instanceCount: places.count, instanceCapacity: capacity ?? places.count)
    data.withMutableTransforms { transforms in for (index, place) in places.enumerated() { transforms[index] = place.matrix } }
    return data
}

/// A colour and a roughness for each side of a box.
@MainActor private var sixFaces: [any Material] {
    (0..<6).map { (index: Int) -> any Material in
        let step = Double(index) * 0.1
        return surface(color(0.3 + step, 0.8 - step, index % 2 == 0 ? 0.3 : 0.7), roughness: 0.3 + Float(step))
    }
}

private func at(_ x: Float, _ y: Float, _ z: Float, scale: V3 = V3(1, 1, 1), pitch: Float = 0, yaw: Float = 0, roll: Float = 0) -> Transform {
    Transform(scale: scale, rotation: Transform(pitch: pitch, yaw: yaw, roll: roll).rotation, translation: V3(x, y, z))
}

extension ParityScene {
    static let instancing = [instances, instancedLooks, instancedParts, instancesAway, alike]

    /// Boxes of six parts with nothing set, one or another part, one no longer,
    /// and one the mesh doesn't have: with a plain material and a shader of
    /// the game's own.
    static let instancedParts = ParityScene(name: "instanced-parts", width: 320, height: 192) { renderer in
        renderer.cameraSettings.isToneMappingEnabled = false
        renderer.cameraSettings.colorBackground = .color(gray(0.1))
        renderer.orthographic(from: V3(2, 8, 6), height: 6)
        renderer.sun(from: V3(-4, 7, 3), lux: 1500, shadow: Shadow(shadowProjection: .fixed(zNear: 0.1, zFar: 30, orthographicScale: 14), depthBias: 1))
        renderer.add(.generatePlane(width: 11, depth: 7), [surface(color(0.8, 0.8, 0.75), roughness: 0.9)])
        let split = MeshResource.generateBox(width: 0.7, height: 0.7, depth: 0.7, splitFaces: true)
        let data = try placed([at(0, 0, 0.9)])
        let own = try ShaderPairs.material("passed") { $0.baseColor.tint = color(0.4, 0.8, 0.9); $0.roughness = 0.5 }
        for (row, material) in ([surface(color(0.85, 0.5, 0.3), roughness: 0.4), own] as [any Material]).enumerated() {
            for (column, set) in [[], [0], [1], [4], [9], [-1]].enumerated() {
                var component = MeshInstancesComponent()
                for index in set { component[partIndex: abs(index)] = .init(data: data) }
                if set == [-1] { component[partIndex: 1] = nil }
                renderer.add(split, Array(repeating: material, count: 6), at: V3(Float(column) * 1.5 - 3.8, 0.8, Float(row) * 2.5 - 1.8)).components.set(component)
            }
        }
    }

    /// Entities in the shadow map whose copies are out of it, or are said to
    /// be: plain ones, then a game's own shader's. One of each has its copy at
    /// home, one far off, one at home with a box far off, and one far off with
    /// a box at home.
    static let instancesAway = ParityScene(name: "instances-away", width: 256, height: 160) { renderer in
        renderer.cameraSettings.isToneMappingEnabled = false
        renderer.cameraSettings.colorBackground = .color(gray(0.1))
        renderer.orthographic(from: V3(2, 8, 6), height: 5)
        renderer.sun(from: V3(-4, 7, 3), lux: 1500, shadow: Shadow(shadowProjection: .fixed(zNear: 0.1, zFar: 30, orthographicScale: 14), depthBias: 1))
        renderer.add(.generatePlane(width: 8, depth: 5), [surface(color(0.8, 0.8, 0.75), roughness: 0.9)])
        let ball = MeshResource.generateSphere(radius: 0.35)
        let own = try ShaderPairs.material("passed") { $0.baseColor.tint = color(0.4, 0.8, 0.9); $0.roughness = 0.5 }
        let home = BoundingBox(min: V3(-0.4, -0.4, -0.4), max: V3(0.4, 0.4, 0.4)), away = BoundingBox(min: V3(99, -0.4, -0.4), max: V3(100, 0.4, 0.4))
        for (row, material) in ([surface(color(0.85, 0.5, 0.3), roughness: 0.4), own] as [any Material]).enumerated() {
            for (column, (x, box)) in [(Float(0), BoundingBox?.none), (100, .none), (0, away), (100, home)].enumerated() {
                renderer.add(ball, [material], at: V3(Float(column) * 1.7 - 2.5, 0.8, Float(row) * 2 - 1)).components.set(try MeshInstancesComponent(mesh: ball, instances: try placed([at(x, 0, 0)]), bounds: box))
            }
        }
    }

    /// Boxes of six parts under a stretched and turned entity: every part at
    /// the same places but one, which has its own, and one with none. Copies
    /// turned, stretched, mirrored and flat, in one another's shadow; fewer
    /// than there is room for; and others that a box says are elsewhere. Then
    /// some are moved, others written by a command buffer, and one more shown.
    static let instances: ParityScene = {
        var boxes: LowLevelInstanceData?, balls: LowLevelInstanceData?, cones: LowLevelInstanceData?
        var scene = ParityScene(name: "instances", width: 288, height: 224) { renderer in
            renderer.cameraSettings.isToneMappingEnabled = false
            renderer.cameraSettings.colorBackground = .color(gray(0.1))
            renderer.orthographic(from: V3(2, 8, 6), height: 7)
            renderer.sun(from: V3(-4, 7, 3), lux: 1500, shadow: Shadow(shadowProjection: .fixed(zNear: 0.1, zFar: 30, orthographicScale: 14), depthBias: 1))
            renderer.add(.generatePlane(width: 9, depth: 8), [surface(color(0.8, 0.8, 0.75), roughness: 0.9)])
            let faces = sixFaces
            let split = MeshResource.generateBox(width: 0.7, height: 0.7, depth: 0.7, splitFaces: true)
            let shared = try placed([
                at(-2.4, 0.5, -1.6), at(-1, 0.6, -1.6, yaw: 0.6), at(0.4, 0.8, -1.6, scale: V3(0.5, 2, 1), pitch: 0.4), at(1.8, 0.6, -1.6, scale: V3(-1, 1, 1), yaw: 0.5),
                at(-2.4, 0.5, 0, scale: V3(1.4, 0.3, 1.4), roll: 0.5), at(-1, 1.4, 0, pitch: 0.8, yaw: 0.4), at(1.8, 0.4, 0, scale: V3(1, 0, 1)),
            ])
            boxes = shared
            var component = try MeshInstancesComponent(mesh: split, instances: shared)
            component[partIndex: 1] = .init(data: try placed([at(-2.4, 0.5, -1.6), at(0.4, 0.9, 0), at(1.1, 1.2, 0.2, roll: 0.4)]))
            component[partIndex: 4] = nil
            let stretched = renderer.add(split, faces, at: V3(0.1, 0, 0.2))
            stretched.transform = Transform(scale: V3(1.2, 1, 0.9), rotation: Transform(yaw: 0.2).rotation, translation: V3(0.2, 0, 0.2))
            stretched.components.set(component)

            let ball = MeshResource.generateSphere(radius: 0.3), clay = surface(color(0.85, 0.5, 0.3), roughness: 0.4)
            let few = try placed([at(-2.6, 0.4, 2), at(-1.8, 0.4, 2.2, scale: V3(1, 1.5, 0.7))], capacity: 5)
            balls = few
            renderer.add(ball, [clay]).components.set(try MeshInstancesComponent(mesh: ball, instances: few))
            // Every one of these is out of view, by its word.
            renderer.add(ball, [clay]).components.set(try MeshInstancesComponent(mesh: ball, instances: try placed([at(0, 3, 0)]), bounds: BoundingBox(min: V3(50, 0, 50), max: V3(51, 1, 51))))
            // Its entity is out of view, and they aren't.
            let cone = MeshResource.generateCone(height: 0.8, radius: 0.3), copies = try placed([at(-39, 0.4, 2), at(-38, 0.4, 2.2, yaw: 1)])
            cones = copies
            renderer.add(cone, [clay], at: V3(40, 0, 0)).components.set(try MeshInstancesComponent(mesh: cone, instances: copies))
            // None is still one.
            let none = try LowLevelInstanceData(instanceCount: 0, instanceCapacity: 2)
            none.withMutableTransforms { $0[0] = at(3.2, 0.4, 1).matrix; $0[1] = at(3.2, 0.4, 2).matrix }
            renderer.add(cone, [clay]).components.set(try MeshInstancesComponent(mesh: cone, instances: none))
        }
        scene.change = { _ in
            boxes?.withMutableTransforms { $0[5] = at(-0.9, 0.9, 0.3, scale: V3(1.2, 1, 1)).matrix }
            balls?.replaceMutableTransforms { for index in 0..<5 { $0[index] = at(-3 + Float(index) * 0.7, 0.3 + Float(index) * 0.2, 2).matrix } }
            balls?.instanceCount = 4
            balls?.instanceCount = 9
            var places = [at(-39, 0.5, 2.4, roll: 0.3).matrix, at(-37.6, 1.5, 1.6, scale: V3(1.3, 1.3, 1.3)).matrix]
            guard let cones, let device = MTLCreateSystemDefaultDevice(), let commands = device.makeCommandQueue()?.makeCommandBuffer(), let encoder = commands.makeBlitCommandEncoder(),
                  let buffer = device.makeBuffer(bytes: &places, length: 128, options: []) else { return }
            encoder.copy(from: buffer, sourceOffset: 0, to: cones.replace(using: commands), destinationOffset: 0, size: 128)
            encoder.endEncoding()
            commands.commit()
        }
        return scene
    }()

    /// Copies with a game's own shaders, which read where each stands; with
    /// holes, in their shadows too; seen from behind and mirrored; and seen
    /// through, one over another.
    static let instancedLooks = ParityScene(name: "instanced-looks", width: 320, height: 256) { renderer in
        renderer.cameraSettings.isToneMappingEnabled = false
        renderer.cameraSettings.colorBackground = .color(gray(0.1))
        renderer.orthographic(from: V3(0, 0, 10), height: 5)
        renderer.sun(from: V3(-3, 5, 6), lux: 1000, shadow: Shadow(shadowProjection: .fixed(zNear: 0.1, zFar: 40, orthographicScale: 14), depthBias: 1))
        renderer.add(.generatePlane(width: 8, height: 8), [surface(color(0.7, 0.7, 0.75), roughness: 0.9)], at: V3(0, 0, -1.5))
        let square = MeshResource.generatePlane(width: 0.7, height: 0.7), ball = MeshResource.generateSphere(radius: 0.3)
        @MainActor func row(_ y: Float, _ from: Float, _ mesh: MeshResource, _ material: any Material, _ count: Int = 3) throws {
            let model = renderer.add(mesh, [material], at: V3(from, y, 0))
            model.scale = V3(1, 0.9, 1)
            var places = [at(0, 0, 0, yaw: 0.4), at(0.8, 0, 0.2, scale: V3(0.8, 1.1, 0.6), pitch: 0.5, roll: 0.3), at(1.6, 0, -0.2, scale: V3(-1, 1, 0.5), yaw: 0.5)]
            if count == 4 { places.append(at(2.4, 0, 0, yaw: .pi - 0.4)) }
            model.components.set(try MeshInstancesComponent(mesh: mesh, instances: try placed(places)))
        }
        for (index, reading) in [Float(0), 1, 2, 4, 5, 12, 13].enumerated() {
            try row(2 - Float(index / 3) * 0.8, -2.8 + Float(index % 3) * 2.4, square, try ShaderPairs.material("reading", SIMD4(reading, 0, 0, 0), lit: false) { $0.faceCulling = .none })
        }
        try row(0.4, -0.4, ball, try ShaderPairs.material("waves", SIMD4(9, 0.4, 0.3, 0.4)))
        try row(-0.4, -2.8, square, try ShaderPairs.material("holes", SIMD4(2, 0, 0, 0)) { $0.faceCulling = .none }, 4)
        var clay = surface(color(0.85, 0.5, 0.3), roughness: 0.4)
        clay.faceCulling = .none
        try row(-0.4, 0.4, square, clay, 4)
        // Drawn in their order, not by how near each is.
        var glass = surface(color(0.3, 0.6, 1), roughness: 0.4)
        glass.blending = .transparent(opacity: 0.5)
        for (index, order) in [[0, 1, 2], [2, 1, 0]].enumerated() {
            let places = order.map { at(Float($0) * 0.3, Float($0) * 0.15, Float($0) * 0.4) }
            renderer.add(square, [glass], at: V3(-2.4 + Float(index) * 1.7, -1.6, 0)).components.set(try MeshInstancesComponent(mesh: square, instances: try placed(places)))
        }
        // Whether they come before or after a pane between them hangs on the
        // middle of their box, or of the one given.
        for (index, box) in [BoundingBox?.none, BoundingBox(min: V3(0, 0, 2), max: V3(0.4, 0.4, 2.2))].enumerated() {
            let x = 1 + Float(index) * 1.4
            renderer.add(square, [glass], at: V3(x, -1.6, 0)).components.set(try MeshInstancesComponent(mesh: square, instances: try placed([at(0, 0, 0), at(0.2, 0.2, 0.1)]), bounds: box))
            var pane = UnlitMaterial(color: color(0.9, 0.4, 0.2))
            pane.blending = .transparent(opacity: 0.6)
            renderer.add(square, [pane], at: V3(x + 0.3, -1.8, 0.5))
        }
    }

    /// Entities alike but for their places, which the port draws at once and
    /// Apple's may: with and without shadows, holes and a shader's own reading
    /// of where it is, one mirrored, one flat, and seen through.
    static let alike = ParityScene(name: "alike", width: 288, height: 224) { renderer in
        renderer.cameraSettings.isToneMappingEnabled = false
        renderer.cameraSettings.colorBackground = .color(gray(0.1))
        renderer.orthographic(from: V3(2, 8, 6), height: 7)
        renderer.sun(from: V3(-4, 7, 3), lux: 1500, shadow: Shadow(shadowProjection: .fixed(zNear: 0.1, zFar: 30, orthographicScale: 14), depthBias: 1))
        renderer.add(.generatePlane(width: 9, depth: 8), [surface(color(0.8, 0.8, 0.75), roughness: 0.9)])
        let split = MeshResource.generateBox(width: 0.5, height: 0.5, depth: 0.5, splitFaces: true), sheet = MeshResource.generatePlane(width: 0.7, depth: 0.7)
        let faces = sixFaces
        let holes = try ShaderPairs.material("holes", SIMD4(2, 0, 0, 0)), reading = try ShaderPairs.material("reading", SIMD4(12, 0, 0, 0), lit: false)
        for index in 0..<21 {
            let model = renderer.add(split, faces)
            model.transform = at(Float(index % 7) * 0.9 - 2.8, 0.4 + Float(index % 3) * 0.2, Float(index / 7) * 0.9 - 2.4, scale: V3(index == 5 ? -1 : 1, index == 8 ? 0 : 1, 0.7), pitch: Float(index) * 0.1, yaw: Float(index) * 0.5)
        }
        for index in 0..<6 {
            renderer.add(sheet, [holes]).transform = at(Float(index) - 2.8, 0.7, 0.8, pitch: 0.2, yaw: Float(index) * 0.3)
            renderer.add(sheet, [reading]).transform = at(Float(index) - 2.8, 0.3, 1.8, roll: Float(index) * 0.1)
        }
        var glass = surface(color(0.3, 0.6, 1), roughness: 0.4)
        glass.blending = .transparent(opacity: 0.5)
        for index in 0..<8 { renderer.add(sheet, [glass], at: V3(Float(index) * 0.4 - 1.6, 0.4 + Float(index * 5 % 8) * 0.1, 2.8)) }
    }
}
