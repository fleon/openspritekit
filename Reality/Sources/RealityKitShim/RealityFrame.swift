#if SPRITEKIT_SHIM
import Foundation
import SpriteKitShim

/// Everything one frame draws, worked out: what the renderer's walk over the
/// entities comes to, and all the GL half is given.
@MainActor public struct RealityFrame {
    /// Where a model stands.
    public struct Placement {
        public var world: float4x4
        /// Turns its normals, whose length no longer counts.
        public var normal: simd_float3x3
    }

    public struct DirectionalLight {
        /// The way back to the light.
        public var direction: SIMD3<Float>
        /// Its colour times its lux, over 683.
        public var color: SIMD3<Float>
    }

    /// One part of a mesh, with one material.
    public struct Draw {
        /// Into `placements`.
        public var placement: Int
        public var mesh: LowLevelMesh
        public var part: LowLevelMesh.Part
        public var surface: SurfaceDescription
        /// How far along the camera's view the middle of its box is, for
        /// sorting.
        public var depth: Float
    }

    /// In pixels, from the top left.
    public var viewport: (x: Int, y: Int, width: Int, height: Int)
    /// Linear, not multiplied by its alpha. Nil keeps what the output holds.
    public var background: SIMD4<Float>?
    public var isToneMapped: Bool
    public var samples: Int
    public var viewProjection = float4x4(1)
    public var cameraPosition = SIMD3<Float>()
    public var lights: [DirectionalLight] = []
    public var placements: [Placement] = []
    public var draws: [Draw] = []

    init(roots: [Entity], camera: Entity?, settings: RealityRenderer.CameraSettings, width: Int, height: Int, viewport relative: RealityRenderer.CameraOutput.RelativeViewport) {
        func pixels(_ part: Double, of whole: Int) -> Int { Int((part * Double(whole)).rounded()) }
        viewport = (
            pixels(relative.originX, of: width), pixels(relative.originY, of: height),
            max(1, pixels(relative.width, of: width)), max(1, pixels(relative.height, of: height))
        )
        switch settings.colorBackground.value {
        case let .color(color): background = color
        case .outputTexture: background = nil
        }
        isToneMapped = settings.isToneMappingEnabled
        samples = settings.antialiasing == .multisample4X ? 4 : 1
        guard let camera else { return }
        // A camera's scale changes nothing.
        let world = camera.worldMatrix
        let place = Transform(rotation: Transform(matrix: world).rotation, translation: world.columns.3.xyz).matrix
        cameraPosition = place.columns.3.xyz
        viewProjection = Self.projection(of: camera, aspect: Float(viewport.width) / Float(viewport.height)) * place.inverse
        let view = View(frustum: Frustum(viewProjection), eye: cameraPosition, forward: -place.columns.2.xyz)
        for root in roots { add(root, at: .identity, view) }
        sort()
    }

    /// GL's: x and y from −1 to 1, and z from −1 at the near plane to 1 at
    /// the far one.
    static func projection(of camera: Entity, aspect: Float) -> float4x4 {
        if let lens = camera.components[OrthographicCameraComponent.self] {
            let isVertical = lens.scaleDirection == .vertical
            let height = isVertical ? lens.scale : lens.scale / aspect
            let depth = lens.far - lens.near
            return float4x4(
                SIMD4(1 / (height * aspect), 0, 0, 0), SIMD4(0, 1 / height, 0, 0),
                SIMD4(0, 0, -2 / depth, 0), SIMD4(0, 0, -(lens.far + lens.near) / depth, 1)
            )
        }
        let lens = camera.components[PerspectiveCameraComponent.self] ?? PerspectiveCameraComponent()
        let half = Float(tan(Double(lens.fieldOfViewInDegrees) * .pi / 360))
        let height = lens.fieldOfViewOrientation == .vertical ? half : half / aspect
        // The limit of the usual pair as the far plane goes to infinity.
        let z: (Float, Float) = lens.far.isFinite
            ? (-(lens.far + lens.near) / (lens.far - lens.near), -2 * lens.far * lens.near / (lens.far - lens.near))
            : (-1, -2 * lens.near)
        return float4x4(SIMD4(1 / (height * aspect), 0, 0, 0), SIMD4(0, 1 / height, 0, 0), SIMD4(0, 0, z.0, -1), SIMD4(0, 0, z.1, 0))
    }

    private struct View {
        let frustum: Frustum
        let eye: SIMD3<Float>
        let forward: SIMD3<Float>
    }

    private mutating func add(_ entity: Entity, at parent: float4x4, _ view: View) {
        guard entity.isEnabled else { return }
        let world = entity.localTransform.map { parent * $0.matrix } ?? parent
        if let light = entity.components[DirectionalLightComponent.self], let back = direction(world.columns.2.xyz) {
            lights.append(DirectionalLight(direction: back, color: SIMD4(linear: light.color).xyz * (light.intensity / 683)))
        }
        if let model = entity.modelComponent { add(model, at: world, view) }
        for child in entity.childEntities { add(child, at: world, view) }
    }

    private mutating func add(_ model: ModelComponent, at world: float4x4, _ view: View) {
        let mesh = model.mesh.storage
        var placement: Int?
        for part in mesh.parts where part.indexCount > 0 {
            var bounds = part.bounds
            // An empty box says nothing about where the part is.
            let isAnywhere = bounds.isEmpty
            if model.boundsMargin != 0, !isAnywhere {
                bounds.min -= SIMD3(repeating: model.boundsMargin)
                bounds.max += SIMD3(repeating: model.boundsMargin)
            }
            let placed = bounds.transformed(by: world)
            guard isAnywhere || view.frustum.mayShow(placed) else { continue }
            if placement == nil {
                placement = placements.count
                placements.append(Placement(world: world, normal: Self.turning(world)))
            }
            draws.append(Draw(
                placement: placement ?? 0, mesh: mesh, part: part,
                surface: model.materials.indices.contains(part.materialIndex) ? model.materials[part.materialIndex]._surface : .missing,
                depth: dot(placed.center - view.eye, view.forward)
            ))
        }
    }

    /// The inverse transposed, made small enough that no length in a shader
    /// overflows. A model flattened to nothing has none, and so no normals:
    /// it takes no light, as on Apple.
    static func turning(_ world: float4x4) -> simd_float3x3 {
        let turning = world.normalMatrix, (x, y, z) = turning.columns
        let largest = max(x.max(), y.max(), z.max(), -x.min(), -y.min(), -z.min())
        guard (x + y + z).sum().isFinite, largest.isFinite, largest > 0 else { return simd_float3x3(SIMD3(), SIMD3(), SIMD3()) }
        return simd_float3x3(x / largest, y / largest, z / largest)
    }

    /// Alike draws together, and the nearest first among them: what is
    /// hidden then costs little, and the GL state changes least. Apple draws
    /// in the order of the entities, which only shows where depth doesn't
    /// decide: what ignores depth, or leaves none, keeps its place, and the
    /// rest are sorted between such. What is seen through comes last, the
    /// farthest first.
    private mutating func sort() {
        func key(_ draw: Draw) -> (Int, UInt, Float) {
            let surface = draw.surface
            let state = Int(surface.shading.rawValue) << 4 | Int(surface.culling.rawValue) << 2 | (surface.isToneMapped ? 0 : 1)
            return (state, UInt(bitPattern: ObjectIdentifier(draw.mesh)), draw.depth)
        }
        let keys = draws.map(key)
        var order: [Int] = [], run: [Int] = []
        order.reserveCapacity(draws.count)
        func endRun() {
            run.sort { a, b in
                let (x, y) = (keys[a], keys[b])
                if x.0 != y.0 { return x.0 < y.0 }
                if x.1 != y.1 { return x.1 < y.1 }
                // The later of two in one place shows, as on Apple.
                return x.2 != y.2 ? x.2 < y.2 : a < b
            }
            order += run
            run.removeAll(keepingCapacity: true)
        }
        var seenThrough: [Int] = []
        for index in draws.indices {
            if draws[index].surface.opacity < 1 {
                seenThrough.append(index)
            } else if draws[index].surface.writesDepth, draws[index].surface.readsDepth {
                run.append(index)
            } else {
                endRun()
                order.append(index)
            }
        }
        endRun()
        order += seenThrough.sorted { draws[$0].depth != draws[$1].depth ? draws[$0].depth > draws[$1].depth : $0 < $1 }
        draws = order.map { draws[$0] }
    }
}

/// What a camera sees, as six planes a box can be tested against.
struct Frustum {
    /// Each is a normal pointing in, and a distance.
    let planes: [SIMD4<Float>]

    init(_ viewProjection: float4x4) {
        let rows = viewProjection.transpose
        planes = [
            rows.columns.3 + rows.columns.0, rows.columns.3 - rows.columns.0,
            rows.columns.3 + rows.columns.1, rows.columns.3 - rows.columns.1,
            rows.columns.3 + rows.columns.2, rows.columns.3 - rows.columns.2,
        ]
    }

    /// False only if the whole box is outside one plane.
    func mayShow(_ box: BoundingBox) -> Bool {
        for plane in planes {
            let normal = plane.xyz
            let nearest = SIMD3(normal.x > 0 ? box.max.x : box.min.x, normal.y > 0 ? box.max.y : box.min.y, normal.z > 0 ? box.max.z : box.min.z)
            if dot(normal, nearest) + plane.w < 0 { return false }
        }
        return true
    }
}
#endif
