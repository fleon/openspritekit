#if SPRITEKIT_SHIM
import CRealityGL
import RealityKitShim
import SpriteKitShim

/// A game's texture on the GPU, a level sent again when it changes.
final class GLImage {
    let object = GLObject(.texture)
    private let target: GLenum
    private var versions: [UInt64]
    private let isDecoded: Bool

    /// The two there may be of one texture: as it is, and with plain bytes
    /// taken for sRGB, which GL decides for a texture and not where it is
    /// read.
    private final class Pair {
        var plain: GLImage?
        var decoded: GLImage?
    }

    /// With its texels as they now are.
    static func current(_ resource: TextureResource, for slot: TextureSlot) -> GLImage { current(resource.storage, isColor: slot.isColor && resource.isDecoded) }

    static func current(_ texture: TextureStorage, isColor: Bool = false) -> GLImage {
        let pair = texture.backing as? Pair ?? Pair()
        texture.backing = pair
        let isDecoded = isColor && !texture.format.isHalf && !texture.format.isEncoded
        let held = isDecoded ? pair.decoded : pair.plain
        let image = held.flatMap { $0.object.isLost ? nil : $0 } ?? GLImage(texture, isDecoded: isDecoded)
        if isDecoded { pair.decoded = image } else { pair.plain = image }
        image.send(texture)
        return image
    }

    private init(_ texture: TextureStorage, isDecoded: Bool) {
        var largest: GLint = 0
        glGetIntegerv(gl(texture.faces == 1 ? GL_MAX_TEXTURE_SIZE : GL_MAX_CUBE_MAP_TEXTURE_SIZE), &largest)
        self.isDecoded = isDecoded
        target = gl(texture.faces == 1 ? GL_TEXTURE_2D : GL_TEXTURE_CUBE_MAP)
        versions = [UInt64](repeating: 0, count: texture.mipmapLevelCount * texture.faces)
        glBindTexture(target, object.name)
        if max(texture.width, texture.height) > largest { print("RealityKit: a texture of \(texture.width) × \(texture.height) is black, for this GPU takes none over \(largest)") }
        glTexStorage2D(target, GLsizei(texture.mipmapLevelCount), gl(shape(of: texture).storage), GLsizei(texture.width), GLsizei(texture.height))
        // A flat one is read as its material says.
        if texture.faces > 1 { object.readSmoothly(target, hasLevels: texture.mipmapLevelCount > 1) }
    }

    private func send(_ texture: TextureStorage) {
        let levels = texture.levels
        guard zip(levels, versions).contains(where: { $0.version != $1 }) else { return }
        let shape = shape(of: texture)
        glBindTexture(target, object.name)
        glPixelStorei(gl(GL_UNPACK_ALIGNMENT), 1)
        for (index, level) in levels.enumerated() where level.version != versions[index] {
            versions[index] = level.version
            glTexSubImage2D(
                texture.faces == 1 ? target : gl(GL_TEXTURE_CUBE_MAP_POSITIVE_X) + GLenum(index / texture.mipmapLevelCount), GLint(index % texture.mipmapLevelCount), 0, 0, GLsizei(level.width), GLsizei(level.height), gl(shape.channels),
                gl(texture.format.isHalf || shape.isLinear ? GL_HALF_FLOAT : GL_UNSIGNED_BYTE),
                shape.isLinear ? texture.decoded(level) : shape.isExpanded ? texture.expanded(level) : level.bytes
            )
        }
        glPixelStorei(gl(GL_UNPACK_ALIGNMENT), 4)
    }

    /// WebGL has no swizzles and GLES no blue-first bytes or sRGB ones of
    /// fewer than three channels: all these go as four. sRGB ones whose alpha
    /// changes places go decoded, as half floats.
    private func shape(of texture: TextureStorage) -> (storage: Int32, channels: Int32, isExpanded: Bool, isLinear: Bool) {
        let format = texture.format, isEncoded = format.isEncoded || isDecoded
        if isEncoded, texture.mixesAlpha { return (GL_RGBA16F, GL_RGBA, true, true) }
        let isExpanded = texture.swizzle != nil || format.isBlueFirst || (isEncoded && format.channels < 4)
        switch (isExpanded ? 4 : format.channels, format.isHalf) {
        case (1, false): return (GL_R8, GL_RED, false, false)
        case (2, false): return (GL_RG8, GL_RG, false, false)
        case (_, false): return (isEncoded ? GL_SRGB8_ALPHA8 : GL_RGBA8, GL_RGBA, isExpanded, false)
        case (1, true): return (GL_R16F, GL_RED, false, false)
        case (2, true): return (GL_RG16F, GL_RG, false, false)
        case (_, true): return (GL_RGBA16F, GL_RGBA, isExpanded, false)
        }
    }
}

/// The textures of what is drawn, sent ahead of it and bound for each.
final class GLSurfaceTextures {
    private var samplers: [SamplerSettings: GLObject] = [:]
    /// What a slot with no texture reads: white, but black where a shader
    /// would add it and flat where it leans on it.
    private var fallbacks: [TextureSlot: GLObject] = [:]
    private var bound: (textures: SurfaceTextures?, program: GLProgram)?

    func contextLost() { (samplers, fallbacks, bound) = ([:], [:], nil) }

    /// Sends what changed. Before any pass, which it would interrupt.
    func send(_ frame: RealityFrame) {
        glActiveTexture(gl(GL_TEXTURE0))
        var last: SurfaceTextures?, sent = Set<ObjectIdentifier>()
        func send(_ surface: SurfaceDescription?) {
            guard let surface, let textures = surface.textures, textures !== last else { return }
            last = textures
            guard sent.insert(ObjectIdentifier(textures)).inserted else { return }
            // Only an environment's light asks how much of it gets there.
            let hasOcclusion = !frame.skies.isEmpty || surface.isOwn
            for entry in textures.entries where entry.texture.resource.isFlat && (hasOcclusion || entry.slot != .ambientOcclusion) { _ = GLImage.current(entry.texture.resource, for: entry.slot) }
        }
        for batch in frame.batches { send(frame.draws[batch.lowerBound].surface) }
        for shadow in frame.shadows { for batch in shadow.batches { send(shadow.casters[batch.lowerBound].surface) } }
        bound = nil
    }

    /// For what is drawn next, with `program`.
    func bind(_ surface: SurfaceDescription, for program: GLProgram, _ abilities: GLAbilities) {
        if let bound, bound.program === program, bound.textures === surface.textures { return }
        bound = (surface.textures, program)
        func bind(_ slot: TextureSlot, to unit: Int32, readBy function: SurfaceFunction?) {
            let entry = surface.textures?.entries.first { $0.slot == slot && $0.texture.resource.isFlat }
            glActiveTexture(gl(GL_TEXTURE0 + unit))
            let texture = entry.map { GLImage.current($0.texture.resource, for: slot).object } ?? fallback(slot)
            glBindTexture(gl(GL_TEXTURE_2D), texture.name)
            // The game's own shader says how, and otherwise the material does.
            let settings = function.map { $0.samplers[slot] ?? .unnamed } ?? entry?.texture.settings ?? .unnamed
            glBindSampler(GLuint(unit), sampler(settings, abilities).name)
        }
        for slot in program.slots { bind(slot, to: Shaders.unit(of: slot), readBy: surface.function) }
        for slot in program.modifierSlots { bind(slot, to: Shaders.modifierUnit(of: slot), readBy: surface.modifier) }
    }

    /// A sampler goes with its unit, whoever binds a texture there next.
    func unbind() {
        bound = nil
        for slot in TextureSlot.allCases {
            glBindSampler(GLuint(Shaders.unit(of: slot)), 0)
            glBindSampler(GLuint(Shaders.modifierUnit(of: slot)), 0)
        }
    }

    private func sampler(_ settings: SamplerSettings, _ abilities: GLAbilities) -> GLObject {
        if let sampler = samplers[settings], !sampler.isLost { return sampler }
        let sampler = GLObject(.sampler)
        samplers[settings] = sampler
        func set(_ name: Int32, _ value: Int32) { glSamplerParameteri(sampler.name, gl(name), value) }
        let isLinear = settings.minFilter == .linear
        let minFilter = switch settings.mipFilter {
        case .notMipmapped: isLinear ? GL_LINEAR : GL_NEAREST
        case .nearest: isLinear ? GL_LINEAR_MIPMAP_NEAREST : GL_NEAREST_MIPMAP_NEAREST
        case .linear: isLinear ? GL_LINEAR_MIPMAP_LINEAR : GL_NEAREST_MIPMAP_LINEAR
        }
        set(GL_TEXTURE_MIN_FILTER, minFilter)
        set(GL_TEXTURE_MAG_FILTER, settings.magFilter == .linear ? GL_LINEAR : GL_NEAREST)
        for (name, mode) in [(GL_TEXTURE_WRAP_S, settings.sAddressMode), (GL_TEXTURE_WRAP_T, settings.tAddressMode)] {
            let wrap = switch mode { case .clampToEdge: GL_CLAMP_TO_EDGE; case .repeat: GL_REPEAT; case .mirrorRepeat: GL_MIRRORED_REPEAT }
            set(name, wrap)
        }
        // 0x84FE is EXT_texture_filter_anisotropic's, which gl3.h lacks.
        if settings.maxAnisotropy > 1, abilities.anisotropy > 1 { glSamplerParameterf(sampler.name, 0x84FE, min(Float(settings.maxAnisotropy), abilities.anisotropy)) }
        return sampler
    }

    private func fallback(_ slot: TextureSlot) -> GLObject {
        if let texture = fallbacks[slot], !texture.isLost { return texture }
        let texture = GLObject(.texture)
        fallbacks[slot] = texture
        let texel: [UInt8] = switch slot {
        case .normal: [127, 127, 255, 255]
        case .emissiveColor, .custom: [0, 0, 0, 255]
        default: [255, 255, 255, 255]
        }
        glBindTexture(gl(GL_TEXTURE_2D), texture.name)
        glTexStorage2D(gl(GL_TEXTURE_2D), 1, gl(GL_RGBA8), 1, 1)
        glTexSubImage2D(gl(GL_TEXTURE_2D), 0, 0, 0, 1, 1, gl(GL_RGBA), gl(GL_UNSIGNED_BYTE), texel)
        return texture
    }
}
#endif
