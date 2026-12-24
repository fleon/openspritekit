#if SPRITEKIT_SHIM
import RealityKitShim

/// Which program a surface that isn't one colour all over is drawn with.
nonisolated struct SurfaceLook: Hashable {
    var shading: SurfaceDescription.Shading
    /// The game's own shader. Nil for a material's values and textures.
    var function: SurfaceFunction?
    /// The game's own too, which moves the vertices.
    var modifier: SurfaceFunction?
    /// The textures a plain material has: a bit a slot.
    var slots = 0
    var isBlended: Bool
    /// Whether a threshold leaves some of it out, and then whether each pixel
    /// has samples to leave out rather than all of itself.
    var isCutOut = false
    var hasSamples = false
    var letsBackgroundThrough = false
    /// Whether there is only part of what says itself how much there is.
    var isFaded = false
    var isToneMapped = true
    var lights = Shaders.Lights()
    /// Whether the standard surface under a modifier may leave holes.
    var leavesHoles = false
    /// Whether it is only drawn into a shadow map, and then whether all of it
    /// is.
    var isCaster = false
    var isWhole = false
    var way: Shaders.Way

    init(_ surface: SurfaceDescription, _ lights: Shaders.Lights, hasSamples: Bool, _ way: Shaders.Way) {
        self.way = way
        shading = surface.shading
        function = surface.function
        modifier = surface.modifier
        isBlended = surface.isBlended
        letsBackgroundThrough = surface.letsBackgroundThrough
        if surface.shading == .lit { self.lights = lights }
        guard function == nil else { return }
        slots = surface.textures?.entries.reduce(0) { $0 | 1 << $1.slot.rawValue } ?? 0
        if self.lights.skies == 0 { slots &= ~(1 << TextureSlot.ambientOcclusion.rawValue) }
        isCutOut = surface.isCutOut
        leavesHoles = isOwn && surface.hasHoles
        self.hasSamples = isCutOut && hasSamples
        isToneMapped = surface.isToneMapped
    }

    init(caster surface: SurfaceDescription, _ way: Shaders.Way) {
        self.init(surface, .init(), hasSamples: false, way)
        isBlended = false
        letsBackgroundThrough = false
        isCaster = true
        guard !surface.hasHoles else { return }
        // What it looks like is no matter.
        (isWhole, function, slots, shading) = (true, nil, 0, .unlit)
    }

    /// Whether any of it is the game's.
    var isOwn: Bool { function != nil || modifier != nil }

    func has(_ slot: TextureSlot) -> Bool { slots & 1 << slot.rawValue != 0 }
}

// The port's part of the game's own shaders, and of materials with textures,
// which are drawn as if the game had written one. Names are Apple's, with an
// underscore for each dot; those that begin with `port_` are the port's.
nonisolated extension Shaders {
    /// Unit 4 and up.
    static func unit(of slot: TextureSlot) -> Int32 { 4 + Int32(slot.rawValue) }

    /// Metal's names for what GLSL calls otherwise.
    private static let metalNames = """
    #define half float
    #define half2 vec2
    #define half3 vec3
    #define half4 vec4
    #define float2 vec2
    #define float3 vec3
    #define float4 vec4
    #define int2 ivec2
    #define int3 ivec3
    #define int4 ivec4
    #define uint2 uvec2
    #define uint3 uvec3
    #define uint4 uvec4
    #define bool2 bvec2
    #define bool3 bvec3
    #define bool4 bvec4
    #define float2x2 mat2
    #define float3x3 mat3
    #define float4x4 mat4
    #define half2x2 mat2
    #define half3x3 mat3
    #define half4x4 mat4
    #define saturate(x) clamp(x, 0.0, 1.0)
    #define dfdx(x) dFdx(x)
    #define dfdy(x) dFdy(x)
    #define atan2(y, x) atan(y, x)
    #define fmod(x, y) ((x) - (y) * trunc((x) / (y)))
    #define rsqrt(x) inversesqrt(x)
    #define powr(x, y) pow(x, y)
    #define select(a, b, c) mix(a, b, c)
    #define discard_fragment() discard

    """

    /// What a vertex of the mesh carries, and how that is read.
    private struct Value {
        var name: String
        var type: String
        var attributes: [String]
        var read: String

        init(_ name: String, _ type: String, _ location: Location, _ read: String? = nil) {
            (self.name, self.type) = (name, type)
            attributes = ["layout(location = \(location.rawValue)) in \(type) a_\(name);"]
            self.read = read ?? "a_\(name)"
        }
    }

    /// In every program there is.
    private static let position = {
        var position = Value("position", "vec3", .position, "port_posed(a_position)")
        position.attributes = []
        return position
    }()
    private static let normal = Value("normal", "vec3", .normal, "port_normal_posed(a_normal)")
    private static let tangent = Value("tangent", "vec3", .tangent)
    private static let bitangent = Value("bitangent", "vec3", .bitangent)
    private static let uv0 = Value("uv0", "vec2", .uv0), uv1 = Value("uv1", "vec2", .uv1)
    private static let values = [position, normal, bitangent, tangent, Value("color", "vec4", .color), uv0, uv1, Value("uv2", "vec4", .uv2)]

    /// A posed mesh's, whose tangent is squared up against its normal and
    /// whose bitangent is across both, as Apple's. What it lacks is read from
    /// its posed place.
    private static func values(_ way: Way) -> [Value] {
        guard way.joints > 0 else { return values }
        return values.map { value in
            var posed = value
            func fromPlace(_ part: String = "") { (posed.attributes, posed.read) = ([], position.read + part) }
            switch value.name {
            case "bitangent", "tangent":
                if way.lacks.contains(.frame) {
                    fromPlace()
                } else {
                    posed.attributes = normal.attributes + tangent.attributes
                    posed.read = value.name == "tangent" ? "port_tangent_posed(a_tangent, \(normal.read))" : "port_across_posed(\(normal.read), a_tangent)"
                }
            case "uv0" where way.lacks.contains(.coordinates): fromPlace(".xy")
            // It never has these.
            case "uv1": fromPlace(".xy")
            default: break
            }
            return posed
        }
    }

    /// What the vertex stage hands on, if a word of the shader asks for it.
    private struct Passed {
        var words: [String]
        /// What of the mesh it is made of: "$" in its code.
        var value: String?
        var varying: String
        var code: String
    }

    private static let passed = [
        Passed(words: ["port_position", "geometry_world_position", "geometry_view_direction"], varying: "vec3 v_position", code: "v_position = world.xyz;"),
        Passed(words: ["port_normal_frame", "geometry_normal", "geometry_tangent"], value: "normal", varying: "vec3 v_normal", code: "v_normal = u_normal * port_turned($);"),
        Passed(words: ["port_tangent_frame", "geometry_tangent", "geometry_bitangent"], value: "bitangent", varying: "vec3 v_bitangent", code: "v_bitangent = mat3(u_world) * port_carried($);"),
        Passed(words: ["port_tangent"], value: "tangent", varying: "vec3 v_tangent", code: "v_tangent = mat3(u_world) * port_carried($);"),
        Passed(words: ["geometry_model_position"], value: "position", varying: "vec3 v_model", code: "v_model = $;"),
        Passed(words: ["geometry_color"], value: "color", varying: "vec4 v_color", code: "v_color = $;"),
        Passed(words: ["geometry_uv0"], value: "uv0", varying: "vec2 v_uv0", code: "v_uv0 = $;"),
        Passed(words: ["geometry_uv1"], value: "uv1", varying: "vec2 v_uv1", code: "v_uv1 = $;"),
        Passed(words: ["geometry_uv2"], value: "uv2", varying: "vec4 v_uv2", code: "v_uv2 = $;"),
    ]

    /// Only a modifier's.
    private static let attribute = Passed(words: ["geometry_custom_attribute"], varying: "vec4 v_attribute", code: "v_attribute = port_vertex_attribute;")

    /// What a shader can ask of the mesh, each there only if it does.
    private static let geometry: [(word: String, code: String)] = [
        ("geometry_world_position", "vec3 geometry_world_position() { return v_position; }"),
        ("geometry_model_position", "vec3 geometry_model_position() { return v_model; }"),
        ("geometry_view_direction", "vec3 geometry_view_direction() { return normalize(port_eye - v_position); }"),
        // From behind the normal turns round, and the frame it is in doesn't.
        ("geometry_normal", "vec3 geometry_normal() { return port_unit(v_normal) * (gl_FrontFacing ? 1.0 : -1.0); }"),
        ("geometry_bitangent", "vec3 geometry_bitangent() { return port_unit(v_bitangent); }"),
        ("geometry_tangent", "vec3 geometry_tangent() { return port_unit(cross(v_bitangent, v_normal)); }"),
        ("geometry_color", "vec4 geometry_color() { return v_color; }"),
        ("geometry_uv0", "vec2 geometry_uv0() { return v_uv0; }"),
        ("geometry_uv1", "vec2 geometry_uv1() { return v_uv1; }"),
        ("geometry_uv2", "vec4 geometry_uv2() { return v_uv2; }"),
    ]

    private static func surfaceWords(_ look: SurfaceLook) -> Set<String> {
        var words = look.function?.words ?? []
        if look.function == nil {
            if look.slots != 0 { words.insert("geometry_uv0") }
            if look.has(.normal) { words.insert("surface_set_normal") }
        }
        if look.isCaster || look.shading == .unlit { return words }
        words.formUnion(["port_position", "port_normal_frame"])
        if words.contains("surface_set_normal") { words.formUnion(look.isOwn ? ["port_tangent_frame"] : ["port_tangent_frame", "port_tangent"]) }
        return words
    }

    private static func asked(_ look: SurfaceLook) -> [Passed] {
        let words = surfaceWords(look)
        return (passed + (look.modifier == nil ? [] : [attribute]) + (look.way.isInstanced ? [instance] : [])).filter { !words.isDisjoint(with: $0.words) }
    }

    /// For what asks where the model is, of which each copy has its own.
    private static let instance = Passed(words: ["uniforms_model_to_world", "uniforms_model_to_view"], varying: "flat mat4x3 v_instance", code: "v_instance = a_instance;")

    private static func interface(_ way: String, _ passed: Passed) -> String {
        passed.varying.hasPrefix("flat ") ? "flat \(way) \(passed.varying.dropFirst(5));" : "\(way) \(passed.varying);"
    }

    static func surfaceVertex(_ look: SurfaceLook) -> String {
        let asked = asked(look), words = look.modifier?.words ?? [], carried = look.modifier == nil ? [] : modifying.filter { words.contains($0.word) }
        let needed = Set(asked.compactMap(\.value) + carried.compactMap(\.value)), values = values(look.way).filter { needed.contains($0.name) || $0.name == "position" }
        /// The mesh's own, or as the modifier leaves it.
        func code(_ passed: Passed) -> String {
            guard let value = values.first(where: { $0.name == passed.value }) else { return passed.code }
            let now = look.modifier == nil ? value.read : value.name == "position" ? "(port_vertex_position + port_vertex_offset)" : "port_vertex_\(value.name)"
            return passed.code.split(separator: "$", omittingEmptySubsequences: false).joined(separator: now)
        }
        var text = header + blocks + placing(look.way) + """
        \(Set(values.flatMap(\.attributes)).sorted().joined(separator: "\n"))
        \(asked.map { "\(interface("out", $0))" }.joined(separator: "\n"))
        \(look.isCaster ? "uniform mat4 u_place;" : "invariant gl_Position;")

        """
        if look.modifier != nil {
            text += values.map { "\($0.type) port_vertex_\($0.name);\n" }.joined() + "vec3 port_vertex_offset = vec3(0.0);\nvec4 port_vertex_attribute = vec4(0.0);\nuniform ivec3 u_counts;\n"
            text += eye(look) + "#define port_model \(look.way.isInstanced ? "(u_world * mat4(a_instance))" : "u_world")\n" + uniformAccessors + carried.map { $0.code + "\n" }.joined()
        }
        text += """
        \(look.modifier.map { "void \($0.name)();" } ?? "")
        void main() {
            port_ready();
            \(look.modifier.map { modifier in values.map { "port_vertex_\($0.name) = \($0.read);" }.joined(separator: "\n    ") + "\n    \(modifier.name)();" } ?? "")
            vec4 stood = port_stood(\(look.modifier == nil ? position.read : "port_vertex_position + port_vertex_offset")), world = u_world * stood;
            \(asked.map(code).joined(separator: "\n    "))
            gl_Position = \(look.isCaster ? "u_place * stood" : "u_viewProjection * world");
        }

        """
        guard let modifier = look.modifier else { return text }
        // Its textures are read by its own samplers, whatever the surface has.
        for slot in TextureSlot.allCases where words.contains("textures_\(slot.name)") {
            text += "uniform \(slot == .custom ? "highp " : "")sampler2D port_texture_\(slot.name);\n#define textures_\(slot.name) port_texture_\(slot.name)\n"
        }
        return text + own(modifier)
    }

    /// What a geometry modifier can ask for and change, each there only if it
    /// does.
    private static let modifying: [(word: String, value: String?, code: String)] = [
        ("uniforms_world_to_model", nil, "mat4 uniforms_world_to_model() { return inverse(port_model); }"),
        ("uniforms_normal_to_world", nil, "mat3 uniforms_normal_to_world() { return transpose(inverse(mat3(port_model))); }"),
        ("geometry_vertex_id", nil, "uint geometry_vertex_id() { return uint(gl_VertexID - u_counts.x); }"),
        ("geometry_instance_id", nil, "uint geometry_instance_id() { return uint(gl_InstanceID * u_counts.z + u_counts.y); }"),
        // Without the offset.
        ("geometry_model_position", "position", "vec3 geometry_model_position() { return port_vertex_position; }"),
        ("geometry_world_position", "position", "vec3 geometry_world_position() { return (port_model * vec4(port_vertex_position, 1.0)).xyz; }"),
        ("geometry_model_position_offset", nil, "vec3 geometry_model_position_offset() { return port_vertex_offset; }"),
        ("geometry_set_model_position_offset", nil, "void geometry_set_model_position_offset(vec3 value) { port_vertex_offset = value; }"),
        // As Apple's: turned like a normal, though it is set like a direction.
        ("geometry_world_position_offset", nil, "vec3 geometry_world_position_offset() { return transpose(inverse(mat3(port_model))) * port_vertex_offset; }"),
        ("geometry_set_world_position_offset", nil, "void geometry_set_world_position_offset(vec3 value) { port_vertex_offset = inverse(mat3(port_model)) * value; }"),
        ("geometry_custom_attribute", nil, "vec4 geometry_custom_attribute() { return port_vertex_attribute; }"),
        ("geometry_set_custom_attribute", nil, "void geometry_set_custom_attribute(vec4 value) { port_vertex_attribute = value; }"),
    ] + values.filter { !["position", "tangent"].contains($0.name) }.flatMap { value in
        [
            ("geometry_\(value.name)", value.name, "\(value.type) geometry_\(value.name)() { return port_vertex_\(value.name); }"),
            ("geometry_set_\(value.name)", value.name, "void geometry_set_\(value.name)(\(value.type) value) { port_vertex_\(value.name) = value; }"),
        ]
    }

    /// Words that only a geometry modifier has a use for.
    static let modifierWords = Set(modifying.map(\.word).filter { $0.hasPrefix("geometry_set_") } + [
        "uniforms_world_to_model", "uniforms_normal_to_world", "geometry_vertex_id", "geometry_model_position_offset", "geometry_world_position_offset",
    ])

    /// Who looks: the camera or, in its shadow map, the light, as on Apple.
    private static func eye(_ look: SurfaceLook) -> String {
        look.isCaster ? """
        uniform mat4 u_lightView;
        uniform mat4 u_lightProjection;
        uniform mat4 u_lightUnprojection;
        uniform vec3 u_lightPlace;
        #define port_view u_lightView
        #define port_projection u_lightProjection
        #define port_unprojection u_lightUnprojection
        #define port_eye u_lightPlace

        """ : """
        #define port_view u_view
        #define port_projection u_projection
        #define port_unprojection u_unprojection
        #define port_eye u_camera.xyz

        """
    }

    static func surfaceFragment(_ look: SurfaceLook) -> String {
        let words = surfaceWords(look), isLit = look.shading == .lit
        let slots = TextureSlot.allCases.filter { look.function == nil ? look.has($0) : words.contains("textures_\($0.name)") }
        var text = header + blocks + asked(look).map { interface("in", $0) + "\n" }.joined() + eye(look)
        text += slots.map { "uniform \($0 == .custom ? "highp " : "")sampler2D textures_\($0.name);\n" }.joined()
        text += """
        // Zero has no direction, and stays zero.
        vec3 port_unit(vec3 v) { float size = dot(v, v); return size > 0.0 ? v * inversesqrt(size) : vec3(0.0); }
        mediump vec3 port_base = vec3(\(isLit ? "1.0" : "0.0"));
        mediump vec3 port_emissive = vec3(0.0);
        vec3 port_normal = vec3(0.0, 0.0, 1.0);
        mediump float port_roughness = 0.0, port_metallic = 0.0, port_specular = 0.0, port_occlusion = 1.0, port_opacity = 1.0;

        """
        if look.isFaded { text += "uniform mediump float u_part;\n" }
        text += geometry.filter { words.contains($0.word) }.map { $0.code + "\n" }.joined()
        if words.contains("geometry_custom_attribute") { text += "vec4 geometry_custom_attribute() { return \(look.modifier == nil ? "vec4(0.0)" : "v_attribute"); }\n" }
        if !look.isCaster {
            if !look.isToneMapped { text += tone }
            if look.lights.haveShadows { text += shadow(hasSpots: look.lights.areLocal) }
            if isLit { text += lighting(look.lights) }
        }
        if let function = look.function {
            // The game's comes last, so that no macro of its own reaches the
            // port's, and with those of Metal's names that it doesn't give.
            text += "#define port_model \(look.way.isInstanced && !words.isDisjoint(with: instance.words) ? "(u_world * mat4(v_instance))" : "u_world")\n"
            text += uniformAccessors + accessors + "void \(function.name)();\n" + surfaceMain(look, normalIsSet: words.contains("surface_set_normal"))
            return text + "\n" + own(function)
        }
        return text + texturedSurface(look) + surfaceMain(look, normalIsSet: words.contains("surface_set_normal"))
    }

    private static func own(_ function: SurfaceFunction) -> String {
        let names = metalNames.split(separator: "\n").filter { line in !function.ownNames.contains { line.hasPrefix("#define \($0) ") || line.hasPrefix("#define \($0)(") } }
        return names.joined(separator: "\n") + "\n#line 1\n" + halved(function.source) + "\n"
    }

    /// Metal's `half` is a type here at high precision, for `half3(1.0)` to be
    /// one too. What is declared as one is in 16 bits, as Metal's: a phone's
    /// GPU works that out twice as fast. One that has a precision already, or a
    /// macro of the game's own by that name, stays as it is.
    static func halved(_ source: String) -> String {
        guard source.contains("half") else { return source }
        var types = ["half": "float", "half2": "vec2", "half3": "vec3", "half4": "vec4", "half2x2": "mat2", "half3x3": "mat3", "half4x4": "mat4"]
        var precisions: Set = ["highp", "mediump", "lowp"]
        func isWord(_ byte: UInt8) -> Bool { byte == UInt8(ascii: "_") || (48...57).contains(byte) || (65...90).contains(byte) || (97...122).contains(byte) }
        func isBlank(_ byte: UInt8) -> Bool { byte == 32 || (9...13).contains(byte) }
        let bytes = Array(source.utf8), bare = bare(bytes)

        /// The words of a run, and whether each stands right before another.
        func words(in range: Range<Int>) -> [(place: Range<Int>, text: String, isBeforeWord: Bool, isAfterMark: Bool)] {
            var words: [(place: Range<Int>, text: String, isBeforeWord: Bool, isAfterMark: Bool)] = [], at = range.lowerBound, isAfterMark = true
            while at < range.upperBound {
                let start = at
                while at < range.upperBound, isWord(bare[at]) { at += 1 }
                guard at > start else {
                    if !isBlank(bare[at]) { isAfterMark = true }
                    at += 1
                    continue
                }
                var next = at
                while next < range.upperBound, isBlank(bare[next]) { next += 1 }
                words.append((start..<at, String(decoding: bare[start..<at], as: UTF8.self), next > at && next < range.upperBound && isWord(bare[next]), isAfterMark))
                isAfterMark = false
            }
            return words
        }

        // Directives, and what lies between them.
        var code: [Range<Int>] = [], start = 0, line = 0
        while line < bare.count {
            let end = bare[line...].firstIndex(of: 10) ?? bare.count
            if bare[line..<end].first(where: { !isBlank($0) }) == UInt8(ascii: "#") {
                code.append(start..<line)
                start = end
                let words = words(in: line..<end)
                if words.count > 1, words[0].text == "define" {
                    types[words[1].text] = nil
                    if words.count > 2, precisions.contains(words[words.count - 1].text) { precisions.insert(words[1].text) }
                }
            }
            line = end + 1
        }
        code.append(start..<bare.count)

        var text: [UInt8] = [], done = 0
        for range in code {
            var last = ""
            for word in words(in: range) {
                // A declaration has a name after it, and a value a bracket.
                if word.isBeforeWord, word.isAfterMark || !precisions.contains(last), let type = types[word.text] {
                    text += bytes[done..<word.place.lowerBound] + Array("mediump \(type)".utf8)
                    done = word.place.upperBound
                }
                last = word.text
            }
        }
        return String(decoding: text + bytes[done...], as: UTF8.self)
    }

    /// A shader's text with blanks for its comments and for where a line goes
    /// on in the next.
    private static func bare(_ bytes: [UInt8]) -> [UInt8] {
        var bare = bytes, at = 0
        func blank(_ range: Range<Int>) { for i in range where bare[i] != 10 { bare[i] = 32 } }
        for i in bytes.indices where bytes[i] == UInt8(ascii: "\\") {
            let end = bytes[(i + 1)...].first == 13 ? i + 2 : i + 1
            if end < bytes.count, bytes[end] == 10 { for each in i...end { bare[each] = 32 } }
        }
        let slash = UInt8(ascii: "/"), star = UInt8(ascii: "*")
        while at + 1 < bare.count {
            guard bare[at] == slash, bare[at + 1] == slash || bare[at + 1] == star else {
                at += 1
                continue
            }
            var end = at + 2
            if bare[at + 1] == slash {
                while end < bare.count, bare[end] != 10 { end += 1 }
            } else {
                while end < bare.count, !(end > at + 3 && bare[end - 1] == slash && bare[end - 2] == star) { end += 1 }
            }
            blank(at..<end)
            at = end
        }
        return bare
    }

    /// The game's way from the picture to the screen, in place of `present`.
    static func post(_ function: SurfaceFunction) -> String {
        header + place + """
        uniform vec4 u_values[\(RealityPostEffect.valueCount)];
        out vec4 o_color;
        vec3 port_shown = vec3(0.0);
        #define post_picture u_layer
        vec2 port_uv;
        vec2 post_uv() { return port_uv; }
        vec4 post_value(int index) { return u_values[index]; }
        void post_set_color(vec3 value) { port_shown = value; }
        void \(function.name)();
        // Worked out before any branch: a slope read inside one is undefined.
        void main() { port_uv = port_place(); \(function.name)(); o_color = vec4(port_shown, 1.0); }

        """ + own(function)
    }

    /// For either stage.
    private static let uniformAccessors = """
    float uniforms_time() { return u_camera.w; }
    vec4 uniforms_custom_parameter() { return u_custom; }
    mat4 uniforms_model_to_world() { return port_model; }
    mat4 uniforms_model_to_view() { return port_view * port_model; }
    mat4 uniforms_view_to_projection() { return port_projection; }
    mat4 uniforms_projection_to_view() { return port_unprojection; }
    vec3 material_constants_base_color_tint() { return u_base.rgb; }
    float material_constants_roughness_scale() { return u_base.a; }
    vec3 material_constants_emissive_color() { return u_emissive.rgb; }
    float material_constants_metallic_scale() { return u_emissive.a; }
    float material_constants_specular_scale() { return u_finish.x; }
    float material_constants_opacity_scale() { return u_finish.y; }
    float material_constants_opacity_threshold() { return u_finish.z; }
    vec3 unpack_normal(vec2 value) { vec2 xy = value * 2.0 - 1.0; return vec3(xy, sqrt(1.0 - clamp(dot(xy, xy), 0.0, 1.0))); }
    vec3 unpack_normal(vec3 value) { return value * 2.0 - 1.0; }
    vec3 unpack_normal(vec3 value, float intensity) { vec2 xy = (value.xy * 2.0 - 1.0) * intensity; return vec3(xy, sqrt(1.0 - clamp(dot(xy, xy), 0.0, 1.0))); }

    """

    private static let accessors = """
    mat4 uniforms_world_to_view() { return port_view; }
    // From the output's top left, and 1 at the near plane.
    vec4 geometry_screen_position() { return vec4(gl_FragCoord.xy + vec2(u_lightCount.zw), 1.0 - gl_FragCoord.z, 1.0); }
    mediump vec3 surface_base_color() { return port_base; }
    void surface_set_base_color(mediump vec3 value) { port_base = clamp(value, 0.0, 1.0); }
    mediump vec3 surface_emissive_color() { return port_emissive; }
    void surface_set_emissive_color(mediump vec3 value) { port_emissive = max(value, vec3(0.0)); }
    vec3 surface_normal() { return port_normal; }
    void surface_set_normal(vec3 value) { port_normal = port_unit(value); }
    mediump float surface_roughness() { return port_roughness; }
    void surface_set_roughness(mediump float value) { port_roughness = clamp(value, 0.0, 1.0); }
    mediump float surface_metallic() { return port_metallic; }
    void surface_set_metallic(mediump float value) { port_metallic = clamp(value, 0.0, 1.0); }
    mediump float surface_specular() { return port_specular; }
    void surface_set_specular(mediump float value) { port_specular = clamp(value, 0.0, 1.0); }
    mediump float surface_ambient_occlusion() { return port_occlusion; }
    void surface_set_ambient_occlusion(mediump float value) { port_occlusion = clamp(value, 0.0, 1.0); }
    mediump float surface_opacity() { return port_opacity; }
    void surface_set_opacity(mediump float value) { port_opacity = clamp(value, 0.0, 1.0); }

    """

    /// A material's values with the textures it has. The standard one under a
    /// modifier is Apple's shader for it, which differs a little: it cuts out
    /// by itself, takes all three of a normal map's channels, and unlit it
    /// shows what it emits.
    private static func texturedSurface(_ look: SurfaceLook) -> String {
        func texel(_ slot: TextureSlot) -> String { "texture(textures_\(slot.name), uv)" }
        func red(_ slot: TextureSlot) -> String { look.has(slot) ? " * \(texel(slot)).r" : "" }
        let cut = look.isOwn ? (look.leavesHoles ? "if (color.a < u_finish.z) discard;" : "") : look.isCaster ? "if (color.a <= 0.0) discard;" : look.isCutOut ? "if (color.a <= u_finish.z) discard; port_cover(color.a);" : ""
        let emissive = look.isOwn && look.shading == .unlit ? "color.rgb" : look.has(.emissiveColor) ? "max(u_emissive.rgb, \(texel(.emissiveColor)).rgb * u_finish.w)" : "u_emissive.rgb"
        let normal = look.isOwn ? "port_normal = port_unit(\(texel(.normal)).xyz * 2.0 - 1.0);" : "vec2 slope = \(texel(.normal)).xy * 2.0 - 1.0; port_normal = vec3(slope, sqrt(max(0.0, 1.0 - dot(slope, slope))));"
        return (look.isCutOut && !look.isCaster ? cover(hasSamples: look.hasSamples) : "") + """
        void port_surface() {
            \(look.slots != 0 ? "vec2 uv = vec2(geometry_uv0().x, 1.0 - geometry_uv0().y);" : "")
            vec4 color = vec4(u_base.rgb, u_finish.y)\(look.has(.baseColor) ? " * \(texel(.baseColor))" : "");
            color.a *= 1.0\(red(.opacity));
            \(cut)
            port_opacity = \(look.isBlended || look.isOwn ? "color.a" : "1.0");
            port_base = color.rgb;
            port_roughness = u_base.a\(red(.roughness));
            port_metallic = u_emissive.a\(red(.metallic));
            port_specular = u_finish.x\(red(.specular));
            port_emissive = \(emissive);
            \(look.has(.normal) ? normal : "")
            \(look.has(.ambientOcclusion) ? "port_occlusion = \(texel(.ambientOcclusion)).r;" : "")
        }

        """
    }

    /// Apple's way to leave out what a cut-out's opacity says: of every two by
    /// two pixels, a sixteenth of their samples for each sixteenth of it, or
    /// without samples a quarter of the pixels for each quarter. The top left
    /// pixel has its next one first, then the one across from it.
    private static func cover(hasSamples: Bool) -> String { """
    float port_covered = 1.0;
    void port_cover(float opacity) {
        ivec2 pixel = ivec2(gl_FragCoord.xy) & 1;
        float turn = float(pixel.x == pixel.y ? pixel.x : 3 - pixel.x);
        \(hasSamples ? "port_covered = floor((floor(opacity * 16.0 + 0.5) + 3.0 - turn) / 4.0) / 4.0;" : "port_covered = floor(opacity * 4.0 + 0.5) - turn;")
        if (port_covered <= 0.0) discard;
    }

    """ }

    /// For a surface whose own shader doesn't compile: what a part with no
    /// material shows.
    static func missingFragment(isBlended: Bool) -> String { header + blocks + """
    out vec4 o_color;
    void main() { o_color = vec4(1.0, 0.0, 1.0, \(isBlended ? "1.0" : "float(u_lightCount.y)")); }
    """ }

    private static func surfaceMain(_ look: SurfaceLook, normalIsSet: Bool) -> String {
        let call = look.function.map { "\($0.name)();" } ?? "port_surface();"
        let start = look.isOwn ? "port_opacity = u_finish.y;" : ""
        if look.isCaster { return "void main() { \(start) \(call) }\n" }
        // A cut-out's says which samples it is in, and isn't kept.
        let alpha = look.isFaded ? "port_opacity * u_part" : look.isBlended ? "port_opacity" : look.letsBackgroundThrough ? "1.0 - port_opacity" : look.hasSamples ? "port_covered" : "float(u_lightCount.y)"
        guard look.shading == .lit else {
            // The game's own shows what it emits, a plain one its colour.
            let color = look.isOwn ? "port_emissive" : look.isToneMapped ? "port_base" : "port_untone(port_base)"
            return """
            out vec4 o_color;
            void main() {
                \(start)
                \(call)
                o_color = vec4(\(color) * port_opacity, \(alpha));
            }
            """
        }
        return """
        out vec4 o_color;
        void main() {
            \(start)
            \(call)
            vec3 G = port_unit(v_normal) * (gl_FrontFacing ? 1.0 : -1.0);
            vec3 N = \(normalIsSet ? "port_unit(port_unit(\(look.isOwn ? "cross(v_bitangent, v_normal)" : "v_tangent")) * port_normal.x + port_unit(v_bitangent) * port_normal.y + G * port_normal.z)" : "G");
            mediump vec3 base = port_base\(look.isBlended ? " * port_opacity" : "");
            mediump vec3 light = port_lit(base, port_roughness, port_metallic, port_specular, N, G, normalize(u_camera.xyz - v_position));
            o_color = vec4(min(light + port_emissive * port_opacity, \(brightest)), \(alpha));
        }
        """
    }
}
#endif
