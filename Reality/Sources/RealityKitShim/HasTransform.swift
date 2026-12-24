#if SPRITEKIT_SHIM
import SpriteKitShim

// Where an entity is, against its parent, another entity, or the world (a nil
// reference). Moving against another entity writes what Apple's does: a whole
// matrix taken apart into a scale, a turn and a move, so a skew that three
// can't express is lost in the same way.

@preconcurrency @MainActor public protocol HasTransform: Entity {}

extension HasTransform {
    public var transform: Transform {
        get { localTransform ?? .identity }
        set {
            if player?.place(newValue) != true { localTransform = newValue }
        }
    }

    public var scale: SIMD3<Float> {
        get { transform.scale }
        set { transform.scale = newValue }
    }

    public var position: SIMD3<Float> {
        get { transform.translation }
        set { transform.translation = newValue }
    }

    public var orientation: simd_quatf {
        get { transform.rotation }
        set { transform.rotation = newValue }
    }

    public func transformMatrix(relativeTo referenceEntity: Entity?) -> float4x4 {
        if referenceEntity === self { return .identity }
        if referenceEntity === parentEntity, referenceEntity != nil { return transform.matrix }
        guard let referenceEntity else { return worldMatrix }
        return referenceEntity.worldMatrix.inverse * worldMatrix
    }

    public func setTransformMatrix(_ transform: float4x4, relativeTo referenceEntity: Entity?) {
        self.transform = Transform(matrix: fromReference(referenceEntity) * transform)
    }

    public func scale(relativeTo referenceEntity: Entity?) -> SIMD3<Float> {
        Transform(matrix: transformMatrix(relativeTo: referenceEntity)).scale
    }

    public func setScale(_ scale: SIMD3<Float>, relativeTo referenceEntity: Entity?) {
        // Axis by axis, whatever its turn: Apple's, too, is only what was
        // asked for if neither is stretched unevenly.
        self.scale = Transform(matrix: fromReference(referenceEntity)).scale * scale
    }

    public func position(relativeTo referenceEntity: Entity?) -> SIMD3<Float> {
        transformMatrix(relativeTo: referenceEntity).columns.3.xyz
    }

    public func setPosition(_ position: SIMD3<Float>, relativeTo referenceEntity: Entity?) {
        self.position = fromReference(referenceEntity).transform(point: position)
    }

    public func orientation(relativeTo referenceEntity: Entity?) -> simd_quatf {
        Transform(matrix: transformMatrix(relativeTo: referenceEntity)).rotation
    }

    public func setOrientation(_ orientation: simd_quatf, relativeTo referenceEntity: Entity?) {
        self.orientation = Transform(matrix: fromReference(referenceEntity) * float4x4(orientation)).rotation
    }

    // MARK: Converting

    public func convert(position: SIMD3<Float>, from referenceEntity: Entity?) -> SIMD3<Float> {
        toSelf(from: referenceEntity).transform(point: position)
    }

    public func convert(position: SIMD3<Float>, to referenceEntity: Entity?) -> SIMD3<Float> {
        transformMatrix(relativeTo: referenceEntity).transform(point: position)
    }

    public func convert(direction: SIMD3<Float>, from referenceEntity: Entity?) -> SIMD3<Float> {
        toSelf(from: referenceEntity).transform(direction: direction)
    }

    public func convert(direction: SIMD3<Float>, to referenceEntity: Entity?) -> SIMD3<Float> {
        transformMatrix(relativeTo: referenceEntity).transform(direction: direction)
    }

    /// Not normalized, as Apple's isn't.
    public func convert(normal: SIMD3<Float>, from referenceEntity: Entity?) -> SIMD3<Float> {
        toSelf(from: referenceEntity).normalMatrix * normal
    }

    public func convert(normal: SIMD3<Float>, to referenceEntity: Entity?) -> SIMD3<Float> {
        transformMatrix(relativeTo: referenceEntity).normalMatrix * normal
    }

    public func convert(transform: Transform, from referenceEntity: Entity?) -> Transform {
        Transform(matrix: toSelf(from: referenceEntity) * transform.matrix)
    }

    public func convert(transform: Transform, to referenceEntity: Entity?) -> Transform {
        Transform(matrix: transformMatrix(relativeTo: referenceEntity) * transform.matrix)
    }

    // MARK: Facing

    public func look(at target: SIMD3<Float>, from position: SIMD3<Float>, upVector: SIMD3<Float> = SIMD3<Float>(0, 1, 0), relativeTo referenceEntity: Entity?) {
        look(at: target, from: position, upVector: upVector, relativeTo: referenceEntity, forward: .negativeZ)
    }

    /// Puts it at `position` with `forward` towards `target`, keeping its
    /// scale. All three vectors are taken into the parent's space first and
    /// the facing worked out there, so under a parent scaled unevenly it
    /// isn't quite the facing asked for; Apple's comes out the same way.
    public func look(at target: SIMD3<Float>, from position: SIMD3<Float>, upVector: SIMD3<Float> = SIMD3<Float>(0, 1, 0), relativeTo referenceEntity: Entity?, forward: Entity.ForwardDirection = .negativeZ) {
        let local = fromReference(referenceEntity)
        let place = local.transform(point: position)
        let away = place - local.transform(point: target)
        // At once: one that is told to move only takes what it was last given.
        var transform = transform
        defer { self.transform = transform }
        transform.translation = place
        guard let z = direction(forward == .negativeZ ? away : -away) else { return }
        // An up along the line of sight says nothing about the roll: the
        // entity's own up stands in, then its back.
        let turn = simd_float3x3(transform.rotation).columns
        for up in [local.transform(direction: upVector), turn.1, turn.2] {
            guard let up = direction(up), let x = direction(cross(up, z), longerThan: 1e-5) else { continue }
            transform.rotation = simd_quatf(simd_float3x3(x, cross(z, x), z))
            return
        }
    }

    public func move(to transform: Transform, relativeTo referenceEntity: Entity?) {
        move(to: transform.matrix, relativeTo: referenceEntity)
    }

    public func move(to transform: float4x4, relativeTo referenceEntity: Entity?) {
        setTransformMatrix(transform, relativeTo: referenceEntity)
    }

    // MARK: Bounds

    /// The box round every mesh in it (and under it), each mesh's own box
    /// turned into the reference's space.
    public func visualBounds(recursive: Bool = true, relativeTo referenceEntity: Entity?, excludeInactive: Bool = false) -> BoundingBox {
        var bounds = BoundingBox.empty
        addVisualBounds(to: &bounds, at: transformMatrix(relativeTo: referenceEntity), recursive: recursive, excludeInactive: excludeInactive)
        return bounds
    }

    fileprivate func addVisualBounds(to bounds: inout BoundingBox, at matrix: float4x4, recursive: Bool, excludeInactive: Bool) {
        if excludeInactive, !isActive { return }
        if let model = modelComponent {
            if let instances = components[MeshInstancesComponent.self] {
                for (index, part) in model.mesh.storage.parts.enumerated() {
                    if let placed = instances[partIndex: model.mesh.storage.detail(of: index)?.index ?? index] { bounds.formUnion(placed.bounds(of: part.bounds).transformed(by: matrix)) }
                }
            } else {
                bounds.formUnion(model.mesh.bounds.transformed(by: matrix))
            }
        }
        guard recursive else { return }
        for child in childEntities {
            child.addVisualBounds(to: &bounds, at: matrix * child.transform.matrix, recursive: true, excludeInactive: excludeInactive)
        }
    }

    // MARK: Between spaces

    /// Its place in the world: every parent's transform, outermost first.
    var worldMatrix: float4x4 {
        var matrix = transform.matrix
        var above = parentEntity
        while let each = above {
            matrix = each.transform.matrix * matrix
            above = each.parentEntity
        }
        return matrix
    }

    /// Takes the reference's space (the world, if nil) into this entity's
    /// parent's.
    func fromReference(_ referenceEntity: Entity?) -> float4x4 {
        guard let parent = parentEntity else { return referenceEntity?.worldMatrix ?? .identity }
        if parent === referenceEntity { return .identity }
        let toParent = parent.worldMatrix.inverse
        guard let referenceEntity else { return toParent }
        return toParent * referenceEntity.worldMatrix
    }

    private func toSelf(from referenceEntity: Entity?) -> float4x4 {
        let toSelf = worldMatrix.inverse
        guard let referenceEntity else { return toSelf }
        return referenceEntity === self ? .identity : toSelf * referenceEntity.worldMatrix
    }
}
#endif
