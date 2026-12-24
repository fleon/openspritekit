#if SPRITEKIT_SHIM
import CRealityGL
import RealityKitShim
import SpriteKitShim

struct RealityGLError: Error, CustomStringConvertible {
    let description: String
    init(_ description: String) { self.description = description }
}

/// A linked program and where its uniforms are.
final class GLProgram {
    let object: GLObject
    private var places: [String: GLint] = [:]
    /// The textures it reads, for a surface's, and those its geometry modifier
    /// does.
    private(set) var slots: [TextureSlot] = []
    private(set) var modifierSlots: [TextureSlot] = []

    convenience init(vertex: String, fragment: String) throws {
        try self.init(Link(vertex: vertex, fragment: fragment))
    }

    /// One that is being linked in this context, whose end this waits for.
    convenience init(_ link: Link) throws {
        try link.wait()
        self.init(linked: link.object)
    }

    init(linked: GLObject) {
        object = linked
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
}

/// A program on its way: the driver may compile and link it on threads of its
/// own until something about it is asked.
struct Link {
    let object = GLObject(.program)
    private let shaders: [GLuint]

    init(vertex: String, fragment: String) {
        shaders = [(GL_VERTEX_SHADER, vertex), (GL_FRAGMENT_SHADER, fragment)].map { [object] type, source in
            let shader = glCreateShader(gl(type))
            source.withCString { text in
                var text: UnsafePointer<GLchar>? = text
                glShaderSource(shader, 1, &text, nil)
            }
            glCompileShader(shader)
            glAttachShader(object.name, shader)
            return shader
        }
        glLinkProgram(object.name)
    }

    /// Without waiting for it, where the driver can say (`GLAbilities.linksBeside`).
    var isDone: Bool {
        var done: GLint = 0
        // GL_COMPLETION_STATUS_KHR
        glGetProgramiv(object.name, 0x91B1, &done)
        return done != 0
    }

    func wait() throws {
        defer { drop() }
        var linked: GLint = 0
        glGetProgramiv(object.name, gl(GL_LINK_STATUS), &linked)
        guard linked == 0 else { return }
        for shader in shaders {
            var compiled: GLint = 0
            glGetShaderiv(shader, gl(GL_COMPILE_STATUS), &compiled)
            guard compiled != 0 else { throw RealityGLError("a shader doesn't compile: \(Self.log { glGetShaderInfoLog(shader, $0, $1, $2) })") }
        }
        throw RealityGLError("a program doesn't link: \(Self.log { glGetProgramInfoLog(object.name, $0, $1, $2) })")
    }

    /// Its shaders go with the program, once.
    func drop() { shaders.forEach(glDeleteShader) }

    private static func log(_ read: (GLsizei, UnsafeMutablePointer<GLsizei>, UnsafeMutablePointer<GLchar>) -> Void) -> String {
        var length: GLsizei = 0
        var text = [GLchar](repeating: 0, count: 4096)
        read(GLsizei(text.count), &length, &text)
        return String(decoding: text.prefix(Int(max(0, length))).map { UInt8(bitPattern: $0) }, as: UTF8.self)
    }
}

/// The programs the port draws with, each built when it is first wanted: there
/// and then, or beside the frames.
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

        /// For one if this is for several, and the other way round.
        var other: Kind? {
            func turned(_ way: Shaders.Way) -> Shaders.Way {
                var way = way
                way.isInstanced.toggle()
                return way
            }
            switch self {
            case let .lit(lights, way): return .lit(lights, turned(way))
            case let .unlit(isToneMapped, way): return .unlit(isToneMapped: isToneMapped, turned(way))
            case let .shadow(way): return .shadow(turned(way))
            case let .depth(way): return .depth(turned(way))
            case var .surface(look):
                look.way = turned(look.way)
                return .surface(look)
            default: return nil
            }
        }
    }

    /// One that is being built beside the frames, or is still to be.
    private enum Pending {
        case linking(Link)
        /// By the shell, under this name.
        case submitted(String)
        case waiting
    }

    private var built: [Kind: GLProgram] = [:]
    private var pending: [Kind: Pending] = [:]
    /// The port's own that don't build here, not to be tried in each frame.
    private var failed: [Kind: any Error] = [:]
    /// Those pending that no frame waits for.
    private var foreseen: Set<Kind> = []
    /// The last of them to be begun.
    private var ahead: Kind?
    /// To be begun after it.
    private var next: [Kind] = []
    private var shell: (any SKViewBackdropPrograms)?
    private var hasAsked = false
    /// Names are never used twice, whoever's programs they are.
    private static var submitted = 0

    func contextLost() {
        (built, pending, failed) = ([:], [:], [:])
        (foreseen, ahead, next) = ([], nil, [])
        (shell, hasAsked) = (nil, false)
    }

    /// The program, waited for if it isn't there yet.
    func program(_ kind: Kind) throws -> GLProgram {
        if let program = built[kind], !program.object.isLost { return program }
        if let error = failed[kind] { throw error }
        let program = try finished(kind)
        built[kind] = program
        return program
    }

    /// The program if it is there. If not, it is begun beside the frames, and
    /// after it, with `isAlone`, that for several alike sent together, or for
    /// one of them: which it takes is not the game's to know.
    func ready(_ kind: Kind, isAlone: Bool, _ abilities: GLAbilities) throws -> GLProgram? {
        if let program = built[kind], !program.object.isLost { return program }
        if let error = failed[kind] { throw error }
        foreseen.remove(kind)
        if let state = pending[kind] { return isDone(state) ? try program(kind) : nil }
        begin(kind, abilities)
        if isAlone, let other = kind.other { next.append(other) }
        return nil
    }

    private func begin(_ kind: Kind, _ abilities: GLAbilities) {
        if !hasAsked {
            hasAsked = true
            shell = SKView.backdropPrograms?()
        }
        if let shell {
            Self.submitted += 1
            let name = "3D \(Self.submitted)", (vertex, fragment) = Self.sources(of: kind)
            shell.submit(key: name, vertex: vertex, fragment: fragment)
            pending[kind] = .submitted(name)
        } else if abilities.linksBeside {
            let (vertex, fragment) = Self.sources(of: kind)
            pending[kind] = .linking(Link(vertex: vertex, fragment: fragment))
        } else {
            pending[kind] = .waiting
        }
    }

    /// Whether all that a frame waits for is there. Where nothing can be built
    /// beside the frames, each call builds one.
    func areReady() throws -> Bool {
        for (kind, state) in pending where !foreseen.contains(kind) {
            guard isDone(state) else {
                if case .waiting = state { _ = try program(kind) }
                return false
            }
            _ = try program(kind)
        }
        return true
    }

    /// Begins the next that no frame waits for once the last is there: one that
    /// a frame comes to want then has one at most before it.
    func buildAhead(_ abilities: GLAbilities) {
        guard !next.isEmpty else { return }
        // In a frame they would only be in its way.
        guard shell != nil || abilities.linksBeside else { return next = [] }
        guard !isAheadUnderWay else { return }
        let kind = next.removeFirst()
        guard built[kind] == nil, pending[kind] == nil else { return }
        begin(kind, abilities)
        foreseen.insert(kind)
        ahead = kind
    }

    var isBuildingAhead: Bool { !next.isEmpty || isAheadUnderWay }
    private var isAheadUnderWay: Bool { ahead.flatMap { pending[$0] }.map { !isDone($0) } ?? false }

    private func isDone(_ state: Pending) -> Bool {
        switch state {
        case let .linking(link): link.isDone
        case let .submitted(name): !(shell?.isUnderWay(name) ?? false)
        case .waiting: false
        }
    }

    private func finished(_ kind: Kind) throws -> GLProgram {
        do {
            switch pending.removeValue(forKey: kind) {
            case let .linking(link): return try GLProgram(link)
            case let .submitted(name):
                if let program = shell?.take(name) { return GLProgram(linked: GLObject(.program, taking: program)) }
            case .waiting, nil: break
            }
            let (vertex, fragment) = Self.sources(of: kind)
            return try GLProgram(vertex: vertex, fragment: fragment)
        } catch {
            return try standIn(for: kind, error)
        }
    }

    private static func sources(of kind: Kind) -> (vertex: String, fragment: String) {
        switch kind {
        case let .lit(lights, way): (Shaders.vertex(way), Shaders.litFragment(lights))
        case let .unlit(isToneMapped, way): (Shaders.vertex(way), Shaders.unlitFragment(isToneMapped: isToneMapped))
        case let .surface(look): (Shaders.surfaceVertex(look), look.isWhole ? Shaders.shadowFragment : Shaders.surfaceFragment(look))
        case let .composite(isToneMapped): (Shaders.coverVertex, Shaders.composite(isToneMapped: isToneMapped))
        case .present: (Shaders.presentVertex, Shaders.present)
        case let .post(function): (Shaders.presentVertex, Shaders.post(function))
        case let .shadow(way): (Shaders.shadowVertex(way), Shaders.shadowFragment)
        case let .depth(way): (Shaders.depthVertex(way), Shaders.shadowFragment)
        case let .skySource(isSheet): (Shaders.coverVertex, Shaders.skySource(isSheet: isSheet))
        case .skyBlur: (Shaders.coverVertex, Shaders.skyBlur)
        case .skyFall: (Shaders.coverVertex, Shaders.skyFall)
        }
    }

    /// One of the game's own that doesn't compile, as only one phone's driver
    /// may find, says so once and is drawn as if it had no material: the rest
    /// of the picture is as it was.
    private func standIn(for kind: Kind, _ error: any Error) throws -> GLProgram {
        switch kind {
        case let .post(function):
            print("Shaders: \(function.name): \(error)")
            return try program(.present)
        case let .surface(look) where look.isOwn:
            print("Shaders: \([look.function, look.modifier].compactMap { $0?.name }.joined(separator: " with ")): \(error)")
            return look.isCaster ? try program(.shadow(look.way.placesOnly)) : try GLProgram(vertex: Shaders.vertex(look.way), fragment: Shaders.missingFragment(isBlended: look.isBlended))
        default:
            failed[kind] = error
            throw error
        }
    }
}
#endif
