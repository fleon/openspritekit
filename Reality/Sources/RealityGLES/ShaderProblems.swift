#if SPRITEKIT_SHIM
import RealityKitShim

/// For `Reality/Scripts/shaders.sh`, which finds what is wrong with a game's
/// shaders before a player does.
extension SurfaceFunction {
    /// Whether it is a post effect rather than a surface, by what it calls of
    /// the port's.
    package var isPostEffect: Bool {
        !words.subtracting(ownNames).isDisjoint(with: ["post_picture", "post_uv", "post_value", "post_set_color"])
    }

    /// What this GPU's compiler says against it, in each of the kinds of
    /// program it can be built into. Nil if nothing. In the current context.
    @MainActor package func problem() -> String? {
        do {
            if isPostEffect {
                _ = try GLProgram(vertex: Shaders.presentVertex, fragment: Shaders.post(self))
                return nil
            }
            let ways = [Shaders.Way(isInstanced: false), .init(isInstanced: true), .init(isInstanced: false, joints: 4), .init(isInstanced: true, joints: 8, lacks: [.normals, .frame, .coordinates])]
            for way in ways {
                let looks = [
                    SurfaceLook(self, .lit, .init(), way), .init(self, .lit, .init(haveShadows: true, areLocal: true), way), .init(self, .unlit, .init(), way),
                    .init(self, .lit, .init(haveShadows: true, areLocal: true), way, isBlended: true), .init(self, .unlit, .init(), way, isBlended: true),
                ] + (discards ? [.init(self, .lit, .init(), way.placesOnly, isCaster: true)] : [])
                for look in looks { _ = try GLProgram(vertex: Shaders.surfaceVertex(look), fragment: Shaders.surfaceFragment(look)) }
            }
            return nil
        } catch { return "\(error)" }
    }
}

nonisolated extension SurfaceLook {
    fileprivate init(_ function: SurfaceFunction, _ shading: SurfaceDescription.Shading, _ lights: Shaders.Lights, _ way: Shaders.Way, isBlended: Bool = false, isCaster: Bool = false) {
        self.way = way
        self.shading = shading
        self.function = function
        self.lights = lights
        self.isBlended = isBlended
        self.isCaster = isCaster
        isFaded = isBlended
        letsBackgroundThrough = isBlended
    }
}
#endif
