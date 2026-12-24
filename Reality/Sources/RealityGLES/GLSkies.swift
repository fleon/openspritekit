#if SPRITEKIT_SHIM
import CRealityGL
import RealityKitShim
import SpriteKitShim

/// An environment on the GPU: what a mirror shows, a level for each step of
/// roughness, and the light that falls on a surface each way. Black if there is
/// none.
private final class GLSky {
    let specular: GLObject?
    let diffuse: GLObject?
    let levels: Int

    init(specular: GLObject?, diffuse: GLObject?, levels: Int) { (self.specular, self.diffuse, self.levels) = (specular, diffuse, levels) }
}

/// The environments of what is drawn, made ahead of it and bound for each.
final class GLSkies {
    private var table: GLObject?
    /// An environment is made in here.
    private var framebuffer: GLObject?
    private var bound: (sky: Int, program: GLProgram)?

    func contextLost() { (table, framebuffer, bound) = (nil, nil, nil) }

    /// What it takes to make what isn't there yet.
    func programs(for frame: RealityFrame) -> [GLPrograms.Kind] {
        var kinds: [GLPrograms.Kind] = []
        for sky in frame.skies {
            for resource in [sky.first, sky.second].compactMap({ $0 }) where held(resource)?.specular?.isLost ?? true {
                switch resource.source {
                case .sheet: kinds += [.skySource(isSheet: true), .skyBlur, .skyFall]
                case .cube: kinds += [.skySource(isSheet: false), .skyBlur, .skyFall]
                case .filtered: break
                }
            }
        }
        return kinds
    }

    /// Makes what isn't there yet. Before any pass, which it would interrupt.
    func send(_ frame: RealityFrame, _ programs: GLPrograms, _ abilities: GLAbilities, emptyArray: GLObject?) throws {
        bound = nil
        if table?.isLost ?? true { table = .table(LightTables.sky.map { Float($0) / 1000 }, width: LightTables.skyCosines, height: LightTables.roughnesses, channels: 4) }
        for sky in frame.skies { for resource in [sky.first, sky.second].compactMap({ $0 }) { _ = try current(resource, programs, abilities, emptyArray) } }
    }

    /// For what is drawn next, with `program`.
    func bind(_ index: Int, of frame: RealityFrame, for program: GLProgram) {
        if let bound, bound.sky == index, bound.program === program { return }
        let isThere = bound?.sky == index
        bound = (index, program)
        let sky = frame.skies[index], skies = [sky.first, sky.second].compactMap { $0 }.map { held($0) }
        if !isThere {
            for (number, held) in skies.enumerated() {
                bind(held?.specular, gl(GL_TEXTURE_CUBE_MAP), to: number * 2)
                bind(held?.diffuse, gl(GL_TEXTURE_CUBE_MAP), to: number * 2 + 1)
            }
            bind(table, gl(GL_TEXTURE_2D), to: 4)
        }
        func last(_ number: Int) -> Float { skies.indices.contains(number) ? Float((skies[number]?.levels ?? 1) - 1) : 0 }
        glUniform4f(program.place(of: "u_skyParts"), sky.strengths.x, last(0), sky.strengths.y, last(1))
        var turn = [sky.turn.columns.0, sky.turn.columns.1, sky.turn.columns.2].flatMap { [$0.x, $0.y, $0.z] }
        glUniformMatrix3fv(program.place(of: "u_skyTurn"), 1, 0, &turn)
    }

    private func bind(_ texture: GLObject?, _ target: GLenum, to number: Int) {
        let unit = Shaders.skyUnits[number].unit
        glActiveTexture(gl(GL_TEXTURE0 + unit))
        glBindTexture(target, texture?.name ?? 0)
        glBindSampler(GLuint(unit), 0)
    }

    private func held(_ resource: EnvironmentResource) -> GLSky? { resource.backing as? GLSky }

    private func current(_ resource: EnvironmentResource, _ programs: GLPrograms, _ abilities: GLAbilities, _ emptyArray: GLObject?) throws -> GLSky {
        // The game may change its own at any time.
        if case let .filtered(specular, diffuse) = resource.source {
            // Either may be flat by now.
            func cube(_ texture: TextureResource) -> GLObject? { texture.isFlat ? nil : GLImage.current(texture.storage).object }
            let sky = GLSky(specular: cube(specular), diffuse: cube(diffuse), levels: specular.mipmapLevelCount)
            resource.backing = sky
            return sky
        }
        if let sky = held(resource), let specular = sky.specular, !specular.isLost { return sky }
        for state in [GL_DEPTH_TEST, GL_STENCIL_TEST, GL_CULL_FACE, GL_BLEND, GL_SCISSOR_TEST] { glDisable(gl(state)) }
        glColorMask(1, 1, 1, 1)
        glBindVertexArray(emptyArray?.name ?? 0)
        let framebuffer = framebuffer.flatMap { $0.isLost ? nil : $0 } ?? GLObject(.framebuffer)
        self.framebuffer = framebuffer
        glBindFramebuffer(gl(GL_FRAMEBUFFER), framebuffer.name)
        glActiveTexture(gl(GL_TEXTURE0 + Shaders.layerUnit))
        glBindSampler(GLuint(Shaders.layerUnit), 0)
        var most: GLint = 0
        glGetIntegerv(gl(GL_MAX_CUBE_MAP_TEXTURE_SIZE), &most)
        // Light over 1 is lost where nothing draws half floats.
        let pixels = abilities.floatTargets ? GLPixels.float : .encodedBytes

        let first: (object: GLObject, target: GLenum, size: Int, isSheet: Bool)
        switch resource.source {
        case let .sheet(image):
            // As sharp as it is, or a little less.
            first = (Self.sheet(image), gl(GL_TEXTURE_2D), 1 << (Int.bitWidth - 1 - max(1, image.width / 4).leadingZeroBitCount), true)
        case let .cube(storage): first = (GLImage.current(storage).object, gl(GL_TEXTURE_CUBE_MAP), storage.width, false)
        case .filtered: fatalError("made already")
        }
        let size = min(first.size, Int(most)), dimension = min(max(1, resource.dimension ?? size), size)
        func levels(_ size: Int) -> Int { Int.bitWidth - size.leadingZeroBitCount }
        func cube(_ size: Int, levels: Int) -> GLObject {
            let object = GLObject(.texture)
            glBindTexture(gl(GL_TEXTURE_CUBE_MAP), object.name)
            glTexStorage2D(gl(GL_TEXTURE_CUBE_MAP), GLsizei(levels), gl(pixels.storage), GLsizei(size), GLsizei(size))
            object.readSmoothly(gl(GL_TEXTURE_CUBE_MAP), hasLevels: levels > 1)
            return object
        }
        func draw(_ program: GLProgram, into object: GLObject, size: Int, level: Int = 0) throws {
            glViewport(0, 0, GLsizei(size), GLsizei(size))
            glUniform1f(program.place(of: "u_size"), Float(size))
            for (face, axes) in Self.faces.enumerated() {
                glFramebufferTexture2D(gl(GL_FRAMEBUFFER), gl(GL_COLOR_ATTACHMENT0), gl(GL_TEXTURE_CUBE_MAP_POSITIVE_X) + GLenum(face), object.name, GLint(level))
                let status = glCheckFramebufferStatus(gl(GL_FRAMEBUFFER))
                guard status == gl(GL_FRAMEBUFFER_COMPLETE) else { throw RealityGLError("an environment of \(size) texels isn't complete: 0x\(String(status, radix: 16))") }
                var axes = axes
                glUniformMatrix3fv(program.place(of: "u_face"), 1, 0, &axes)
                glDrawArrays(gl(GL_TRIANGLES), 0, 3)
            }
        }

        let whole = cube(size, levels: levels(size)), start = try programs.program(.skySource(isSheet: first.isSheet))
        glBindTexture(first.target, first.object.name)
        glUseProgram(start.object.name)
        try draw(start, into: whole, size: size)
        glBindTexture(gl(GL_TEXTURE_CUBE_MAP), whole.name)
        glGenerateMipmap(gl(GL_TEXTURE_CUBE_MAP))

        let blur = try programs.program(.skyBlur)
        glUseProgram(blur.object.name)
        func look(_ ways: [SIMD4<Float>]) {
            ways.withUnsafeBytes { glUniform4fv(blur.place(of: "u_ways"), GLsizei(ways.count), $0.bindMemory(to: Float.self).baseAddress) }
            glUniform1i(blur.place(of: "u_count"), GLint(ways.count))
        }
        let count = levels(dimension), specular = cube(dimension, levels: count), diffuse = cube(Self.diffuseSize, levels: 1)
        glBindTexture(gl(GL_TEXTURE_CUBE_MAP), whole.name)
        for level in 0..<count {
            // The sharpest is the picture itself, and has the most texels.
            look(level == 0 ? [SIMD4(0, 0, 1, log2(Float(size) / Float(dimension)))] : Self.shine(roughness: Float(level) / Float(count - 1), min(Shaders.skyWays, 16 << level), of: size))
            try draw(blur, into: specular, size: max(1, dimension >> level), level: level)
        }

        let fall = try programs.program(.skyFall), small = max(0, levels(size / Self.diffuseSize) - 1)
        glUseProgram(fall.object.name)
        var faces = Self.faces.flatMap { $0 }
        glUniformMatrix3fv(fall.place(of: "u_faces"), 6, 0, &faces)
        glUniform1i(fall.place(of: "u_count"), GLint(size >> small))
        glUniform1i(fall.place(of: "u_level"), GLint(small))
        try draw(fall, into: diffuse, size: Self.diffuseSize)
        let sky = GLSky(specular: specular, diffuse: diffuse, levels: count)
        resource.backing = sky
        // The whole of it is only needed once.
        if case let .cube(storage) = resource.source { storage.backing = nil }
        return sky
    }

    /// Falling light changes so little from one way to the next that these
    /// many texels a face give it within a thousandth.
    private static let diffuseSize = 16

    /// How a cube's faces lie, as GL and Metal have them: across, down and out.
    private static let faces: [[Float]] = [
        [0, 0, -1, 0, -1, 0, 1, 0, 0], [0, 0, 1, 0, -1, 0, -1, 0, 0],
        [1, 0, 0, 0, 0, 1, 0, 1, 0], [1, 0, 0, 0, 0, -1, 0, -1, 0],
        [1, 0, 0, 0, -1, 0, 0, 0, 1], [-1, 0, 0, 0, -1, 0, 0, 0, -1],
    ]

    /// The level of a cube of `size` texels whose texels are as large as what
    /// one of so many ways stands for.
    private static func level(_ solidAngle: Float, of size: Int) -> Float { max(0, 0.5 * log2(solidAngle * 6 * Float(size * size) / (4 * .pi)) + 0.5) }

    /// Evenly spread over what a surface this rough reflects, seen from straight
    /// above: GGX's own, each as long as the cosine it counts by.
    static func shine(roughness: Float, _ count: Int, of size: Int) -> [SIMD4<Float>] {
        let a2 = roughness * roughness * roughness * roughness
        return (0..<count).map { i in
            // None of those that would go into the surface.
            let u = (Float(i) + 0.5) / Float(count) / (1 + a2), cosine2 = (1 - u) / (1 + (a2 - 1) * u), turn = 2 * Float.pi * (Float(i) * 0.618034).truncatingRemainder(dividingBy: 1)
            let z = 2 * cosine2 - 1, across = max(0, 1 - z * z).squareRoot(), d = cosine2 * (a2 - 1) + 1
            return SIMD4(SIMD3(across * cos(turn), across * sin(turn), z) * max(z, 1e-3), level(4 * .pi * d * d / (a2 * (1 + a2) * Float(count)), of: size))
        }
    }

    /// The picture as it was given, or halved until this GPU takes it.
    private static func sheet(_ image: RasterImage) -> GLObject {
        var most: GLint = 0
        glGetIntegerv(gl(GL_MAX_TEXTURE_SIZE), &most)
        var (width, height, bytes) = (image.width, image.height, image.pixels)
        while max(width, height) > most { (width, height, bytes) = image.halved(width, height, bytes) }
        let object = GLObject(.texture)
        glBindTexture(gl(GL_TEXTURE_2D), object.name)
        glPixelStorei(gl(GL_UNPACK_ALIGNMENT), 4)
        glTexStorage2D(gl(GL_TEXTURE_2D), 1, gl(GL_SRGB8_ALPHA8), GLsizei(width), GLsizei(height))
        glTexSubImage2D(gl(GL_TEXTURE_2D), 0, 0, 0, GLsizei(width), GLsizei(height), gl(GL_RGBA), gl(GL_UNSIGNED_BYTE), bytes)
        object.readSmoothly(gl(GL_TEXTURE_2D), hasLevels: false)
        // It goes all the way round.
        glTexParameteri(gl(GL_TEXTURE_2D), gl(GL_TEXTURE_WRAP_S), GL_REPEAT)
        return object
    }
}

extension GLObject {
    /// Between a bound texture's texels, and never past its edge.
    func readSmoothly(_ target: GLenum, hasLevels: Bool) {
        for (name, value) in [(GL_TEXTURE_MIN_FILTER, hasLevels ? GL_LINEAR_MIPMAP_LINEAR : GL_LINEAR), (GL_TEXTURE_MAG_FILTER, GL_LINEAR), (GL_TEXTURE_WRAP_S, GL_CLAMP_TO_EDGE), (GL_TEXTURE_WRAP_T, GL_CLAMP_TO_EDGE)] {
            glTexParameteri(target, gl(name), value)
        }
    }

    /// A small table of numbers, read between its entries.
    static func table(_ values: [Float], width: Int, height: Int, channels: Int) -> GLObject {
        let texture = GLObject(.texture)
        glActiveTexture(gl(GL_TEXTURE0))
        glBindTexture(gl(GL_TEXTURE_2D), texture.name)
        glPixelStorei(gl(GL_UNPACK_ALIGNMENT), 4)
        let (storage, format) = switch channels { case 1: (GL_R16F, GL_RED); case 2: (GL_RG16F, GL_RG); default: (GL_RGBA16F, GL_RGBA) }
        glTexImage2D(gl(GL_TEXTURE_2D), 0, storage, GLsizei(width), GLsizei(height), 0, gl(format), gl(GL_FLOAT), values)
        texture.readSmoothly(gl(GL_TEXTURE_2D), hasLevels: false)
        return texture
    }
}
#endif
