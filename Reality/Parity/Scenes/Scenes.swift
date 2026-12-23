import Foundation
#if SPRITEKIT_SHIM
import RealityKitShim
#else
import AppKit
import Metal
import RealityKit
import simd
#endif

extension ParityScene {
    /// Roughness from left to right, and from top to bottom white, coloured,
    /// half metal and metal.
    static let spheres = ParityScene(name: "spheres", width: 240, height: 192) { renderer in
        renderer.cameraSettings.isToneMappingEnabled = false
        renderer.cameraSettings.colorBackground = .color(gray(0.1))
        renderer.orthographic(from: V3(0, 0, 10), height: 4)
        renderer.sun(from: V3(-3, 5, 6), lux: 1000)
        let ball = MeshResource.generateSphere(radius: 0.45)
        for (row, look) in [(color(1, 1, 1), Float(0)), (color(0.7, 0.35, 0.15), 0), (color(0.7, 0.35, 0.15), 0.5), (color(0.95, 0.75, 0.4), 1)].enumerated() {
            for (column, roughness) in [Float(0.1), 0.3, 0.5, 0.75, 1].enumerated() {
                renderer.add(ball, [surface(look.0, roughness: roughness, metallic: look.1)], at: V3(Float(column) - 2, 1.5 - Float(row), 0))
            }
        }
    }

    /// Every generated shape, through a perspective camera, under two suns.
    static let shapes = ParityScene(name: "shapes", width: 256, height: 192) { renderer in
        renderer.cameraSettings.isToneMappingEnabled = false
        renderer.cameraSettings.colorBackground = .color(gray(0))
        renderer.perspective(from: V3(3, 5, 8), degrees: 35)
        renderer.sun(from: V3(4, 6, 3), lux: 1500, color: color(1, 0.95, 0.85))
        renderer.sun(from: V3(-5, 2, 4), lux: 400, color: color(0.5, 0.65, 1))
        renderer.add(.generatePlane(width: 7, depth: 5, cornerRadius: 0.8), [surface(color(0.5, 0.55, 0.45), roughness: 0.9)])
        let shapes: [MeshResource] = [
            .generateBox(size: 0.9), .generateBox(width: 0.9, height: 0.7, depth: 0.9, cornerRadius: 0.2),
            .generateCone(height: 1.2, radius: 0.5), .generateCylinder(height: 1, radius: 0.4), .generateSphere(radius: 0.5),
            .generateBox(width: 0.8, height: 0.8, depth: 0.8, splitFaces: true),
        ]
        for (index, mesh) in shapes.enumerated() {
            let place = V3(Float(index % 3) * 1.7 - 1.7, 0.6, Float(index / 3) * 1.8 - 0.9)
            let materials: [any Material] = index == 5
                ? [color(1, 0.2, 0.2), color(0.2, 1, 0.2), color(0.2, 0.2, 1), color(1, 1, 0.2), color(0.2, 1, 1), color(1, 0.2, 1)].map { surface($0, roughness: 0.6) }
                : [SimpleMaterial(color: color(0.8, 0.7, 0.6), roughness: 0.4, isMetallic: index == 3)]
            let model = renderer.add(mesh, materials, at: place)
            model.orientation = Transform(pitch: 0.2, yaw: 0.5 + Float(index), roll: 0.1).rotation
        }
    }

    /// Which sides are drawn, and how they're lit: each culling, plain and
    /// mirrored, seen from the front and from behind; a model stretched
    /// unevenly; a disabled model; and what ignores depth.
    static let sides = ParityScene(name: "sides", width: 240, height: 192) { renderer in
        renderer.cameraSettings.isToneMappingEnabled = false
        renderer.cameraSettings.colorBackground = .color(gray(0.2))
        renderer.orthographic(from: V3(0, 0, 10), height: 4)
        renderer.sun(from: V3(2, 3, 5), lux: 1200)
        let half = MeshResource.generatePlane(width: 0.7, height: 0.7)
        for (row, culling) in [MaterialParameterTypes.FaceCulling.back, .front, .none].enumerated() {
            var material = surface(color(0.8, 0.5, 0.3), roughness: 0.4)
            material.faceCulling = culling
            for column in 0..<4 {
                let model = renderer.add(half, [material], at: V3(Float(column) - 2, 1.5 - Float(row), 0))
                model.scale = V3(column >= 2 ? -1 : 1, 1, 1)
                model.orientation = Transform(yaw: (column % 2 == 0 ? 0 : .pi) + 0.4).rotation
            }
        }
        let egg = renderer.add(.generateSphere(radius: 0.4), [surface(color(1, 1, 1), roughness: 0.5)], at: V3(-1.5, -1.5, 0))
        egg.scale = V3(1.8, 0.6, 1)
        egg.orientation = Transform(roll: 0.5).rotation
        renderer.add(half, [surface(color(1, 1, 1), roughness: 1)], at: V3(2, 0.5, 0)).isEnabled = false
        var ghost = UnlitMaterial(color: color(0.2, 0.6, 0.9), applyPostProcessToneMap: true)
        ghost.readsDepth = false
        renderer.add(.generatePlane(width: 0.5, height: 0.9), [ghost], at: V3(1.5, -1.5, -1))
        renderer.add(.generatePlane(width: 0.9, height: 0.5), [UnlitMaterial(color: color(0.9, 0.8, 0.1))], at: V3(1.5, -1.5, 0))
        renderer.add(.generatePlane(width: 0.9, height: 0.2), [ghost], at: V3(1.5, -1.5, -2))
    }

    /// The tone curve, over a background it doesn't touch.
    static let toned = ParityScene(name: "toned", width: 240, height: 144) { renderer in
        renderer.cameraSettings.colorBackground = .color(gray(0.8))
        renderer.orthographic(from: V3(0, 0, 10), height: 3)
        renderer.sun(from: V3(1, 2, 4), lux: 3000)
        let ball = MeshResource.generateSphere(radius: 0.45)
        for column in 0..<5 {
            var material = surface(color(0.9, 0.6, 0.3), roughness: 0.6)
            material.emissiveColor = .init(color: color(0.3, 0.6, 1))
            material.emissiveIntensity = Float(column * column) * 0.4
            renderer.add(ball, [material], at: V3(Float(column) - 2, 1, 0))
            let level = Double(column + 1) / 5
            let square = MeshResource.generatePlane(width: 0.8, height: 0.8)
            renderer.add(square, [UnlitMaterial(color: color(level, level * 0.5, 0.1))], at: V3(Float(column) - 2, 0, 0)).orientation = Transform(roll: 0.2).rotation
            renderer.add(square, [UnlitMaterial(color: color(level, level * 0.5, 0.1), applyPostProcessToneMap: false)], at: V3(Float(column) - 2, -1, 0)).orientation = Transform(roll: 0.2).rotation
        }
    }

    /// A mesh a game lays out itself: whole numbers for its normals, a hole
    /// in its stride, two parts with a material each and short indices.
    static let lowLevel = ParityScene(name: "low-level", width: 192, height: 144) { renderer in
        renderer.cameraSettings.isToneMappingEnabled = false
        renderer.cameraSettings.colorBackground = .color(gray(0.05))
        renderer.perspective(from: V3(0, 5, 6), degrees: 30)
        renderer.sun(from: V3(-2, 4, 1), lux: 1000)
        let side = 25, stride = 28
        let mesh = try LowLevelMesh(descriptor: .init(
            vertexCapacity: side * side,
            vertexAttributes: [
                .init(semantic: .position, format: .float3, offset: 0),
                .init(semantic: .normal, format: .short4Normalized, offset: 16),
            ],
            vertexLayouts: [.init(bufferIndex: 0, bufferStride: stride)],
            indexCapacity: (side - 1) * (side - 1) * 6, indexType: .uint16
        ))
        mesh.withUnsafeMutableBytes(bufferIndex: 0) { bytes in
            for i in 0..<side * side {
                let x = Float(i % side) / Float(side - 1) * 4 - 2, z = Float(i / side) / Float(side - 1) * 3 - 1.5
                let height = 0.3 * sin(x * 3) * cos(z * 3)
                let slope = SIMD2(0.9 * cos(x * 3) * cos(z * 3), -0.9 * sin(x * 3) * sin(z * 3))
                let normal = V3(-slope.x, 1, -slope.y) / (1 + slope.x * slope.x + slope.y * slope.y).squareRoot()
                for (k, value) in [x, height, z].enumerated() { bytes.storeBytes(of: value, toByteOffset: i * stride + k * 4, as: Float.self) }
                for (k, value) in [normal.x, normal.y, normal.z].enumerated() { bytes.storeBytes(of: Int16((value * 32767).rounded()), toByteOffset: i * stride + 16 + k * 2, as: Int16.self) }
            }
        }
        mesh.withUnsafeMutableIndices { bytes in
            let indices = bytes.bindMemory(to: UInt16.self)
            var next = 0
            for row in 0..<side - 1 {
                for column in 0..<side - 1 {
                    let i = row * side + column
                    for corner in [i, i + side, i + side + 1, i, i + side + 1, i + 1] { indices[next] = UInt16(corner); next += 1 }
                }
            }
        }
        let count = (side - 1) * (side - 1) * 3, bounds = BoundingBox(min: V3(-2, -0.4, -1.5), max: V3(2, 0.4, 1.5))
        mesh.parts.replaceAll([
            .init(indexOffset: 0, indexCount: count, topology: .triangle, materialIndex: 1, bounds: bounds),
            .init(indexOffset: count * 2, indexCount: count, topology: .triangle, materialIndex: 0, bounds: bounds),
        ])
        renderer.add(try MeshResource(from: mesh), [surface(color(0.3, 0.6, 0.9), roughness: 0.3), surface(color(0.9, 0.5, 0.2), roughness: 0.8)])
    }
}
