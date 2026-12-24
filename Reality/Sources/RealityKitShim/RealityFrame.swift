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
        /// Where its joints begin in the frame's, or -1.
        package var pose = -1
        /// Which values a posed one's shader reads its posed place for.
        package var lacks: LackingValues = []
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
        /// From the world to what the map covers: −1 to 1 across it and up it,
        /// and −1 to 1 away from the light.
        public var projection: float4x4
        /// How far a surface is moved off itself before it is looked up, for
        /// each of a texel's `depthBias`, in metres.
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
        /// For one that may have holes, which only its shader finds.
        public var holes: SurfaceDescription? { drawnHoles?.description }
        let drawnHoles: DrawnSurface?
        /// As a draw's.
        package var pose = -1
        package var lacks: LackingValues = []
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

    /// What a draw is sorted by, in numbers alone: going over thousands of
    /// whole ones costs a phone far more.
    private struct Look: Hashable {
        var function: UInt, textures: UInt, mesh: UInt, part = 0, state = 0, values: UInt64 = 0

        init(_ draw: Draw) {
            let drawn = draw.drawn
            (function, textures, mesh, part) = (drawn.function, drawn.textures, UInt(bitPattern: ObjectIdentifier(draw.mesh)), draw.part.indexOffset)
            state = drawn.state << 1 | (draw.instances == nil ? 0 : 1)
            values = drawn.hash
        }

        /// One number is much quicker to hash than six.
        func hash(into hasher: inout Hasher) {
            var mixed = values
            func mix(_ word: UInt) { mixed = (mixed ^ UInt64(word)) &* 0x9E37_79B9_7F4A_7C15; mixed ^= mixed >> 32 }
            mix(function)
            mix(textures)
            mix(mesh)
            mix(UInt(bitPattern: part))
            mix(UInt(bitPattern: state))
            hasher.combine(mixed)
        }
    }

    private var looks: [Look] = []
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
            (lights, placements, joints, draws, fades, lamps) = ([], [], [], [], [], [])
            for root in roots { add(root, at: .identity, view) }
        }
        hasShadowLights = !lamps.isEmpty
        sort()
        batches = Self.batches(of: draws.count) { draws[$0].isAlike(draws[$1]) }
        for lamp in lamps { addShadow(of: lamp, camera, at: place) }
        lamps = []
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

    private mutating func add(_ entity: Entity, at parent: float4x4, _ view: View, _ opacity: Opacity? = nil) {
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
            if let model = entity.modelComponent { add(model, of: entity, nil, at: world, casts: isGathering, view, opacity) }
            for child in entity.childEntities { add(child, at: world, view, opacity) }
            return
        }
        if let light = entity.components[DirectionalLightComponent.self], let back = direction(world.normalMatrix.columns.2), back.sum().isFinite {
            if let shadow = entity.components[DirectionalLightComponent.Shadow.self], lamps.count < Self.maximumShadows {
                lamps.append(Lamp(light: lights.count, place: Self.unscaled(world), shadow: shadow))
            }
            lights.append(DirectionalLight(direction: back, color: SIMD4(linear: light.color).xyz * (light.intensity / 683)))
        }
        if let model = entity.modelComponent {
            add(model, of: entity, entity.components[MeshInstancesComponent.self], at: world, casts: isGathering && (entity.components[DynamicLightShadowComponent.self]?.castsShadow ?? true), view, opacity)
        }
        for child in entity.childEntities { add(child, at: world, view, opacity) }
    }

    private mutating func add(_ model: ModelComponent, of entity: Entity, _ instances: MeshInstancesComponent?, at world: float4x4, casts: Bool, _ view: View, _ opacity: Opacity?) {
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
                if isHidden, surface.function != 0 { continue }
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
            if mayCast {
                let copies = surface.function == 0 ? nil : data
                candidates.append(Candidate(
                    caster: Caster(
                        placement: stand(at: copies == nil ? place : nil, isTurning: isSeen || surface.hasHoles), mesh: mesh, part: part, instances: copies,
                        culling: surface.description.culling, drawnHoles: surface.hasHoles ? surface : nil, pose: pose, lacks: lacks, poseVersion: pose < 0 ? 0 : posed?.version ?? 0
                    ),
                    box: isAnywhere ? nil : placed
                ))
            }
            guard isSeen else { continue }
            let away = placed.center - view.eye, depth = surface.isBlended ? length(away) : dot(away, view.forward)
            // A place that isn't a number would leave the others unsorted.
            draws.append(Draw(
                placement: stand(at: data == nil ? place : nil, isTurning: true), mesh: mesh, part: part, instances: data, drawn: surface, depth: depth.isFinite ? depth : 0, fade: fade, pose: pose, lacks: lacks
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
        instances == nil && other.instances == nil && fade == other.fade && mesh === other.mesh && part.isAlike(other.part) && drawn == other.drawn
    }
}

extension RealityFrame.Caster {
    fileprivate func isAlike(_ other: Self) -> Bool {
        instances == nil && other.instances == nil && mesh === other.mesh && part.isAlike(other.part) && culling == other.culling && drawnHoles == other.drawnHoles
    }
}

extension LowLevelMesh.Part {
    fileprivate func isAlike(_ other: Self) -> Bool { indexOffset == other.indexOffset && indexCount == other.indexCount && topology == other.topology }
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
            if (a.drawnHoles == nil) != (b.drawnHoles == nil) { return a.drawnHoles == nil }
            if a.culling != b.culling { return a.culling.rawValue < b.culling.rawValue }
            let (x, y) = (UInt(bitPattern: ObjectIdentifier(a.mesh)), UInt(bitPattern: ObjectIdentifier(b.mesh)))
            if x != y { return x < y }
            if a.part.indexOffset != b.part.indexOffset { return a.part.indexOffset < b.part.indexOffset }
            if let holes = a.drawnHoles?.hash, let others = b.drawnHoles?.hash, holes != others { return holes < others }
            return a.placement < b.placement
        }
        lights[lamp.light].shadow = shadows.count
        shadows.append(Shadow(
            projection: projection, offset: lamp.shadow.depthBias * width / Float(Self.shadowCover), casters: casters,
            batches: Self.batches(of: casters.count) { casters[$0].isAlike(casters[$1]) }
        ))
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
