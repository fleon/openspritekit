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

        /// In the world's middle, as a run of draws that each bring their own.
        public static let origin = Placement(world: .identity, normal: simd_float3x3(diagonal: SIMD3(1, 1, 1)))
    }

    public struct DirectionalLight {
        /// The way back to the light.
        public var direction: SIMD3<Float>
        /// Its colour times its lux, over 683.
        public var color: SIMD3<Float>
        /// Into `shadows`, if it has one.
        public var shadow: Int?
    }

    /// A point or a spot light.
    public struct LocalLight {
        public var place: SIMD3<Float>
        /// Its colour times how bright it is a metre off, over 683.
        public var color: SIMD3<Float>
        /// None of it goes further.
        public var radius: Float
        /// The power of the distance it falls with.
        public var exponent: Float
        /// The way back to a spot light along its axis, and no way for a point
        /// light.
        public var direction = SIMD3<Float>()
        /// The cosines of half its angles: from the outer one on it grows, till
        /// it is all there at the inner.
        public var outer: Float = -1
        public var inner: Float = 0
        /// Into `shadows`, if it has one.
        public var shadow: Int?
    }

    /// What is all round and lights by what it looks like: one picture, or
    /// between two.
    public struct Sky {
        public var first: EnvironmentResource
        public var second: EnvironmentResource?
        /// How much there is of the light of each.
        public var strengths: SIMD2<Float>
        /// From the world to where the pictures are upright.
        public var turn = simd_float3x3(diagonal: SIMD3(1, 1, 1))
        /// Whose component says so. Nil for the renderer's own.
        fileprivate var source: Entity?
    }

    /// One part of a mesh, with one material.
    public struct Draw {
        /// Into `placements`.
        public var placement: Int
        public var mesh: LowLevelMesh
        public var part: LowLevelMesh.Part
        /// Where it is drawn, from its placement on. Nil for once, there.
        public var instances: LowLevelInstanceData?
        let drawn: DrawnSurface
        public var surface: SurfaceDescription { drawn.description }
        /// How far along the camera's view the middle of its box is, or for
        /// what is seen through how far from the camera, for sorting.
        public var depth: Float
        /// Into `fades`, or -1.
        public var fade = -1
        /// Into `skies`, or -1.
        public var sky = -1
        /// Where its joints begin in the frame's, or -1.
        package var pose = -1
        /// Which values a posed one's shader reads its posed place for.
        package var lacks: LackingValues = []
        /// As `LowLevelMesh.counts`, for a modifier that asks.
        package var counts = SIMD2<Int32>()
        /// Copies counted.
        package var indexCount: Int { part.indexCount * (instances?.drawnCount ?? 1) }
    }

    /// All that one `OpacityComponent` makes see-through. Its draws come one
    /// after another.
    public struct Fade {
        /// How much of it there is, over 0 and under 1.
        public var opacity: Float
        /// Those of its draws whose materials aren't seen through themselves:
        /// of these only the nearest shows, through which whatever is behind
        /// them all does.
        public var solid = 0..<0
        fileprivate var box = BoundingBox.empty
    }

    /// How many indices its draws read, copies counted.
    public var indexCount: Int { draws.reduce(0) { $0 + $1.indexCount } }

    /// What one light sees: where its light ends, everything else is shaded.
    public struct Shadow {
        /// Where its map is among the texels: a layer to itself for a
        /// directional light, and a quarter of one for a spot light.
        public var layer = 0
        public var corner = SIMD2<Int>()
        public var isQuarter = false
        /// From the world to what the map covers: −1 to 1 across it and up it,
        /// and −1 to 1 away from the light.
        public var projection: float4x4
        /// From the world to the light, which a shader takes for the camera.
        public var view: float4x4
        /// How far a surface is moved off itself before it is looked up, for
        /// each of a texel's `depthBias`, in metres; for a spot light a metre
        /// off it, and the further the more.
        public var offset: Float
        /// Alike ones together.
        public var casters: [Caster] = []
        /// As the frame's own.
        public var batches: [Range<Int>] = []
    }

    /// One part of a mesh in a shadow map.
    public struct Caster {
        /// Into `placements`.
        public var placement: Int
        public var mesh: LowLevelMesh
        public var part: LowLevelMesh.Part
        public var instances: LowLevelInstanceData?
        public var culling: SurfaceDescription.Culling
        /// For one whose shape only its own shaders know: it may have holes, or
        /// they move its vertices.
        public var surface: SurfaceDescription? { drawn?.description }
        let drawn: DrawnSurface?
        /// As a draw's.
        package var pose = -1
        package var lacks: LackingValues = []
        package var counts = SIMD2<Int32>()
        /// Which pose that is: another once any joint has moved.
        package var poseVersion: UInt64 = 0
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
    /// Of the point and spot lights, those that may reach what is seen.
    public var localLights: [LocalLight] = []
    /// Whether there are any, in view or not and however dim: then the shaders
    /// that look for them are used, rather than all change as one comes into
    /// view or on.
    public var hasLocalLights = false
    /// The same of spot lights that ask for a shadow.
    public var hasSpotShadows = false
    /// The picture in squares, for each pixel to go through few of them: how many
    /// pixels wide, how many side by side and, row by row from the top, which
    /// lights may reach what is in each: how many, and 256 times where they
    /// begin in `nearby`.
    package var tile = 0
    package var tilesAcross = 0
    package var tiles: [UInt32] = []
    package var nearby: [UInt8] = []
    public var skies: [Sky] = []
    public var shadows: [Shadow] = []
    public var placements: [Placement] = []
    /// What each joint of what is posed does to its vertices: three rows of
    /// four numbers, one after another.
    package var joints: [SIMD4<Float>] = []
    public var draws: [Draw] = []
    public var fades: [Fade] = []
    /// Runs of draws, in order, that differ in their placements alone, so that
    /// the GPU can be asked for each run at once: asking is what costs a phone
    /// most (`Docs/RealityKit.md`, "Speed on phones").
    public var batches: [Range<Int>] = []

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

    /// The same of a spot light, whose angle is all the way across.
    private struct SpotLamp {
        var light: Int
        var place: float4x4
        var angle: Float
        var radius: Float
        var shadow: SpotLightComponent.Shadow
    }

    /// What a draw is sorted by, in numbers alone: going over thousands of
    /// whole ones costs a phone far more.
    private struct Look: Hashable {
        var function: UInt, modifier: UInt, textures: UInt, mesh: UInt, part = 0, state = 0, sky: Int, values: UInt64 = 0

        init(_ draw: Draw) {
            let drawn = draw.drawn
            (function, modifier, textures, mesh, part) = (drawn.function, drawn.modifier, drawn.textures, UInt(bitPattern: ObjectIdentifier(draw.mesh)), draw.part.indexOffset)
            state = drawn.state << 1 | (draw.instances == nil ? 0 : 1)
            sky = draw.sky
            values = drawn.hash
        }

        /// One number is much quicker to hash than six.
        func hash(into hasher: inout Hasher) {
            var mixed = values
            func mix(_ word: UInt) { mixed = (mixed ^ UInt64(word)) &* 0x9E37_79B9_7F4A_7C15; mixed ^= mixed >> 32 }
            mix(function)
            mix(modifier)
            mix(textures)
            mix(mesh)
            mix(UInt(bitPattern: part))
            mix(UInt(bitPattern: state))
            mix(UInt(bitPattern: sky))
            hasher.combine(mixed)
        }
    }

    private var looks: [Look] = []
    private var candidates: [Candidate] = []
    private var lamps: [Lamp] = []
    private var spotLamps: [SpotLamp] = []
    /// Whether what may cast a shadow is noted, which costs time.
    private var isGathering: Bool
    /// Whether a light asks for a shadow, and so whether the next frame is to
    /// expect some.
    private(set) var hasShadowLights = false

    init(roots: [Entity], camera: Entity?, settings: RealityRenderer.CameraSettings, lighting: RealityRenderer.ImageBasedLight, width: Int, height: Int, viewport relative: RealityRenderer.CameraOutput.RelativeViewport, time: Float, expectsShadows: Bool) {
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
        let sky = add(lighting)
        for root in roots { add(root, at: .identity, view, sky: sky) }
        hasShadowLights = !lamps.isEmpty || !spotLamps.isEmpty
        if hasShadowLights, !isGathering {
            // The first shadow since the last frame: once more, with an eye to
            // what casts it.
            isGathering = true
            (lights, localLights, placements, joints, draws, fades, lamps, spotLamps) = ([], [], [], [], [], [], [], [])
            for root in roots { add(root, at: .identity, view, sky: sky) }
        }
        for lamp in lamps { addShadow(of: lamp, camera, at: place) }
        for lamp in spotLamps.prefix(max(0, Self.maximumShadows - lamps.count)) { addShadow(of: lamp, seenIn: view.frustum) }
        if hasLocalLights { spreadLights(in: view) }
        sort()
        batches = Self.batches(of: draws.count) { draws[$0].isAlike(draws[$1]) }
        lamps = []
        spotLamps = []
        candidates = []
        looks = []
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

    /// How much there is of what is under an `OpacityComponent`.
    private struct Opacity {
        /// All of those above it multiplied, and Apple keeps none in bounds.
        var part: Float
        /// Into `fades`, or -1.
        var fade = -1
    }

    private mutating func add(_ entity: Entity, at parent: float4x4, _ view: View, _ opacity: Opacity? = nil, sky: Int) {
        guard entity.isEnabled else { return }
        var opacity = opacity
        if let own = entity.opacityComponent?.opacity {
            opacity = Opacity(part: (opacity?.part ?? 1) * own)
            if let part = opacity?.part, part > 0, part < 1 {
                opacity?.fade = fades.count
                fades.append(Fade(opacity: part))
            }
        }
        let world = entity.localTransform.map { parent * $0.matrix } ?? parent
        // Most carry a model and no more.
        guard entity.hasOtherComponents else {
            if let model = entity.modelComponent { add(model, of: entity, nil, at: world, casts: isGathering, view, opacity, sky: sky) }
            for child in entity.childEntities { add(child, at: world, view, opacity, sky: sky) }
            return
        }
        var sky = sky
        if let receiver = entity.components[ImageBasedLightReceiverComponent.self] { sky = add(receiver.imageBasedLight, in: entity) }
        if let light = entity.components[DirectionalLightComponent.self], let back = direction(world.normalMatrix.columns.2), back.sum().isFinite {
            if let shadow = entity.components[DirectionalLightComponent.Shadow.self], lamps.count < Self.maximumShadows {
                lamps.append(Lamp(light: lights.count, place: Self.unscaled(world), shadow: shadow))
            }
            lights.append(DirectionalLight(direction: back, color: SIMD4(linear: light.color).xyz * (light.intensity / 683)))
        }
        if let light = entity.components[PointLightComponent.self] {
            hasLocalLights = true
            add(LocalLight(place: world.columns.3.xyz, color: SIMD4(linear: light.color).xyz * (light.intensity / (4 * .pi * 683)), radius: light.attenuationRadius, exponent: light.attenuationFalloffExponent))
        }
        if let light = entity.components[SpotLightComponent.self] {
            hasLocalLights = true
            if entity.components.has(SpotLightComponent.Shadow.self) { hasSpotShadows = true }
            let (inner, outer) = (cos(light.innerAngleInDegrees * .pi / 360), cos(light.outerAngleInDegrees * .pi / 360))
            // A cone all the way round is none, as on Apple.
            if inner > outer, light.outerAngleInDegrees < 360, let back = direction(world.normalMatrix.columns.2), back.sum().isFinite {
                let isAdded = add(LocalLight(
                    place: world.columns.3.xyz, color: SIMD4(linear: light.color).xyz * (light.intensity / (.pi * 683)), radius: light.attenuationRadius, exponent: light.attenuationFalloffExponent,
                    direction: back, outer: outer, inner: inner
                ))
                if isAdded, let shadow = entity.components[SpotLightComponent.Shadow.self] {
                    spotLamps.append(SpotLamp(light: localLights.count - 1, place: Self.unscaled(world), angle: light.outerAngleInDegrees * .pi / 180, radius: light.attenuationRadius, shadow: shadow))
                }
            }
        }
        if let model = entity.modelComponent {
            add(model, of: entity, entity.components[MeshInstancesComponent.self], at: world, casts: isGathering && (entity.components[DynamicLightShadowComponent.self]?.castsShadow ?? true), view, opacity, sky: sky)
        }
        for child in entity.childEntities { add(child, at: world, view, opacity, sky: sky) }
    }

    private mutating func add(_ model: ModelComponent, of entity: Entity, _ instances: MeshInstancesComponent?, at world: float4x4, casts: Bool, _ view: View, _ opacity: Opacity?, sky: Int) {
        // It casts as if it was all there, unless there is nothing of it.
        if let part = opacity?.part, !(part > 0) { return }
        let fade = opacity?.fade ?? -1
        let mesh = model.mesh.storage, surfaces = model.surfaces
        var placement: Int?, isTurned = false
        /// Where its joints are among the frame's, once a part needs them.
        let posed = mesh.skin == nil ? nil : entity.posed()
        var firstJoint: Int?
        #if DEBUG
        if let instances { Self.warn(of: instances, for: mesh) }
        #endif
        /// Its entity's placement, or the part's own in it.
        func stand(at place: float4x4?, isTurning: Bool) -> Int {
            if let place {
                let world = world * place
                placements.append(Placement(world: world, normal: Self.turning(world)))
                return placements.count - 1
            }
            let at = placement ?? placements.count
            if placement == nil {
                placement = at
                placements.append(Placement(world: world, normal: simd_float3x3(SIMD3(), SIMD3(), SIMD3())))
            }
            if !isTurned, isTurning {
                isTurned = true
                placements[at].normal = Self.turning(world)
            }
            return at
        }
        for (index, part) in mesh.parts.enumerated() where part.indexCount > 0 {
            let detail = mesh.detail(of: index), place = detail?.place
            let given = surfaces.indices.contains(part.materialIndex) ? surfaces[part.materialIndex] : nil
            let surface = given ?? .missing
            var bounds = part.bounds, data: LowLevelInstanceData?, isHidden = false
            if let posed, let hung = detail?.skin { bounds = posed.bounds(of: hung, at: index) }
            // What has no material stands once where its entity is, as do
            // parts past the last ever set.
            if let instances, given != nil, let number = instances.number(of: index, detail) {
                if let placed = instances[partIndex: number], placed.data.drawnCount > 0 {
                    data = placed.data
                    if !bounds.isEmpty { bounds = placed.bounds(of: bounds) }
                    // The copies stand in for all the places a model has.
                    if detail?.isRepeat ?? false { isHidden = true }
                } else {
                    isHidden = true
                }
                // It still casts, from there: only a shader of the game's own
                // casts from each copy, as Apple's do.
                if isHidden, surface.isOwn { continue }
            }
            if let place, data == nil { bounds = bounds.transformed(by: place) }
            // An empty box says nothing about where the part is.
            let isAnywhere = bounds.isEmpty
            if model.boundsMargin != 0, !isAnywhere {
                bounds.min -= SIMD3(repeating: model.boundsMargin)
                bounds.max += SIMD3(repeating: model.boundsMargin)
            }
            let placed = bounds.transformed(by: world)
            if fade >= 0, !isAnywhere, !isHidden { fades[fade].box.formUnion(placed) }
            let isSeen = !isHidden && (isAnywhere || view.frustum.mayShow(placed))
            let mayCast = casts && surface.castsShadow
            guard isSeen || mayCast, !surface.isGone else { continue }
            var pose = -1
            if let posed, let hung = detail?.skin {
                let first = firstJoint ?? joints.count / 3
                if firstJoint == nil {
                    firstJoint = first
                    joints += posed.joints
                }
                pose = first + posed.skin.firstJoints[hung.skeleton]
            }
            let lacks = detail?.skin?.lacks ?? []
            var counts = surface.modifier != 0 && mesh.counts.indices.contains(index) ? mesh.counts[index] : SIMD2()
            // Copies are counted by themselves.
            if data != nil || !surface.asksForInstance { counts.y = 0 }
            if mayCast {
                let copies = surface.isOwn ? data : nil
                candidates.append(Candidate(
                    caster: Caster(
                        placement: stand(at: copies == nil ? place : nil, isTurning: isSeen || surface.shapesItself), mesh: mesh, part: part, instances: copies,
                        culling: surface.description.culling, drawn: surface.shapesItself ? surface : nil, pose: pose, lacks: lacks, counts: counts, poseVersion: pose < 0 ? 0 : posed?.version ?? 0
                    ),
                    box: isAnywhere ? nil : placed
                ))
            }
            guard isSeen else { continue }
            let away = placed.center - view.eye, depth = surface.isBlended ? length(away) : dot(away, view.forward)
            // A place that isn't a number would leave the others unsorted.
            draws.append(Draw(
                placement: stand(at: data == nil ? place : nil, isTurning: true), mesh: mesh, part: part, instances: data, drawn: surface, depth: depth.isFinite ? depth : 0, fade: fade, sky: surface.isLit ? sky : -1, pose: pose, lacks: lacks, counts: counts
            ))
        }
    }

    #if DEBUG
    private static var hasWarned = false

    /// Apple draws none of an entity's copies that come to this many indices.
    private static func warn(of instances: MeshInstancesComponent, for mesh: LowLevelMesh) {
        guard !hasWarned else { return }
        let indices = mesh.parts.indices.reduce(0) { $0 + mesh.parts[$1].indexCount * (instances[partIndex: $1]?.data.drawnCount ?? 0) }
        guard indices >= 10_000_000 else { return }
        hasWarned = true
        print("RealityKit: an entity's instances come to \(indices) indices. Apple's draws none of them from 10,000,000 on.")
    }
    #endif

    /// The inverse transposed, made small enough that no length in a shader
    /// overflows. A model flattened to nothing has none, and so no normals:
    /// it takes no light, as on Apple.
    static func turning(_ world: float4x4) -> simd_float3x3 {
        let turning = world.normalMatrix, (x, y, z) = turning.columns
        let largest = max(x.max(), y.max(), z.max(), -x.min(), -y.min(), -z.min())
        guard (x + y + z).sum().isFinite, largest.isFinite, largest > 0 else { return simd_float3x3(SIMD3(), SIMD3(), SIMD3()) }
        return simd_float3x3(x / largest, y / largest, z / largest)
    }

    /// The most parts that are drawn in the scene's own order. Apple mixes up
    /// more, and so many cost little one by one.
    private static let inOrder = 24

    /// Apple's order: one kind of material after another, and in the order of
    /// the entities among one kind. That shows where depth doesn't decide, so
    /// what ignores depth, or leaves none, always keeps its place. In a larger
    /// scene the rest are sorted between such: alike ones together, to be one
    /// batch, and the nearest first among them, for what is hidden to cost
    /// little. Those that differ stay in order of the first of each. What is
    /// seen through comes last, the farthest first, and all that fades as one
    /// stays together.
    private mutating func sort() {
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
            var look = looks[index]
            if let group = known[look] { groups[group].draws.append(index); return }
            known[look] = groups.count
            func lead() -> Int {
                let first = leads[look] ?? index
                leads[look] = first
                return first
            }
            (look.part, look.state, look.values) = (-1, -1, 0)
            let mesh = lead()
            look.mesh = 0
            groups.append(Group(first: (lead(), mesh, index), draws: [index]))
        }
        func endRun() {
            for group in groups.sorted(by: { $0.first < $1.first }) {
                // The later of two in one place shows, however their depths
                // were rounded: within a thousandth they are in order.
                guard group.draws.count > 1 else { order.append(group.first.own); continue }
                order += group.draws.map { (depth: (draws[$0].depth * 1024).rounded(), index: $0) }.sorted { $0 < $1 }.map(\.index)
            }
            groups.removeAll(keepingCapacity: true)
            known.removeAll(keepingCapacity: true)
            leads.removeAll(keepingCapacity: true)
        }
        var kinds = [[Int]](repeating: [], count: SurfaceDescription.drawnKinds), seenThrough: [Int] = []
        // Of each fade, those that are solid and those that aren't.
        var faded = [(solid: [Int], rest: [Int])](repeating: ([], []), count: fades.count)
        for index in draws.indices {
            if draws[index].fade >= 0 {
                if draws[index].drawn.isBlended { faded[draws[index].fade].rest.append(index) } else { faded[draws[index].fade].solid.append(index) }
            } else if draws[index].drawn.isBlended { seenThrough.append(index) } else { kinds[draws[index].drawn.kind].append(index) }
        }
        let isLarge = draws.count > Self.inOrder
        if isLarge { looks = draws.map(Look.init) }
        func lineUp(_ kind: some Sequence<Int>) {
            for index in kind {
                if isLarge, draws[index].drawn.usesDepth {
                    add(index)
                } else {
                    endRun()
                    order.append(index)
                }
            }
            endRun()
        }
        for kind in kinds { lineUp(kind) }
        func farthestFirst(_ some: [Int]) -> [Int] { some.sorted { draws[$0].depth != draws[$1].depth ? draws[$0].depth > draws[$1].depth : $0 < $1 } }
        guard !fades.isEmpty else {
            order += farthestFirst(seenThrough)
            draws = order.map { draws[$0] }
            return
        }
        var all = seenThrough.map { (depth: draws[$0].depth, index: $0, fade: -1) }
        for (fade, some) in faded.enumerated() {
            guard let first = [some.solid.first, some.rest.first].compactMap({ $0 }).min() else { continue }
            let depth = length(fades[fade].box.center - cameraPosition)
            all.append((depth.isFinite ? depth : 0, first, fade))
        }
        for one in all.sorted(by: { $0.depth != $1.depth ? $0.depth > $1.depth : $0.index < $1.index }) {
            guard one.fade >= 0 else { order.append(one.index); continue }
            var solid = faded[one.fade].solid.sorted { (draws[$0].drawn.kind, $0) < (draws[$1].drawn.kind, $1) }[...]
            let start = order.count
            while let first = solid.first {
                let kind = solid.prefix { draws[$0].drawn.kind == draws[first].drawn.kind }
                lineUp(kind)
                solid = solid.dropFirst(kind.count)
            }
            fades[one.fade].solid = start..<order.count
            order += farthestFirst(faded[one.fade].rest)
        }
        draws = order.map { draws[$0] }
    }

    /// The runs in so many things whose neighbours are alike.
    private static func batches(of count: Int, areAlike: (Int, Int) -> Bool) -> [Range<Int>] {
        var batches: [Range<Int>] = [], start = 0
        for index in 0..<count where index + 1 == count || !areAlike(index, index + 1) {
            batches.append(start..<index + 1)
            start = index + 1
        }
        return batches
    }
}

extension RealityFrame.Draw {
    /// Whether it is the other but for its place. One with instances is a run
    /// by itself.
    fileprivate func isAlike(_ other: Self) -> Bool {
        instances == nil && other.instances == nil && fade == other.fade && sky == other.sky && mesh === other.mesh && part.isAlike(other.part) && counts == other.counts && drawn == other.drawn
    }
}

extension RealityFrame.Caster {
    fileprivate func isAlike(_ other: Self) -> Bool {
        instances == nil && other.instances == nil && mesh === other.mesh && part.isAlike(other.part) && counts == other.counts && culling == other.culling && drawn == other.drawn
    }
}

extension LowLevelMesh.Part {
    fileprivate func isAlike(_ other: Self) -> Bool { indexOffset == other.indexOffset && indexCount == other.indexCount && topology == other.topology }
}

// MARK: - Skies

extension RealityFrame {
    /// The renderer's own, which is the first if there is one.
    private mutating func add(_ lighting: RealityRenderer.ImageBasedLight) -> Int {
        guard let resource = lighting.resource else { return -1 }
        skies.append(Sky(first: resource, strengths: SIMD2(Self.strength(lighting.intensityExponent), 0)))
        return 0
    }

    /// Whatever lights those that receive the light of `source`. One that isn't
    /// in the scene, is disabled or has no component leaves them to the
    /// renderer's.
    private mutating func add(_ source: Entity, in entity: Entity) -> Int {
        if let known = skies.firstIndex(where: { $0.source === source }) { return known }
        guard let light = source.components[ImageBasedLightComponent.self], source.isActive, source.root === entity.root || source.root.renderer === entity.root.renderer else {
            return skies.first.map { $0.source == nil ? 0 : -1 } ?? -1
        }
        let strength = Self.strength(light.intensityExponent)
        var sky: Sky
        switch light.source {
        case .none: return -1
        case let .single(resource): sky = Sky(first: resource, strengths: SIMD2(strength, 0))
        // Past either end too, as Apple's goes.
        case let .blend(first, second, part): sky = Sky(first: first, second: second, strengths: SIMD2(1 - part, part) * strength)
        }
        if light.inheritsRotation {
            let world = Self.unscaled(source.worldMatrix)
            sky.turn = simd_float3x3(world.columns.0.xyz, world.columns.1.xyz, world.columns.2.xyz).transpose
        }
        sky.source = source
        skies.append(sky)
        return skies.count - 1
    }

    /// What isn't a number gives none, and no end of it as much as a shader
    /// can work with.
    fileprivate static func strength(_ exponent: Float) -> Float { exponent.isNaN ? 0 : min(exp2(exponent), 65504) }
}

extension RealityFrame {
    /// How many pictures light it.
    package func countSkies(of draw: Draw) -> Int { draw.sky < 0 ? 0 : skies[draw.sky].second == nil ? 1 : 2 }
}

// MARK: - Local lights

extension RealityFrame {
    /// The most that light one picture, of those that reach what it shows.
    /// Apple's has no such end.
    public nonisolated static let maximumLocalLights = 255
    package nonisolated static let maximumTiles = 1024
    /// How many places `nearby` has.
    package nonisolated static let maximumNearby = 12288

    /// Whether it gives any light.
    @discardableResult private mutating func add(_ light: LocalLight) -> Bool {
        var light = light
        guard light.color.max() > 0, light.color.sum().isFinite, light.radius > 0, light.place.sum().isFinite, !light.exponent.isNaN else { return false }
        light.exponent = min(max(light.exponent, 0), 64)
        localLights.append(light)
        return true
    }

    /// Leaves out the lights that reach nothing in view, and notes for each part
    /// of the picture which may reach what is there.
    private mutating func spreadLights(in view: View) {
        let size = SIMD2(Float(viewport.width), Float(viewport.height))
        var kept = localLights.compactMap { light -> (light: LocalLight, low: SIMD2<Float>, high: SIMD2<Float>)? in
            let ball = light.ball
            guard !ball.radius.isFinite || view.frustum.mayShow(BoundingBox(min: ball.middle - ball.radius, max: ball.middle + ball.radius)) else { return nil }
            // A pixel more, for one that is a little in is shaded in its middle.
            let (low, high) = span(ball.middle, ball.radius), top = (1 - high.y) / 2 * size.y - 1, bottom = (1 - low.y) / 2 * size.y + 1
            let (left, right) = ((low.x + 1) / 2 * size.x - 1, (high.x + 1) / 2 * size.x + 1)
            guard right >= 0, bottom >= 0, left < size.x, top < size.y else { return nil }
            return (light, SIMD2(max(left, 0), max(top, 0)), SIMD2(min(right, size.x - 1), min(bottom, size.y - 1)))
        }
        if kept.count > Self.maximumLocalLights {
            // Those that are brightest from the eye, in their order.
            let bright = kept.map { $0.light.color.max() / max(dot($0.light.place - view.eye, $0.light.place - view.eye), 1e-4) }
            kept = bright.indices.sorted { bright[$0] > bright[$1] }.prefix(Self.maximumLocalLights).sorted().map { kept[$0] }
        }
        localLights = kept.map(\.light)
        guard !kept.isEmpty else { return }
        let most = Int(Float(Self.maximumTiles).squareRoot())
        tile = max(8, (max(viewport.width, viewport.height) + most - 1) / most)
        // Wider ones, should there be too many different runs.
        while !spread(kept.map { ($0.low, $0.high) }) { tile *= 2 }
    }

    /// Whether there was room for it.
    private mutating func spread(_ spans: [(low: SIMD2<Float>, high: SIMD2<Float>)]) -> Bool {
        tilesAcross = (viewport.width + tile - 1) / tile
        // A bit for each light.
        var reaching = [SIMD4<UInt64>](repeating: SIMD4(), count: tilesAcross * ((viewport.height + tile - 1) / tile))
        for (number, span) in spans.enumerated() {
            let bit = UInt64(1) << UInt64(number & 63)
            for row in Int(span.low.y) / tile...Int(span.high.y) / tile {
                for column in Int(span.low.x) / tile...Int(span.high.x) / tile { reaching[row * tilesAcross + column][number >> 6] |= bit }
            }
        }
        var known: [SIMD4<UInt64>: UInt32] = [SIMD4(): 0]
        tiles = []
        nearby = []
        tiles.reserveCapacity(reaching.count)
        for lights in reaching {
            if let run = known[lights] { tiles.append(run); continue }
            let first = nearby.count
            for part in 0..<4 {
                var bits = lights[part]
                while bits != 0 {
                    nearby.append(UInt8(part * 64 + bits.trailingZeroBitCount))
                    bits &= bits - 1
                }
            }
            guard nearby.count <= Self.maximumNearby else { return false }
            let run = UInt32((first << 8) + (nearby.count - first))
            known[lights] = run
            tiles.append(run)
        }
        return true
    }

    /// From where to where a ball is seen, from −1 to 1 across the picture and up it.
    private func span(_ middle: SIMD3<Float>, _ radius: Float) -> (low: SIMD2<Float>, high: SIMD2<Float>) {
        guard radius.isFinite else { return (SIMD2(-1, -1), SIMD2(1, 1)) }
        let seen = view.transform(point: middle), scale = SIMD2(projection.columns.0.x, projection.columns.1.y)
        var (low, high) = (SIMD2<Float>(-1, -1), SIMD2<Float>(1, 1))
        /// A camera's scale or angle may be less than nothing, and mirror it.
        func bound(_ axis: Int, _ from: Float, _ to: Float) {
            let ends = (from * scale[axis], to * scale[axis])
            guard !ends.0.isNaN, !ends.1.isNaN else { return }
            // Of one that is all to one side both stay there, for it to be left
            // out by.
            (low[axis], high[axis]) = (max(-1, min(ends.0, ends.1)), min(1, max(ends.0, ends.1)))
        }
        if projection.columns.2.w == 0 {
            for axis in 0..<2 { bound(axis, seen[axis] - radius, seen[axis] + radius) }
            return (low, high)
        }
        let depth = -seen.z
        for axis in 0..<2 {
            // By the two lines from the eye that touch it; one that goes
            // behind the eye doesn't bound it.
            let off = seen[axis], touch = off * off + depth * depth - radius * radius
            guard touch > 0 else { continue }
            let along = touch.squareRoot(), (lower, upper) = (depth * along + off * radius, depth * along - off * radius)
            bound(axis, lower > 0 ? (off * along - depth * radius) / lower : -.infinity, upper > 0 ? (off * along + depth * radius) / upper : .infinity)
        }
        return (low, high)
    }
}

extension RealityFrame.LocalLight {
    /// The ball round all it reaches.
    fileprivate var ball: (middle: SIMD3<Float>, radius: Float) {
        guard direction != SIMD3(), outer > 0, radius.isFinite else { return (place, radius) }
        // Through a narrow cone's tip and rim, or as wide as a wide one's.
        if outer * outer > 0.5 { return (place - direction * (radius / (2 * outer)), radius / (2 * outer)) }
        return (place - direction * (radius * outer), radius * (1 - outer * outer).squareRoot())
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
    /// ones have the shadows, directional ones before spot lights and otherwise
    /// in the order of the entities.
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
        let found = found(in: Frustum(projection, ignoringNear: isAutomatic))
        if isAutomatic {
            // Whatever is between the box and the light casts, however far off.
            let nearest = found.reduce(near) { nearest, candidate in
                guard let box = candidate.box else { return nearest }
                return min(nearest, -box.transformed(by: fromLight).max.z)
            }
            if nearest < near, nearest.isFinite { projection = project(near: nearest - width * 1e-3) }
        }
        lights[lamp.light].shadow = shadows.count
        add(Shadow(layer: shadows.count, projection: projection, view: fromLight, offset: lamp.shadow.depthBias * width / Float(Self.shadowCover)), of: found, lamp.shadow.cullModeOverride)
    }

    /// How many texels a spot light's map is across, all of them covered: a
    /// little more than its cone.
    public nonisolated static let spotShadowTexels = 512
    private static let spotShadowCover: Float = 1.023

    /// As many layers as the maps take.
    public var shadowLayers: Int { (shadows.last?.layer ?? -1) + 1 }

    private mutating func addShadow(of lamp: SpotLamp, seenIn view: Frustum) {
        func plane(_ plane: SpotLightComponent.Shadow.ShadowClippingPlane, _ automatic: Float) -> Float { if case let .fixed(distance) = plane { distance } else { automatic } }
        var near = plane(lamp.shadow.zNear, 0.01)
        // Past what 32 bits can work with it is as far as can be.
        let end = plane(lamp.shadow.zFar, lamp.radius), far = end > 1e9 ? .infinity : end, half = tan(lamp.angle / 2) * Self.spotShadowCover
        guard near > 0, near.isFinite, far > near, half > 0, half.isFinite, lamp.angle < .pi, lamp.shadow.depthBias.isFinite else { return }
        let fromLight = lamp.place.inverse
        // As a perspective camera's.
        func project(near: Float) -> float4x4 {
            let z: (Float, Float) = far.isFinite ? (-(far + near) / (far - near), -2 * far * near / (far - near)) : (-1, -2 * near)
            return float4x4(SIMD4(1 / half, 0, 0, 0), SIMD4(0, 1 / half, 0, 0), SIMD4(0, 0, z.0, -1), SIMD4(0, 0, z.1, 0)) * fromLight
        }
        let projection = project(near: near)
        // One that ends before the camera's view begins isn't looked at.
        guard far.isInfinite || view.mayShow([near, far].flatMap { z in [-1, 1].flatMap { x in [-1, 1].map { y in lamp.place.transform(point: SIMD3(x * half * z, y * half * z, -z)) } } }) else { return }
        let found = found(in: Frustum(projection))
        if case .automatic = lamp.shadow.zNear {
            // The further the near plane, the finer the depths. In steps, for
            // what stands still to stay in the map while something moves.
            let nearest = found.reduce(Float.infinity) { nearest, candidate in candidate.box.map { min(nearest, -$0.transformed(by: fromLight).max.z) } ?? 0 }
            near = max(near, exp2(log2(min(nearest * 0.99, far * 0.5, 1e6)).rounded(.down)))
        }
        // Four in a layer, after the directional lights'.
        let place = shadows.last.map { last in last.isQuarter ? last.layer * 4 + last.corner.x / Self.spotShadowTexels + last.corner.y / Self.spotShadowTexels * 2 + 1 : (last.layer + 1) * 4 } ?? 0
        localLights[lamp.light].shadow = shadows.count
        add(Shadow(
            layer: place / 4, corner: SIMD2(place & 1, place >> 1 & 1) &* Self.spotShadowTexels, isQuarter: true,
            projection: project(near: near), view: fromLight, offset: lamp.shadow.depthBias * 2 * half / Float(Self.spotShadowTexels)
        ), of: found, lamp.shadow.cullModeOverride)
    }

    private func found(in frustum: Frustum) -> [Candidate] { candidates.filter { $0.box.map(frustum.mayShow) ?? true } }

    /// With what casts it.
    private mutating func add(_ shadow: Shadow, of found: [Candidate], _ cullMode: MaterialParameterTypes.FaceCulling?) {
        var casters = found.map(\.caster), shadow = shadow
        if let culling = cullMode?.resolved {
            for index in casters.indices { casters[index].culling = culling }
        }
        casters.sort { a, b in
            if (a.drawn == nil) != (b.drawn == nil) { return a.drawn == nil }
            if a.culling != b.culling { return a.culling.rawValue < b.culling.rawValue }
            let (x, y) = (UInt(bitPattern: ObjectIdentifier(a.mesh)), UInt(bitPattern: ObjectIdentifier(b.mesh)))
            if x != y { return x < y }
            if a.part.indexOffset != b.part.indexOffset { return a.part.indexOffset < b.part.indexOffset }
            if let own = a.drawn?.hash, let other = b.drawn?.hash, own != other { return own < other }
            return a.placement < b.placement
        }
        shadow.batches = Self.batches(of: casters.count) { casters[$0].isAlike(casters[$1]) }
        shadow.casters = casters
        shadows.append(shadow)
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

    /// False only if all of what has these corners is outside one plane.
    func mayShow(_ corners: [SIMD3<Float>]) -> Bool {
        planes.allSatisfy { plane in corners.contains { dot(plane.xyz, $0) + plane.w >= 0 } }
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
