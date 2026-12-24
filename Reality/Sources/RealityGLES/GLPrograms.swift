#if SPRITEKIT_SHIM
import CRealityGL
import RealityKitShim

struct RealityGLError: Error, CustomStringConvertible {
    let description: String
    init(_ description: String) { self.description = description }
}

/// A linked program and where its uniforms are.
final class GLProgram {
    let object = GLObject(.program)
    private var places: [String: GLint] = [:]
    /// The textures it reads, for a surface's, and those its geometry modifier
    /// does.
    private(set) var slots: [TextureSlot] = []
    private(set) var modifierSlots: [TextureSlot] = []

    init(vertex: String, fragment: String) throws {
        for (type, source) in [(GL_VERTEX_SHADER, vertex), (GL_FRAGMENT_SHADER, fragment)] {
            let shader = glCreateShader(gl(type))
            defer { glDeleteShader(shader) }
            source.withCString { text in
                var text: UnsafePointer<GLchar>? = text
                glShaderSource(shader, 1, &text, nil)
            }
            glCompileShader(shader)
            var compiled: GLint = 0
            glGetShaderiv(shader, gl(GL_COMPILE_STATUS), &compiled)
            guard compiled != 0 else { throw RealityGLError("a shader doesn't compile: \(Self.log { glGetShaderInfoLog(shader, $0, $1, $2) })") }
            glAttachShader(object.name, shader)
        }
        glLinkProgram(object.name)
        var linked: GLint = 0
        glGetProgramiv(object.name, gl(GL_LINK_STATUS), &linked)
        guard linked != 0 else { throw RealityGLError("a program doesn't link: \(Self.log { glGetProgramInfoLog(object.name, $0, $1, $2) })") }
        for (block, binding) in [("Frame", Shaders.frameBinding), ("Draw", Shaders.drawBinding), ("Local", Shaders.localBinding), ("Nearby", Shaders.nearbyBinding)] {
            let index = glGetUniformBlockIndex(object.name, block)
            if index != GLuint.max { glUniformBlockBinding(object.name, index, binding) }
        }
        glUseProgram(object.name)
        for (sampler, unit) in [("u_shine", Shaders.shineUnit), ("u_tone", Shaders.toneUnit), ("u_layer", Shaders.layerUnit), ("u_shadows", Shaders.shadowUnit), ("u_joints", Shaders.jointUnit), ("u_from", Shaders.layerUnit)] + Shaders.skyUnits {
            let place = glGetUniformLocation(object.name, sampler)
            if place >= 0 { glUniform1i(place, unit) }
        }
        for slot in TextureSlot.allCases {
            let place = glGetUniformLocation(object.name, "textures_\(slot.name)"), modifiers = glGetUniformLocation(object.name, "port_texture_\(slot.name)")
            if place >= 0 {
                glUniform1i(place, Shaders.unit(of: slot))
                slots.append(slot)
            }
            if modifiers >= 0 {
                glUniform1i(modifiers, Shaders.modifierUnit(of: slot))
                modifierSlots.append(slot)
            }
        }
    }

    func place(of uniform: String) -> GLint {
        if let place = places[uniform] { return place }
        let place = glGetUniformLocation(object.name, uniform)
        places[uniform] = place
        return place
    }

    /// How a geometry modifier counts what is drawn next, if it does.
    func count(_ counts: SIMD2<Int32>, areCopies: Bool) {
        let at = place(of: "u_counts")
        if at >= 0 { glUniform3i(at, counts.x, counts.y, areCopies ? 1 : 0) }
    }

    /// Who looks at what is drawn next, for a shader that asks.
    func look(from view: float4x4, _ projection: float4x4) {
        func set(_ name: String, _ matrix: () -> float4x4) {
            let at = place(of: name)
            guard at >= 0 else { return }
            var matrix = matrix()
            withUnsafeBytes(of: &matrix) { glUniformMatrix4fv(at, 1, 0, $0.bindMemory(to: GLfloat.self).baseAddress) }
        }
        set("u_lightView") { view }
        set("u_lightProjection") { projection }
        set("u_lightUnprojection") { projection.inverse }
        let at = place(of: "u_lightPlace")
        guard at >= 0 else { return }
        let from = view.inverse.columns.3
        glUniform3f(at, from.x, from.y, from.z)
    }

    private static func log(_ read: (GLsizei, UnsafeMutablePointer<GLsizei>, UnsafeMutablePointer<GLchar>) -> Void) -> String {
        var length: GLsizei = 0
        var text = [GLchar](repeating: 0, count: 4096)
        read(GLsizei(text.count), &length, &text)
        return String(decoding: text.prefix(Int(max(0, length))).map { UInt8(bitPattern: $0) }, as: UTF8.self)
    }
}

/// The programs the port draws with, each built when it is first wanted.
final class GLPrograms {
    enum Kind: Hashable {
        case lit(Shaders.Lights, Shaders.Way)
        case unlit(isToneMapped: Bool, Shaders.Way)
        /// One with textures, or a shader of the game's own.
        case surface(SurfaceLook)
        case composite(isToneMapped: Bool)
        /// From a picture to the screen.
        case present
        /// The same by the game's own function.
        case post(SurfaceFunction)
        /// How far from a light things are.
        case shadow(Shaders.Way)
        /// How far from the eye they are.
        case depth(Shaders.Way)
        /// A face of an environment, and one blurred.
        case skySource(isSheet: Bool)
        case skyBlur
        case skyFall
    }

    private var built: [Kind: GLProgram] = [:]

    func program(_ kind: Kind) throws -> GLProgram {
        if let program = built[kind], !program.object.isLost { return program }
        let program = switch kind {
        case let .lit(lights, way): try GLProgram(vertex: Shaders.vertex(way), fragment: Shaders.litFragment(lights))
        case let .unlit(isToneMapped, way): try GLProgram(vertex: Shaders.vertex(way), fragment: Shaders.unlitFragment(isToneMapped: isToneMapped))
        case let .surface(look): try surface(look)
        case let .composite(isToneMapped): try GLProgram(vertex: Shaders.coverVertex, fragment: Shaders.composite(isToneMapped: isToneMapped))
        case .present: try GLProgram(vertex: Shaders.presentVertex, fragment: Shaders.present)
        case let .post(function): try post(function)
        case let .shadow(way): try GLProgram(vertex: Shaders.shadowVertex(way), fragment: Shaders.shadowFragment)
        case let .depth(way): try GLProgram(vertex: Shaders.depthVertex(way), fragment: Shaders.shadowFragment)
        case let .skySource(isSheet): try GLProgram(vertex: Shaders.coverVertex, fragment: Shaders.skySource(isSheet: isSheet))
        case .skyBlur: try GLProgram(vertex: Shaders.coverVertex, fragment: Shaders.skyBlur)
        case .skyFall: try GLProgram(vertex: Shaders.coverVertex, fragment: Shaders.skyFall)
        }
        built[kind] = program
        return program
    }

    private func post(_ function: SurfaceFunction) throws -> GLProgram {
        do {
            return try GLProgram(vertex: Shaders.presentVertex, fragment: Shaders.post(function))
        } catch {
            print("Shaders: \(function.name): \(error)")
            return try program(.present)
        }
    }

    /// One of the game's own that doesn't compile, as only one phone's driver
    /// may find, says so once and is drawn as if it had no material: the rest
    /// of the picture is as it was.
    private func surface(_ look: SurfaceLook) throws -> GLProgram {
        do {
            return try GLProgram(vertex: Shaders.surfaceVertex(look), fragment: look.isWhole ? Shaders.shadowFragment : Shaders.surfaceFragment(look))
        } catch {
            guard look.isOwn else { throw error }
            print("Shaders: \([look.function, look.modifier].compactMap { $0?.name }.joined(separator: " with ")): \(error)")
            return look.isCaster ? try program(.shadow(look.way.placesOnly)) : try GLProgram(vertex: Shaders.vertex(look.way), fragment: Shaders.missingFragment(isBlended: look.isBlended))
        }
    }
}
#endif
