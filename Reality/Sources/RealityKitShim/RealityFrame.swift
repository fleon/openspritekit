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
        /// Into `shadows`, if it has one.
        public var shadow: Int?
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

    /// What one light sees: where its light ends, everything else is shaded.
    public struct Shadow {
        /// From the world to what the map covers: −1 to 1 across it and up it,
        /// and −1 to 1 away from the light.
        public var projection: float4x4
        /// How far a surface is moved off itself before it is looked up, for
        /// each of a texel's `depthBias`, in metres.
        public var offset: Float
        /// Alike ones together.
        public var casters: [Caster] = []
    }

    /// One part of a mesh in a shadow map.
    public struct Caster {
        /// Into `placements`.
        public var placement: Int
        public var mesh: LowLevelMesh
        public var part: LowLevelMesh.Part
        public var culling: SurfaceDescription.Culling
        /// For one that may have holes, which only its shader finds.
        public var holes: SurfaceDescription?
    }

    /// In pixels, from the top left.
    public var viewport: (x: Int, y: Int, width: Int, height: Int)
    /// Linear, not multiplied by its alpha. Nil keeps what the output holds.
    public var background: SIMD4<Float>?
    public var isToneMapped: Bool
    public var samples: Int
    /// From the world to what the camera sees, and that to GL's own view of
    /// it.
    public var view = float4x4(1)
    public var projection = float4x4(1)
    public var viewProjection: float4x4 { projection * view }
    /// For the game's shaders: how much time it was told has gone by.
    public var time: Float
    public var cameraPosition = SIMD3<Float>()
    public var lights: [DirectionalLight] = []
    public var shadows: [Shadow] = []
    public var placements: [Placement] = []
    public var draws: [Draw] = []

    /// What a light may find in its way, in view or not.
    private struct Candidate {
        var caster: Caster
        /// Nil for one that may be anywhere.
        var box: BoundingBox?
    }

    /// A light's place and turn, and what it asks of its shadow.
    private struct Lamp {
        var light: Int
        var place: float4x4
        var shadow: DirectionalLightComponent.Shadow
    }

    private var candidates: [Candidate] = []
    private var lamps: [Lamp] = []
    /// Whether what may cast a shadow is noted, which costs time.
    private var isGathering: Bool
    /// Whether a light asks for a shadow, and so whether the next frame is to
    /// expect some.
    private(set) var hasShadowLights = false

    init(roots: [Entity], camera: Entity?, settings: RealityRenderer.CameraSettings, width: Int, height: Int, viewport relative: RealityRenderer.CameraOutput.RelativeViewport, time: Float, expectsShadows: Bool) {
        self.time = time
        isGathering = expectsShadows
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
        let place = Self.unscaled(world)
        cameraPosition = place.columns.3.xyz
        view = place.inverse
        projection = Self.projection(of: camera, aspect: Float(viewport.width) / Float(viewport.height))
        let view = View(frustum: Frustum(viewProjection), eye: cameraPosition, forward: -place.columns.2.xyz)
        for root in roots { add(root, at: .identity, view) }
        if !isGathering, !lamps.isEmpty {
            // The first shadow since the last frame: once more, with an eye to
            // what casts it.
            isGathering = true
            (lights, placements, draws, lamps) = ([], [], [], [])
            for root in roots { add(root, at: .identity, view) }
        }
        hasShadowLights = !lamps.isEmpty
        sort()
        for lamp in lamps { addShadow(of: lamp, camera, at: place) }
        lamps = []
        candidates = []
    }

    private static func unscaled(_ world: float4x4) -> float4x4 {
        Transform(rotation: Transform(matrix: world).rotation, translation: world.columns.3.xyz).matrix
    }

    /// GL's: x and y from −1 to 1, and z from −1 at the near plane to 1 at
    /// the far one.
    static func projection(of camera: Entity, aspect: Float) -> float4x4 {
        if let lens = camera.components[OrthographicCameraComponent.self] {
            let half = lens.halfSize(aspect: aspect)
            let depth = lens.far - lens.near
            return float4x4(
                SIMD4(1 / half.x, 0, 0, 0), SIMD4(0, 1 / half.y, 0, 0),
                SIMD4(0, 0, -2 / depth, 0), SIMD4(0, 0, -(lens.far + lens.near) / depth, 1)
            )
        }
        let lens = camera.components[PerspectiveCameraComponent.self] ?? PerspectiveCameraComponent()
        let half = lens.halfSize(aspect: aspect)
        // The limit of the usual pair as the far plane goes to infinity.
        let z: (Float, Float) = lens.far.isFinite
            ? (-(lens.far + lens.near) / (lens.far - lens.near), -2 * lens.far * lens.near / (lens.far - lens.near))
            : (-1, -2 * lens.near)
        return float4x4(SIMD4(1 / half.x, 0, 0, 0), SIMD4(0, 1 / half.y, 0, 0), SIMD4(0, 0, z.0, -1), SIMD4(0, 0, z.1, 0))
    }

    private struct View {
        let frustum: Frustum
        let eye: SIMD3<Float>
        let forward: SIMD3<Float>
    }

    private mutating func add(_ entity: Entity, at parent: float4x4, _ view: View) {
        guard entity.isEnabled else { return }
        let world = entity.localTransform.map { parent * $0.matrix } ?? parent
        if let light = entity.components[DirectionalLightComponent.self], let back = direction(world.normalMatrix.columns.2), back.sum().isFinite {
            if let shadow = entity.components[DirectionalLightComponent.Shadow.self], lamps.count < Self.maximumShadows {
                lamps.append(Lamp(light: lights.count, place: Self.unscaled(world), shadow: shadow))
            }
            lights.append(DirectionalLight(direction: back, color: SIMD4(linear: light.color).xyz * (light.intensity / 683)))
        }
        if let model = entity.modelComponent {
            add(model, at: world, casts: isGathering && (entity.components[DynamicLightShadowComponent.self]?.castsShadow ?? true), view)
        }
        for child in entity.childEntities { add(child, at: world, view) }
    }

    private mutating func add(_ model: ModelComponent, at world: float4x4, casts: Bool, _ view: View) {
        let mesh = model.mesh.storage
        var placement: Int?, isTurned = false
        for part in mesh.parts where part.indexCount > 0 {
            var bounds = part.bounds
            // An empty box says nothing about where the part is.
            let isAnywhere = bounds.isEmpty
            if model.boundsMargin != 0, !isAnywhere {
                bounds.min -= SIMD3(repeating: model.boundsMargin)
                bounds.max += SIMD3(repeating: model.boundsMargin)
            }
            let placed = bounds.transformed(by: world)
            let isSeen = isAnywhere || view.frustum.mayShow(placed)
            let surface = model.materials.indices.contains(part.materialIndex) ? model.materials[part.materialIndex]._surface : .missing
            let mayCast = casts && surface.castsShadow
            guard isSeen || mayCast, !surface.isGone else { continue }
            let at = placement ?? placements.count
            if placement == nil {
                placement = at
                placements.append(Placement(world: world, normal: simd_float3x3(SIMD3(), SIMD3(), SIMD3())))
            }
            if mayCast {
                candidates.append(Candidate(
                    caster: Caster(placement: at, mesh: mesh, part: part, culling: surface.culling, holes: surface.hasHoles ? surface : nil),
                    box: isAnywhere ? nil : placed
                ))
            }
            if !isTurned, isSeen || surface.hasHoles {
                isTurned = true
                placements[at].normal = Self.turning(world)
            }
            guard isSeen else { continue }
            let depth = dot(placed.center - view.eye, view.forward)
            // A place that isn't a number would leave the others unsorted.
            draws.append(Draw(placement: at, mesh: mesh, part: part, surface: surface, depth: depth.isFinite ? depth : 0))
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

    /// Apple's order: one kind of material after another, and in the order of
    /// the entities among one kind, though in large scenes Apple mixes those
    /// up. That shows where depth doesn't decide, so what ignores depth, or
    /// leaves none, keeps its place. The rest are
    /// sorted between such: alike ones together, for the GL state to change
    /// least, and the nearest first among them, for what is hidden to cost
    /// little. Those that differ stay in order of the first of each. What is
    /// seen through comes last, the farthest first.
    private mutating func sort() {
        struct Look: Hashable {
            var function: ObjectIdentifier?, textures: ObjectIdentifier?, mesh: ObjectIdentifier?, state = 0
        }
        struct Group {
            /// The first draw of any with its shader and textures, then with
            /// its mesh too, then of its own.
            var first: (look: Int, mesh: Int, own: Int)
            var draws: [Int]
        }
        var order: [Int] = []
        order.reserveCapacity(draws.count)
        var groups: [Group] = [], known: [Look: Int] = [:], leads: [Look: Int] = [:]
        func add(_ index: Int) {
            let surface = draws[index].surface
            var look = Look(
                function: surface.function.map(ObjectIdentifier.init), textures: surface.textures.map(ObjectIdentifier.init), mesh: ObjectIdentifier(draws[index].mesh),
                state: Int(surface.culling.rawValue) << 1 | (surface.isToneMapped ? 0 : 1)
            )
            if let group = known[look] { groups[group].draws.append(index); return }
            known[look] = groups.count
            func lead() -> Int {
                let first = leads[look] ?? index
                leads[look] = first
                return first
            }
            look.state = -1
            let mesh = lead()
            look.mesh = nil
            groups.append(Group(first: (lead(), mesh, index), draws: [index]))
        }
        func endRun() {
            for group in groups.sorted(by: { $0.first < $1.first }) {
                // The later of two in one place shows, however their depths
                // were rounded: within a thousandth they are in order.
                func depth(_ index: Int) -> Float { (draws[index].depth * 1024).rounded() }
                order += group.draws.count == 1 ? group.draws : group.draws.sorted { depth($0) != depth($1) ? depth($0) < depth($1) : $0 < $1 }
            }
            groups.removeAll(keepingCapacity: true)
            known.removeAll(keepingCapacity: true)
            leads.removeAll(keepingCapacity: true)
        }
        var kinds = [[Int]](repeating: [], count: SurfaceDescription.drawnKinds), seenThrough: [Int] = []
        for index in draws.indices {
            if draws[index].surface.isBlended { seenThrough.append(index) } else { kinds[draws[index].surface.drawnKind].append(index) }
        }
        for kind in kinds {
            for index in kind {
                if draws[index].surface.writesDepth, draws[index].surface.readsDepth {
                    add(index)
                } else {
                    endRun()
                    order.append(index)
                }
            }
            endRun()
        }
        order += seenThrough.sorted { draws[$0].depth != draws[$1].depth ? draws[$0].depth > draws[$1].depth : $0 < $1 }
        draws = order.map { draws[$0] }
    }
}

// MARK: - Shadows

extension RealityFrame {
    /// How many texels a light's map is across, whatever it covers.
    public nonisolated static let shadowTexels = 1024
    /// How many of them, in the middle, what it covers takes up: the rest stay
    /// empty, so that past its edge there is light.
    public nonisolated static let shadowCover = 1019
    /// Lights past this many shine through everything, as on Apple: the first
    /// ones, in the order of the entities, have the shadows.
    public nonisolated static let maximumShadows = 8

    private mutating func addShadow(of lamp: Lamp, _ camera: Entity, at cameraPlace: float4x4) {
        var turn = lamp.place, width: Float, near: Float, far: Float
        switch lamp.shadow.shadowProjection {
        case let .fixed(zNear, zFar, orthographicScale):
            (width, near, far) = (orthographicScale, zNear, zFar)
        case let .automatic(distance):
            // A box round the camera's view, from its near plane to that far:
            // the map is as wide as the box's diagonal, and its middle the
            // box's, moved to a whole texel of the world so that shadows don't
            // crawl as the camera moves.
            let aspect = Float(viewport.width) / Float(viewport.height), cameraNear: Float, half: SIMD2<Float>
            if let lens = camera.components[OrthographicCameraComponent.self] {
                // Apple takes its view for one that widens with the distance,
                // so the map is far too wide unless the near plane is far off.
                (cameraNear, half) = (lens.near, lens.halfSize(aspect: aspect) * (distance / lens.near))
            } else {
                let lens = camera.components[PerspectiveCameraComponent.self] ?? PerspectiveCameraComponent()
                (cameraNear, half) = (lens.near, lens.halfSize(aspect: aspect) * distance)
            }
            let depth = distance - cameraNear
            guard depth > 0 else { return }
            width = length(SIMD3(half.x * 2, half.y * 2, depth))
            turn.columns.3 = SIMD4(0, 0, 0, 1)
            let texel = width / Float(Self.shadowCover)
            let middle = cameraPlace.columns.3.xyz - cameraPlace.columns.2.xyz * ((distance + cameraNear) / 2)
            var seen = turn.transpose.transform(point: middle)
            seen.x = (seen.x / texel).rounded() * texel
            seen.y = (seen.y / texel).rounded() * texel
            turn.columns.3 = SIMD4(turn.transform(point: seen), 1)
            (near, far) = (-width / 2, width / 2)
        }
        guard width > 0, far > near, width.isFinite, near.isFinite, far.isFinite, lamp.shadow.depthBias.isFinite else { return }
        let fromLight = turn.inverse
        func project(near: Float) -> float4x4 {
            float4x4(
                SIMD4(2 / width, 0, 0, 0), SIMD4(0, 2 / width, 0, 0),
                SIMD4(0, 0, -2 / (far - near), 0), SIMD4(0, 0, -(far + near) / (far - near), 1)
            ) * fromLight
        }
        var projection = project(near: near)
        let isAutomatic = if case .automatic = lamp.shadow.shadowProjection { true } else { false }
        let frustum = Frustum(projection, ignoringNear: isAutomatic)
        var found = candidates.filter { $0.box.map(frustum.mayShow) ?? true }
        if isAutomatic {
            // Whatever is between the box and the light casts, however far off.
            let nearest = found.reduce(near) { nearest, candidate in
                guard let box = candidate.box else { return nearest }
                return min(nearest, -box.transformed(by: fromLight).max.z)
            }
            if nearest < near, nearest.isFinite { projection = project(near: nearest - width * 1e-3) }
        }
        if let culling = lamp.shadow.cullModeOverride?.resolved {
            for index in found.indices { found[index].caster.culling = culling }
        }
        var casters = found.map(\.caster)
        casters.sort { a, b in
            if (a.holes == nil) != (b.holes == nil) { return a.holes == nil }
            if a.culling != b.culling { return a.culling.rawValue < b.culling.rawValue }
            let (x, y) = (UInt(bitPattern: ObjectIdentifier(a.mesh)), UInt(bitPattern: ObjectIdentifier(b.mesh)))
            return x != y ? x < y : a.placement < b.placement
        }
        lights[lamp.light].shadow = shadows.count
        shadows.append(Shadow(projection: projection, offset: lamp.shadow.depthBias * width / Float(Self.shadowCover), casters: casters))
    }
}

extension PerspectiveCameraComponent {
    /// Half of what it sees across and up, a metre off.
    fileprivate func halfSize(aspect: Float) -> SIMD2<Float> {
        let half = Float(tan(Double(fieldOfViewInDegrees) * .pi / 360))
        let height = fieldOfViewOrientation == .vertical ? half : half / aspect
        return SIMD2(height * aspect, height)
    }
}

extension OrthographicCameraComponent {
    /// Half of what it sees across and up.
    fileprivate func halfSize(aspect: Float) -> SIMD2<Float> {
        let height = scaleDirection == .vertical ? scale : scale / aspect
        return SIMD2(height * aspect, height)
    }
}

/// What a camera or a light sees, as planes a box can be tested against.
struct Frustum {
    /// Each is a normal pointing in, and a distance.
    let planes: [SIMD4<Float>]

    init(_ viewProjection: float4x4, ignoringNear: Bool = false) {
        let rows = viewProjection.transpose
        let near = rows.columns.3 + rows.columns.2
        planes = [
            rows.columns.3 + rows.columns.0, rows.columns.3 - rows.columns.0,
            rows.columns.3 + rows.columns.1, rows.columns.3 - rows.columns.1,
            rows.columns.3 - rows.columns.2,
        ] + (ignoringNear ? [] : [near])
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
