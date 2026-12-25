// A crowd of `RepeatedMesh` copies, drawn by Apple's RealityKit: by the
// system's instancing, or as systems before iOS 26 have them. Built by
// `Scripts/copies.sh`, outside the package, with the toolkit's own source.
//
//   copies <metallib> instances|merged|entities <models> <copies of each> <triangles> <picture>
//
// The crowd moves and its numbers change for a while, which is timed, and then
// comes to rest for the picture. `entities` has one a copy, for the times only.
import CoreGraphics
import Foundation
import Metal
import RealityKit
import simd

struct RealityBackdropError: Error {
    let description: String
    init(_ description: String) { self.description = description }
}

private let columns = 64, rows = 512, width = 1266, height = 585, warmUp = 90, timed = 150

private struct Vertex { var x, y, z, nx, ny, nz, u, v: Float }

/// A knobbly reed, whose top is a part of its own.
private func reed(_ triangles: Int) throws -> LowLevelMesh {
    let around = 16, up = max(2, triangles / (around * 2)), indexCount = around * up * 6, topFrom = around * (up * 3 / 4) * 6
    let mesh = try LowLevelMesh(descriptor: .init(vertexCapacity: (around + 1) * (up + 1), vertexAttributes: [.init(semantic: .position, format: .float3, offset: 0), .init(semantic: .normal, format: .float3, offset: 12), .init(semantic: .uv0, format: .float2, offset: 24)], vertexLayouts: [.init(bufferIndex: 0, bufferStride: MemoryLayout<Vertex>.stride)], indexCapacity: indexCount, indexType: .uint16))
    mesh.withUnsafeMutableBytes(bufferIndex: 0) { bytes in
        let vertices = bytes.bindMemory(to: Vertex.self)
        for ring in 0...up {
            for side in 0...around {
                let high = Float(ring) / Float(up), angle = Float(side) / Float(around) * 2 * .pi, radius = 0.02 + 0.22 * sin(high * .pi) * (1 + 0.3 * sin(high * 9))
                vertices[ring * (around + 1) + side] = Vertex(x: cos(angle) * radius, y: high, z: sin(angle) * radius * 0.6, nx: cos(angle), ny: 0.1, nz: sin(angle), u: Float(side) / Float(around), v: high)
            }
        }
    }
    mesh.withUnsafeMutableIndices { bytes in
        let indices = bytes.bindMemory(to: UInt16.self)
        var at = 0
        for ring in 0..<up {
            for side in 0..<around {
                let low = ring * (around + 1) + side, high = low + around + 1
                for index in [low, high, low + 1, low + 1, high, high + 1] {
                    indices[at] = UInt16(index)
                    at += 1
                }
            }
        }
    }
    let box = BoundingBox(min: [-0.4, 0, -0.4], max: [0.4, 1, 0.4])
    mesh.parts.replaceAll([.init(indexCount: topFrom, bounds: box), .init(indexOffset: topFrom * 2, indexCount: indexCount - topFrom, materialIndex: 1, bounds: box)])
    return mesh
}

private func milliseconds(_ clock: clockid_t) -> Double { Double(clock_gettime_nsec_np(clock)) / 1e6 }
private func middle(_ values: [Double]) -> String { String(format: "%.2f", values.sorted()[values.count / 2]) }

@MainActor private func run() throws {
    let arguments = CommandLine.arguments, way = arguments[2]
    guard arguments.count == 7, let models = Int(arguments[3]), let each = Int(arguments[4]), let triangles = Int(arguments[5]),
          let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue(), let event = device.makeEvent() else { throw RealityBackdropError("no Metal device, or too few arguments") }
    let library = try device.makeLibrary(URL: URL(fileURLWithPath: arguments[1])), painted = CustomMaterial.SurfaceShader(named: "painted", in: library)
    RepeatedMesh.isMergedForTests = way == "merged"
    if way == "instances", !RepeatedMesh.isInstanced { throw RealityBackdropError("this system has no instancing") }

    let renderer = try RealityRenderer(), camera = Entity(), sun = DirectionalLight()
    renderer.cameraSettings.isToneMappingEnabled = false
    renderer.cameraSettings.colorBackground = .color(CGColor(gray: 0.1, alpha: 1))
    var lens = OrthographicCameraComponent()
    (lens.near, lens.far, lens.scale) = (0.1, 100, 6)
    camera.components.set(lens)
    camera.look(at: .zero, from: [0, 20, 30], relativeTo: nil)
    renderer.activeCamera = camera
    sun.light.intensity = 3000
    sun.shadow = .init(shadowProjection: .fixed(zNear: 0.1, zFar: 60, orthographicScale: 32), depthBias: 1)
    sun.look(at: .zero, from: [-12, 20, 10], relativeTo: nil)
    let plain = try CustomMaterial(surfaceShader: painted, geometryModifier: .init(named: "ground", in: library), lightingModel: .lit)
    renderer.entities.append(contentsOf: [camera, sun, ModelEntity(mesh: .generatePlane(width: 40, depth: 40), materials: [plain])])

    let state = try LowLevelTexture(descriptor: .init(pixelFormat: .rgba32Float, width: columns * 2, height: rows, textureUsage: .shaderRead)), texture = try TextureResource(from: state)
    let rowBytes = columns * 2 * MemoryLayout<SIMD4<Float>>.stride, uploads = (0..<3).compactMap { _ in device.makeBuffer(length: rowBytes * rows, options: .storageModeShared) }
    var groups: [(copies: MeshCopies, count: Int)] = [], singles: [ModelEntity] = []
    for model in 0..<models {
        let mesh = try reed(triangles)
        if way == "entities" {
            let one = try MeshResource(from: mesh)
            singles += (0..<each).map { _ in ModelEntity(mesh: one, materials: [plain, plain]) }
            continue
        }
        let repeated = try RepeatedMesh(mesh, capacity: columns, bounds: BoundingBox(min: [-30, -3, -30], max: [30, 6, 30]))
        for start in stride(from: 0, to: each, by: columns) {
            var stem = try CustomMaterial(surfaceShader: painted, geometryModifier: RepeatedMesh.modifier(named: "reed", in: library), lightingModel: .lit)
            stem.custom.texture = .init(texture)
            stem.custom.value.x = Float(groups.count)
            // Every fourth model's top is seen through.
            var top = stem
            if model % 4 == 3 {
                top = try CustomMaterial(surfaceShader: .init(named: "smoke", in: library), geometryModifier: RepeatedMesh.modifier(named: "reed", in: library), lightingModel: .lit)
                top.custom = stem.custom
                top.blending = .transparent(opacity: .init(scale: 1))
            }
            groups.append((try repeated.makeGroup(materials: [stem, top]), min(columns, each - start)))
        }
    }
    renderer.entities.append(contentsOf: singles + groups.map(\.copies.entity))

    let total = models * each, side = Int(Double(total).squareRoot().rounded(.up))
    func place(_ index: Int, _ frame: Int) -> SIMD4<Float> {
        // A little out of line, so that they stand in front of one another.
        [(Float(index % side) + 0.5) / Float(side) * 22 - 11 + 0.3 * sin(Float(index)), 0, (Float(index / side) + 0.5) / Float(side) * 14 - 7, Float(index) + Float(frame) * 0.02]
    }
    let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba16Float, width: width, height: height, mipmapped: false)
    descriptor.usage = [.renderTarget, .shaderRead]
    descriptor.storageMode = .shared
    guard let target = device.makeTexture(descriptor: descriptor), uploads.count == 3 else { throw RealityBackdropError("no texture") }
    let output = try RealityRenderer.CameraOutput(.singleProjection(colorTexture: target))
    var main: [Double] = [], process: [Double] = [], wall: [Double] = []
    for frame in 0..<warmUp + timed + 10 {
        let isAtRest = frame >= warmUp + timed, turn = isAtRest ? 0 : frame
        let begun = (milliseconds(CLOCK_THREAD_CPUTIME_ID), milliseconds(CLOCK_PROCESS_CPUTIME_ID), milliseconds(CLOCK_MONOTONIC))
        for (index, single) in singles.enumerated() {
            let stands = place(index, turn)
            single.transform = Transform(rotation: simd_quatf(angle: stands.w, axis: [0, 1, 0]), translation: [stands.x, stands.y, stands.z])
        }
        if !groups.isEmpty, let commands = queue.makeCommandBuffer(), let blit = commands.makeBlitCommandEncoder() {
            let upload = uploads[frame % 3], texels = upload.contents().bindMemory(to: SIMD4<Float>.self, capacity: rows * columns * 2)
            var index = 0
            for (row, group) in groups.enumerated() {
                try group.copies.show(isAtRest ? group.count : max(0, group.count - (frame / 5 + row) % 5))
                for copy in 0..<group.count {
                    let stands = place(index, turn), at = (row * columns + copy) * 2
                    texels[at] = stands
                    texels[at + 1] = [0.3 + 0.6 * abs(sin(Float(index))), 0.5, 0.7 - 0.5 * abs(cos(Float(index))), 0.2 * sin(stands.w * 3)]
                    index += 1
                }
            }
            blit.copy(from: upload, sourceOffset: 0, sourceBytesPerRow: rowBytes, sourceBytesPerImage: rowBytes * groups.count, sourceSize: MTLSize(width: columns * 2, height: groups.count, depth: 1), to: state.replace(using: commands), destinationSlice: 0, destinationLevel: 0, destinationOrigin: MTLOrigin())
            blit.endEncoding()
            commands.commit()
        }
        try renderer.updateAndRender(deltaTime: 1 / 60, cameraOutput: output, actionsAfterRender: [.signal(event, value: UInt64(frame + 1))])
        let sent = milliseconds(CLOCK_THREAD_CPUTIME_ID)
        if let wait = queue.makeCommandBuffer() {
            wait.encodeWaitForEvent(event, value: UInt64(frame + 1))
            wait.commit()
            wait.waitUntilCompleted()
        }
        guard frame >= warmUp, !isAtRest else { continue }
        main.append(sent - begun.0)
        process.append(milliseconds(CLOCK_PROCESS_CPUTIME_ID) - begun.1)
        wall.append(milliseconds(CLOCK_MONOTONIC) - begun.2)
    }
    var pixels = [Float16](repeating: 0, count: width * height * 4)
    target.getBytes(&pixels, bytesPerRow: width * 8, from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
    try pixels.withUnsafeBytes { Data($0) }.write(to: URL(fileURLWithPath: arguments[6]))
    let system = ProcessInfo.processInfo.operatingSystemVersion
    print("\(system.majorVersion).\(system.minorVersion)  \(models) × \(each) of \(triangles) triangles, \(way): main thread \(middle(main)) ms, all threads \(middle(process)), frame \(middle(wall)); \(device.currentAllocatedSize >> 20) MB on the GPU")
}

MainActor.assumeIsolated {
    do { try run() } catch {
        print("failed: \(error)")
        exit(1)
    }
}
