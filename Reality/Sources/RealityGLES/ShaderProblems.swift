#if SPRITEKIT_SHIM
import RealityKitShim

/// For `Reality/Scripts/shaders.sh`, which finds what is wrong with a game's
/// shaders before a player does.
extension SurfaceFunction {
    package enum Use: String {
        case surface = "surface shader"
        case post = "post effect"
        case geometry = "geometry modifier"
    }

    /// What it is, by what it calls of the port's: `wanted` if that can be, as
    /// where it calls nothing that tells a surface shader from a modifier.
    package func use(as wanted: Use) -> Use {
        let called = words.subtracting(ownNames)
        if !called.isDisjoint(with: ["post_picture", "post_uv", "post_value", "post_set_color"]) { return .post }
        if !called.isDisjoint(with: Shaders.modifierWords) { return .geometry }
        let isSurface = called.contains { $0.hasPrefix("surface_") } || !called.isDisjoint(with: ["geometry_view_direction", "geometry_tangent", "geometry_screen_position", "uniforms_world_to_view", "discard_fragment", "discard"])
        return !isSurface && wanted == .geometry ? .geometry : .surface
    }

    /// What this GPU's compiler says against it, in each of the kinds of
    /// program it can be built into. Nil if nothing. In the current context.
    @MainActor package func problem(as use: Use) -> String? {
        do {
            if use == .post {
                _ = try GLProgram(vertex: Shaders.presentVertex, fragment: Shaders.post(self))
                return nil
            }
            let ways = [Shaders.Way(isInstanced: false), .init(isInstanced: true), .init(isInstanced: false, joints: 4), .init(isInstanced: true, joints: 8, lacks: [.normals, .frame, .coordinates])]
            let lights = Shaders.Lights(haveShadows: true, areLocal: true, skies: 2)
            for way in ways {
                var looks = [SurfaceLook(self, use, .lit, .init(), way), .init(self, use, .lit, lights, way), .init(self, use, .unlit, .init(), way)]
                if use == .surface { looks += [.init(self, use, .lit, lights, way, isBlended: true), .init(self, use, .unlit, .init(), way, isBlended: true)] }
                if discards || use == .geometry { looks.append(.init(self, use, .lit, .init(), way, isCaster: true)) }
                for look in looks { _ = try GLProgram(vertex: Shaders.surfaceVertex(look), fragment: Shaders.surfaceFragment(look)) }
            }
            return nil
        } catch { return "\(error)" }
    }
}

nonisolated extension SurfaceLook {
    fileprivate init(_ function: SurfaceFunction, _ use: SurfaceFunction.Use, _ shading: SurfaceDescription.Shading, _ lights: Shaders.Lights, _ way: Shaders.Way, isBlended: Bool = false, isCaster: Bool = false) {
        self.way = way
        self.shading = shading
        if use == .geometry { modifier = function } else { self.function = function }
        self.lights = lights
        self.isBlended = isBlended
        self.isCaster = isCaster
        isFaded = isBlended
        letsBackgroundThrough = isBlended
    }
}
#endif
