import Foundation
import RealityGLES
import RealityKitShim

/// How much a GPU draws in a frame: lit triangles, then models, raised step
/// by step. Given a number of models it draws only those, for a profiler to
/// watch.
@MainActor enum Benchmark {
    static func run(_ port: Port, width: Int, height: Int, models: Int?) throws {
        print("on \(port.renderer.gpu), \(width) × \(height)")
        if let models {
            for _ in 0..<4 {
                let time = try measure(port, width: width, height: height, samples: 4) { renderer in crowd(models, .alike, shadow: false, renderer) }
                print("  \(models) models: \(format(time))")
            }
            return
        }
        for (samples, scale) in [(4, 1.0), (1, 1.0), (4, 0.7)] {
            let w = Int(Double(width) * scale), h = Int(Double(height) * scale)
            print("\n\(w) × \(h), \(samples) samples: triangles in view, milliseconds a frame")
            for thousands in [2, 50, 100, 200, 400, 800, 1600] {
                let time = try measure(port, width: w, height: h, samples: samples) { renderer in try land(triangles: thousands * 1000, renderer) }
                print("  \(thousands)k: \(format(time))")
                if time.average > 80 { break }
            }
        }
        for (crowd, shadow) in [(Crowd.different, false), (.alike, false), (.alike, true), (.copies, false), (.copies, true)] {
            print("\n\(width) × \(height), 4 samples: models of 500 triangles, \(crowd.rawValue)\(shadow ? ", in shadow" : "")")
            for count in [100, 400, 1000, 2000, 4000] {
                let time = try measure(port, width: width, height: height, samples: 4) { renderer in self.crowd(count, crowd, shadow: shadow, renderer) }
                print("  \(count): \(format(time))")
                if time.average > 80 { break }
            }
        }
        print("\n\(width) × \(height), 4 samples: triangles in view, in shadow, still and with one thing moving")
        for thousands in [100, 400] {
            for moves in [false, true] {
                let time = try measure(port, width: width, height: height, samples: 4, moves: moves) { renderer in try land(triangles: thousands * 1000, shadow: true, renderer) }
                print("  \(thousands)k, \(moves ? "moving" : "still"): \(format(time))")
            }
        }
    }

    /// Characters of 30 joints, each vertex on up to four, that move in every
    /// frame: each with a pose of its own, then as copies of eight poses.
    static func runCharacters(_ port: Port, width: Int, height: Int) throws {
        print("on \(port.renderer.gpu), \(width) × \(height), 4 samples: characters of 30 joints, all moving")
        for (triangles, sides, rings) in [(1000, 10, 50), (3000, 20, 75)] {
            for (isCopied, shadow) in [(false, false), (false, true), (true, false), (true, true)] {
                print("\n\(triangles) triangles each, \(isCopied ? "copies of 8 poses" : "a pose each")\(shadow ? ", in shadow" : "")")
                for count in [1, 25, 50, 100, 200, 400] {
                    let reed = Reed(joints: 30, height: 1, radius: 0.14, sides: sides, rings: rings, influences: 4, hasFrame: false)
                    // A step of 32 frames, ready made: what a clip costs isn't in it.
                    let steps = (0..<32).map { step in JointTransforms(reed.bend(0.05 * sin(Float(step) * .pi / 16), 0.03 * cos(Float(step) * .pi / 16))) }
                    var models: [ModelEntity] = [], step = 0
                    let time = try measure(port, width: width, height: height, samples: 4, step: {
                        step += 1
                        for (index, model) in models.enumerated() {
                            guard var poses = model.components[SkeletalPosesComponent.self] else { continue }
                            poses.poses[0].jointTransforms = steps[(step + index * 5) % 32]
                            model.components.set(poses)
                        }
                    }) { renderer in models = try characters(count, try reed.mesh(), isCopied: isCopied, shadow: shadow, renderer) }
                    print("  \(count): \(format(time))")
                    if time.average > 80 { break }
                }
            }
        }
    }

    /// Characters that play clips: what their joints cost over poses that are
    /// ready made. The GPU has as much to do each time.
    static func runClips(_ port: Port, width: Int, height: Int) throws {
        print("on \(port.renderer.gpu), \(width) × \(height), 4 samples: characters of 1000 triangles and 30 joints")
        let reed = Reed(joints: 30, height: 1, radius: 0.14, sides: 10, rings: 50, influences: 4, hasFrame: false), names = (0..<30).map { "joint \($0)" }
        let steps = (0..<32).map { step in reed.bend(0.05 * sin(Float(step) * .pi / 16), 0.03 * cos(Float(step) * .pi / 16)) }
        func clip(_ frames: [[Transform]]) throws -> AnimationResource {
            try .generate(with: SampledAnimation<JointTransforms>(jointNames: names, frames: frames.map { JointTransforms($0) }, frameInterval: 1 / 30, bindTarget: .jointTransforms)).repeat()
        }
        // Far enough apart that halfway between isn't just their sum.
        let walk = try clip(steps), turn = try clip(steps.map { $0.map { Transform(scale: $0.scale, rotation: $0.rotation * simd_quatf(angle: 0.4, axis: V3(0, 1, 0)), translation: $0.translation) } })
        for (moves, clips) in [("standing still", []), ("ready made", []), ("a clip each", [walk]), ("two clips each, half and half", [walk, turn])] {
            print("\n\(moves)")
            for count in [50, 100, 200] {
                var models: [ModelEntity] = [], step = 0
                let time = try measure(port, width: width, height: height, samples: 4, step: moves == "ready made" ? {
                    step += 1
                    for (index, model) in models.enumerated() { model.jointTransforms = steps[(step + index * 5) % 32] }
                } : nil) { renderer in
                    models = try characters(count, try reed.mesh(), isCopied: false, shadow: false, renderer)
                    for (index, model) in models.enumerated() {
                        for (layer, clip) in clips.enumerated() {
                            let playing = model.playAnimation(clip, blendLayerOffset: layer)
                            playing.time = Double(index * 5 % 32) / 30
                            if layer > 0 { playing.blendFactor = 0.5 }
                        }
                    }
                }
                print("  \(count): \(format(time))")
            }
        }
    }

    /// What a ray costs, by how many entities have shapes and which, and what
    /// it costs to make those that have to be worked out. No GPU has a part in
    /// it.
    static func runPicking() throws {
        func spent(_ times: Int, _ work: () throws -> Void) rethrows -> Double {
            let start = DispatchTime.now().uptimeNanoseconds
            for _ in 0..<times { try work() }
            return Double(DispatchTime.now().uptimeNanoseconds - start) / Double(times) / 1000
        }
        var chance = Clips.Chance(state: 3)
        func number() -> Float { Float(chance.next() % 2001) / 1000 - 1 }
        let round = (0..<500).map { _ -> V3 in
            let v = V3(number(), number(), number()) + V3(0.001, 0, 0)
            return v / (v * v).sum().squareRoot()
        }
        let ball = try MeshResource.generate(from: [heights(100)])
        print("made in microseconds: a hull of 500 points on a ball \(Int(spent(5) { _ = ShapeResource.generateConvex(from: round) })), a hull of a mesh of 20,000 triangles \(Int(spent(3) { _ = ShapeResource.generateConvex(from: ball) }))")
        var ground: ShapeResource?
        let made = spent(1) { ground = waitFor { try await .generateStaticMesh(from: ball) } }
        print("  a static mesh of 20,000 triangles \(Int(made))")
        guard let ground else { return }
        for (name, shape) in [("boxes", ShapeResource.generateBox(size: V3(0.6, 0.6, 0.6))), ("capsules", .generateCapsule(height: 1, radius: 0.3)), ("hulls of 250 faces", .generateConvex(from: round.map { $0 * 0.3 }))] {
            for count in [100, 1000, 5000] {
                let renderer = try RealityRenderer(), root = Entity(), across = Int(Double(count).squareRoot().rounded(.up))
                for index in 0..<count {
                    let entity = Entity()
                    entity.position = V3(Float(index % across - across / 2), 0, Float(index / across - across / 2))
                    entity.components.set(CollisionComponent(shapes: [shape]))
                    root.addChild(entity)
                }
                renderer.entities.append(root)
                guard let scene = root.scene else { return }
                var hits = 0
                let time = spent(200) { hits += scene.raycast(origin: V3(number() * 3, 12, 9), direction: V3(number(), -4, -3)).count }
                print("  \(count) \(name): \(Int(time)) microseconds a ray, \(Float(hits) / 200) hits")
            }
        }
        let renderer = try RealityRenderer(), entity = Entity()
        entity.components.set(CollisionComponent(shapes: [ground]))
        renderer.entities.append(entity)
        guard let scene = entity.scene else { return }
        var hits = 0
        let time = spent(2000) { hits += scene.raycast(origin: V3(number() * 4, 12, 9), direction: V3(number(), -4, -3)).count }
        print("  a static mesh of 20,000 triangles: \(Int(time)) microseconds a ray, \(Float(hits) / 2000) hits")
    }

    /// Rough ground, of as many squares along each side.
    private static func heights(_ sides: Int) -> MeshDescriptor {
        var descriptor = MeshDescriptor(name: "ground"), indices: [UInt32] = []
        descriptor.positions = .init((0...sides).flatMap { z in (0...sides).map { x in V3(Float(x) / Float(sides) * 20 - 10, sin(Float(x) * 0.3) * cos(Float(z) * 0.2), Float(z) / Float(sides) * 20 - 10) } })
        for z in 0..<sides { for x in 0..<sides {
            let a = UInt32(z * (sides + 1) + x), b = a + UInt32(sides) + 1
            indices += [a, b, a + 1, a + 1, b, b + 1]
        } }
        descriptor.primitives = .triangles(indices)
        return descriptor
    }

    /// For what is only made without blocking.
    private static func waitFor(_ work: @escaping @MainActor () async throws -> ShapeResource) -> ShapeResource? {
        var made: ShapeResource?, isOver = false
        Task { @MainActor in
            made = try? await work()
            isOver = true
        }
        while !isOver { RunLoop.main.run(mode: .default, before: Date(timeIntervalSinceNow: 0.001)) }
        return made
    }

    /// Tufts of 500 triangles, copies of one entity's, that a geometry modifier
    /// moves with the time, beside such as stand still.
    static func runModifiers(_ port: Port, width: Int, height: Int) throws {
        print("on \(port.renderer.gpu), \(width) × \(height), 4 samples: copies of 500 triangles on a floor")
        guard let device = MTLCreateSystemDefaultDevice() else { return }
        let library = try device.makeLibrary(source: """
        void leaf() { surface_set_base_color(half3(material_constants_base_color_tint())); surface_set_roughness(half(0.7)); }
        void sway() {
            float3 at = geometry_model_position();
            float up = at.y + 0.5, by = sin(uniforms_time() * 2.0 + uniforms_model_to_world()[3].x) * 0.2;
            geometry_set_model_position_offset(float3(by * up * up, 0.0, 0.0));
            geometry_set_normal(geometry_normal() - float3(0.0, 2.0 * by * up * geometry_normal().x, 0.0));
        }
        """, options: nil)
        for shadow in [false, true] {
            for isMoved in [false, true] {
                print("\n\(isMoved ? "swaying" : "still")\(shadow ? ", in shadow" : "")")
                for count in [100, 400, 1000, 2000] {
                    let time = try measure(port, width: width, height: height, samples: 4) { renderer in
                        let reed = Reed(height: 1, radius: 0.12, sides: 10, rings: 25), mesh = try reed.mesh(), across = Int(Float(count * 2).squareRoot().rounded(.up)), leaf = CustomMaterial.SurfaceShader(named: "leaf", in: library)
                        renderer.orthographic(from: V3(0, 9, 9), height: 11)
                        renderer.sun(from: V3(-3, 6, 3), lux: 1500, shadow: shadow ? .init(shadowProjection: .fixed(zNear: -20, zFar: 40, orthographicScale: 30), depthBias: 1) : nil)
                        renderer.add(.generatePlane(width: 40, depth: 40), [surface(color(0.5, 0.6, 0.5), roughness: 0.9)])
                        var material = try CustomMaterial(surfaceShader: leaf, geometryModifier: isMoved ? .init(named: "sway", in: library) : nil, lightingModel: .lit)
                        material.baseColor.tint = color(0.4, 0.75, 0.3)
                        let model = renderer.add(mesh, [material]), data = try LowLevelInstanceData(instanceCount: count)
                        data.withMutableTransforms { places in
                            for i in 0..<count { places[i] = Transform(scale: V3(1, 0.8, 1), translation: V3((Float(i % across) + 0.5) / Float(across) * 22 - 11, 0, (Float(i / across) + 0.5) / Float(across) * 26 - 7)).matrix }
                        }
                        model.components.set(try MeshInstancesComponent(mesh: mesh, instances: data))
                    }
                    print("  \(count): \(format(time))")
                }
            }
        }
    }

    /// Local lights over plain ground that fills the view, where each pixel is
    /// lit once: some that reach all of it, then small ones, of which three or
    /// four reach any one place, and spot lights. Then the small ones, and the
    /// shadows, with 1,000 models of 500 triangles on it.
    static func runLights(_ port: Port, width: Int, height: Int) throws {
        print("on \(port.renderer.gpu), \(width) × \(height), 4 samples: point and spot lights beside a sun")
        func points(_ count: Int, radius: Float, _ renderer: RealityRenderer) {
            let across = Int((Float(count) * 1.2).squareRoot().rounded(.up)), down = (count + across - 1) / across
            for index in 0..<count {
                let light = PointLight()
                light.light = PointLightComponent(color: color(1, 0.7, Double(index % 4) / 4), intensity: 6000, attenuationRadius: radius)
                light.position = V3((Float(index % across) + 0.5) / Float(across) * 28 - 14, 0.8, (Float(index / across) + 0.5) / Float(down) * 16 - 8)
                renderer.entities.append(light)
            }
        }
        func spots(_ count: Int, shadow: Bool, _ renderer: RealityRenderer) {
            for index in 0..<count {
                let light = SpotLight(), x = (Float(index) + 0.5) / Float(count) * 28 - 14
                light.light = SpotLightComponent(intensity: 60000, innerAngleInDegrees: 50, outerAngleInDegrees: 80, attenuationRadius: 20)
                light.look(at: V3(x, 0, 0), from: V3(x - 1, 7, 2), relativeTo: nil)
                light.shadow = shadow ? .init() : nil
                renderer.entities.append(light)
            }
        }
        for isCrowded in [false, true] {
            print("\n\(isCrowded ? "with 1000 models" : "bare ground")")
            func measure(_ name: String, _ light: (RealityRenderer) -> Void) throws {
                let time = try self.measure(port, width: width, height: height, samples: 4) { renderer in
                    if isCrowded { crowd(1000, .alike, shadow: false, renderer) } else { try land(triangles: 2000, renderer) }
                    light(renderer)
                }
                print("  \(name): \(format(time))")
            }
            try measure("none") { _ in }
            for count in isCrowded ? [1] : [1, 2, 4, 8] { try measure("\(count) all over") { points(count, radius: 60, $0) } }
            // As far as it takes for a circle of each to add up to four views.
            for count in [16, 64, 200] { try measure("\(count) small ones") { points(count, radius: (28 * 16 * 3.5 / Float(count) / .pi).squareRoot(), $0) } }
            for count in [1, 4] {
                for shadow in isCrowded ? [false, true] : [false] { try measure("\(count) spot\(count == 1 ? "" : "s")\(shadow ? " with shadows" : "")") { spots(count, shadow: shadow, $0) } }
            }
        }
    }

    /// What light from all round costs a pixel, and making it once.
    static func runEnvironments(_ port: Port, width: Int, height: Int) throws {
        print("on \(port.renderer.gpu), \(width) × \(height), 4 samples: an environment beside a sun")
        func sheet(_ width: Int) throws -> EnvironmentResource {
            try EnvironmentResource(equirectangular: RasterImage(width: width, height: width / 2, pixels: (0..<width * width / 2).flatMap { [UInt8($0 / width * 255 * 2 / width), 128, 200, 255] }))
        }
        let first = try sheet(256), second = try sheet(256)
        for isCrowded in [false, true] {
            print("\n\(isCrowded ? "with 1000 models" : "bare ground")")
            func measure(_ name: String, _ light: (RealityRenderer) -> Void) throws {
                let time = try self.measure(port, width: width, height: height, samples: 4) { renderer in
                    if isCrowded { crowd(1000, .alike, shadow: false, renderer) } else { try land(triangles: 2000, renderer) }
                    light(renderer)
                }
                print("  \(name): \(format(time))")
            }
            try measure("none") { _ in }
            try measure("one") { $0.lighting.resource = first }
            try measure("between two") { renderer in
                let light = Entity()
                light.components.set(ImageBasedLightComponent(source: .blend(first, second, 0.5)))
                renderer.entities.append(light)
                for entity in renderer.entities where entity !== light { entity.components.set(ImageBasedLightReceiverComponent(imageBasedLight: light)) }
            }
        }
        print("\nmaking one, beyond what a frame takes")
        let output = try RealityRenderer.CameraOutput(.singleProjection(colorTexture: try port.texture(width: 256, height: 256))), renderer = try RealityRenderer()
        try land(triangles: 2000, renderer)
        func spent(_ sky: EnvironmentResource) throws -> Double {
            renderer.lighting.resource = sky
            port.renderer.wait(framesBehind: 0)
            let start = Date()
            try renderer.updateAndRender(deltaTime: 1 / 60, cameraOutput: output)
            port.renderer.wait(framesBehind: 0)
            return Date().timeIntervalSince(start) * 1000
        }
        // The first builds the programs too.
        for (width, dimension) in [(64, nil), (256, nil), (1024, nil), (1024, 64), (4096, nil), (4096, 128)] as [(Int, Int?)] {
            guard case let .sheet(image) = try sheet(width).source else { continue }
            let sky = try EnvironmentResource(equirectangular: image, options: .init(specularCubeDimension: dimension)), first = try spent(sky)
            print("  from \(width) × \(width / 2)\(dimension.map { ", \($0) across" } ?? ""): \(String(format: "%.1f", first - (try spent(sky)))) ms")
        }
    }

    /// All over a floor in view.
    private static func characters(_ count: Int, _ mesh: MeshResource, isCopied: Bool, shadow: Bool, _ renderer: RealityRenderer) throws -> [ModelEntity] {
        renderer.orthographic(from: V3(0, 20, 14), height: 12)
        renderer.sun(from: V3(-15, 30, 10), lux: 3000, shadow: shadow ? .init(shadowProjection: .fixed(zNear: 1, zFar: 80, orthographicScale: 50), depthBias: 1) : nil)
        renderer.add(.generatePlane(width: 44, depth: 28), [surface(color(0.5, 0.6, 0.3), roughness: 0.8)])
        let across = max(1, Int((Double(count) * 1.8).squareRoot().rounded(.up))), skin = surface(color(0.8, 0.5, 0.4), roughness: 0.7)
        func place(_ i: Int) -> V3 { V3((Float(i % across) + 0.5) / Float(across) * 20 - 10, 0, (Float(i / across) + 0.5) / Float(across) * 22 - 6) }
        guard isCopied else { return (0..<count).map { renderer.add(mesh, [skin], at: place($0)) } }
        return try (0..<min(8, count)).map { first in
            let own = Array(stride(from: first, to: count, by: 8)), data = try LowLevelInstanceData(instanceCount: own.count), model = renderer.add(mesh, [skin])
            data.withMutableTransforms { for (index, i) in own.enumerated() { $0[index] = Transform(translation: place(i)).matrix } }
            model.components.set(try MeshInstancesComponent(mesh: mesh, instances: data))
            return model
        }
    }

    private struct Time {
        var average: Double
        /// What the CPU spends making and sending a frame.
        var cpu: Double
        /// The GPU's clock in MHz, where a phone tells: it changes with the
        /// load and the heat, and the times with it.
        var clock: Double?
    }

    private static func format(_ time: Time) -> String {
        String(format: "%.1f ms, %.1f of them the CPU's", time.average, time.cpu) + (time.clock.map { String(format: ", at %.0f MHz", $0) } ?? "")
    }

    /// Samsung's own GPUs, then Qualcomm's.
    private static func gpuClock() -> Double? {
        for (path, unit) in [("/sys/kernel/gpu/gpu_clock", 1e3), ("/sys/class/kgsl/kgsl-3d0/gpuclk", 1e6)] {
            if let text = try? String(contentsOfFile: path, encoding: .utf8), let value = Double(text.trimmingCharacters(in: .whitespacesAndNewlines)), value > 0 { return value / unit }
        }
        return nil
    }

    private static func measure(_ port: Port, width: Int, height: Int, samples: Int, moves: Bool = false, step: (() -> Void)? = nil, _ build: (RealityRenderer) throws -> Void) throws -> Time {
        let texture = try port.texture(width: width, height: height)
        let output = try RealityRenderer.CameraOutput(.singleProjection(colorTexture: texture))
        let renderer = try RealityRenderer()
        renderer.cameraSettings.antialiasing = samples == 4 ? .multisample4X : .none
        renderer.cameraSettings.colorBackground = .color(gray(0.5))
        try build(renderer)
        func frame() throws -> Double {
            let start = Date()
            step?()
            // The shadow map is drawn again when anything in it moved.
            if moves { let last = renderer.entities[renderer.entities.count - 1]; last.position.y = last.position.y == 0 ? 1e-4 : 0 }
            try renderer.updateAndRender(deltaTime: 1 / 60, cameraOutput: output)
            let spent = Date().timeIntervalSince(start)
            port.renderer.wait(framesBehind: 2)
            return spent
        }
        // Long enough for the clock speeds to rise to the load.
        let warm = Date()
        while Date().timeIntervalSince(warm) < 1.5 { _ = try frame() }
        port.renderer.wait(framesBehind: 0)
        let start = Date()
        var frames = 0, cpu = 0.0, clocks: [Double] = []
        while Date().timeIntervalSince(start) < 3 {
            cpu += try frame()
            frames += 1
            if frames % 16 == 0, let clock = gpuClock() { clocks.append(clock) }
        }
        port.renderer.wait(framesBehind: 0)
        return Time(average: Date().timeIntervalSince(start) * 1000 / Double(frames), cpu: cpu * 1000 / Double(frames), clock: clocks.isEmpty ? nil : clocks.reduce(0, +) / Double(clocks.count))
    }

    /// Hills that fill the view, seen at a slant, in patches of 20,000
    /// triangles laid out as a game's would be: 24 bytes a vertex.
    private static func land(triangles: Int, shadow: Bool = false, _ renderer: RealityRenderer) throws {
        renderer.orthographic(from: V3(0, 20, 14), height: 12)
        renderer.sun(from: V3(-15, 30, 10), lux: 3000, shadow: shadow ? .init(shadowProjection: .fixed(zNear: 1, zFar: 80, orthographicScale: 50), depthBias: 1) : nil)
        let patches = max(1, triangles / 20000), across = Int(Double(patches).squareRoot().rounded(.up)), down = (patches + across - 1) / across
        let side = max(2, Int((Double(triangles) / Double(across * down) / 2).squareRoot()))
        let size = SIMD2<Float>(44, 28), material = surface(color(0.5, 0.6, 0.3), roughness: 0.8)
        for patch in 0..<across * down {
            let corner = SIMD2(Float(patch % across) / Float(across) - 0.5, Float(patch / across) / Float(down) - 0.5) * size
            let step = size / SIMD2(Float(across), Float(down)) / Float(side)
            let mesh = try LowLevelMesh(descriptor: .init(
                vertexCapacity: (side + 1) * (side + 1),
                vertexAttributes: [.init(semantic: .position, format: .float3, offset: 0), .init(semantic: .normal, format: .char4Normalized, offset: 12), .init(semantic: .uv0, format: .float2, offset: 16)],
                vertexLayouts: [.init(bufferIndex: 0, bufferStride: 24)], indexCapacity: side * side * 6, indexType: .uint16
            ))
            mesh.withUnsafeMutableBytes(bufferIndex: 0) { bytes in
                for i in 0..<(side + 1) * (side + 1) {
                    let x = corner.x + Float(i % (side + 1)) * step.x, z = corner.y + Float(i / (side + 1)) * step.y
                    let normal = V3(-0.4 * cos(x * 2), 1, 0.4 * sin(z * 2)) / 1.1
                    for (k, value) in [x, 0.2 * sin(x * 2) + 0.2 * cos(z * 2), z].enumerated() { bytes.storeBytes(of: value, toByteOffset: i * 24 + k * 4, as: Float.self) }
                    for k in 0..<3 { bytes.storeBytes(of: Int8(max(-127, min(127, normal[k] * 127))), toByteOffset: i * 24 + 12 + k, as: Int8.self) }
                }
            }
            mesh.withUnsafeMutableIndices { bytes in
                let indices = bytes.bindMemory(to: UInt16.self)
                var next = 0
                for row in 0..<side {
                    for column in 0..<side {
                        let i = row * (side + 1) + column
                        for corner in [i, i + side + 1, i + side + 2, i, i + side + 2, i + 1] { indices[next] = UInt16(corner); next += 1 }
                    }
                }
            }
            let far = corner + step * Float(side)
            mesh.parts.append(.init(indexCount: side * side * 6, bounds: BoundingBox(min: V3(corner.x, -0.4, corner.y), max: V3(far.x, 0.4, far.y))))
            renderer.add(try MeshResource(from: mesh), [material])
        }
    }

    private enum Crowd: String {
        /// Each an entity of its own, no two of a colour.
        case different = "all different"
        /// Each an entity of its own.
        case alike
        /// In groups of 64 copies.
        case copies = "as instances"
    }

    /// Small models all over a floor.
    private static func crowd(_ count: Int, _ crowd: Crowd, shadow: Bool, _ renderer: RealityRenderer) {
        renderer.orthographic(from: V3(0, 20, 14), height: 12)
        renderer.sun(from: V3(-15, 30, 10), lux: 3000, shadow: shadow ? .init(shadowProjection: .fixed(zNear: 1, zFar: 80, orthographicScale: 50), depthBias: 1) : nil)
        renderer.add(.generatePlane(width: 44, depth: 28), [surface(color(0.5, 0.6, 0.3), roughness: 0.8)])
        // A cone's 128 triangles, four to a model.
        let cone = MeshResource.generateCone(height: 0.4, radius: 0.12)
        let materials = (0..<4).map { surface(color(0.3 + Double($0) * 0.2, 0.4, 0.3), roughness: 0.7) }
        let across = Int((Double(count) * 1.8).squareRoot().rounded(.up))
        func place(_ i: Int) -> V3 { V3(Float(i % across) / Float(across) * 20 - 10, 0.2, Float(i / across) / Float(across) * 22 - 6) }
        func part(_ k: Int) -> V3 { V3(Float(k % 2) * 0.1, Float(k) * 0.1, 0) }
        if crowd == .copies {
            for first in stride(from: 0, to: count, by: 64) {
                for k in 0..<4 {
                    let copies = min(64, count - first), model = renderer.add(cone, [materials[k]])
                    guard let data = try? LowLevelInstanceData(instanceCount: copies) else { return }
                    data.withMutableTransforms { for i in 0..<copies { $0[i] = Transform(translation: place(first + i) + part(k)).matrix } }
                    model.components.set((try? MeshInstancesComponent(mesh: cone, instances: data)) ?? MeshInstancesComponent())
                }
            }
            return
        }
        for i in 0..<count {
            let base = Entity()
            base.position = place(i)
            for k in 0..<4 {
                let model = ModelEntity(mesh: cone, materials: [crowd == .alike ? materials[k] : surface(color(Double(i) / Double(count), 0.4, Double(k) * 0.2), roughness: 0.7)])
                model.position = part(k)
                base.addChild(model)
            }
            renderer.entities.append(base)
        }
    }
}
