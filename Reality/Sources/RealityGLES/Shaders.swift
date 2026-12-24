#if SPRITEKIT_SHIM
import RealityKitShim

// The shaders every material is built round. Light is worked out as measured
// from Apple's (`Docs/RealityKit.md`, "Light").
nonisolated enum Shaders {
    /// Where a mesh's values are bound, the same in every program, so that a
    /// mesh needs one vertex array for all.
    enum Location: UInt32 {
        case position = 0, normal, bitangent, color, uv0, uv1, uv2
        /// Where a copy stands. It takes four.
        case instance
        case tangent = 11
    }

    /// Texture units.
    static let shineUnit: Int32 = 0
    static let toneUnit: Int32 = 1
    static let layerUnit: Int32 = 2
    static let shadowUnit: Int32 = 3

    static let frameBinding: UInt32 = 0
    static let drawBinding: UInt32 = 1
    static let maximumLights = 32

    /// A texture's values come in 16 bits, as Metal's `half4` does: all that
    /// any the port has holds.
    static let header = """
    #version 300 es
    precision highp float;
    precision highp int;
    precision mediump sampler2D;

    """

    static let blocks = """
    layout(std140) uniform Frame {
        mat4 u_viewProjection;
        // For the game's shaders, as Apple's are.
        mat4 u_view;
        mat4 u_projection;
        mat4 u_unprojection;
        // Its place, and the time.
        vec4 u_camera;
        // Then the alpha of what hides all behind it, and how far into the
        // output the picture begins.
        ivec4 u_lightCount;
        // The way to each and its shadow map, or -1; then its colour.
        vec4 u_lights[\(maximumLights * 2)];
        mat4 u_shadowPlaces[\(RealityFrame.maximumShadows)];
        vec4 u_shadowOffsets[\(RealityFrame.maximumShadows)];
    };
    layout(std140) uniform Draw {
        mat4 u_world;
        mat3 u_normal;
        // Base colour and roughness, emissive and metallic, then specular,
        // opacity, the opacity's threshold and an emissive texture's strength.
        vec4 u_base;
        vec4 u_emissive;
        vec4 u_finish;
        vec4 u_custom;
    };

    """

    /// A vertex's place, normal and bitangent in its entity's space: the
    /// mesh's own or, drawn many times at once, one copy's.
    static func placing(isInstanced: Bool) -> String {
        guard isInstanced else { return """
        #define port_placed(p) vec4(p, 1.0)
        #define port_turned(n) (n)
        #define port_carried(b) (b)

        """ }
        return """
        layout(location = \(Location.instance.rawValue)) in mat4x3 a_instance;
        vec4 port_placed(vec3 p) { return vec4(a_instance * vec4(p, 1.0), 1.0); }
        // By the inverse transposed, but for its size.
        vec3 port_turned(vec3 n) {
            vec3 x = a_instance[0], y = a_instance[1], z = a_instance[2], yz = cross(y, z);
            return (yz * n.x + cross(z, x) * n.y + cross(x, y) * n.z) * sign(dot(x, yz));
        }
        vec3 port_carried(vec3 b) { return mat3(a_instance) * b; }

        """
    }

    static func vertex(isInstanced: Bool) -> String { header + blocks + placing(isInstanced: isInstanced) + """
    layout(location = 0) in vec3 a_position;
    layout(location = 1) in vec3 a_normal;
    out vec3 v_position;
    out vec3 v_normal;
    invariant gl_Position;
    void main() {
        vec4 world = u_world * port_placed(a_position);
        v_position = world.xyz;
        v_normal = u_normal * port_turned(a_normal);
        gl_Position = u_viewProjection * world;
    }
    """ }

    /// The tone curve and what undoes it, each a row of `u_tone`: the curve
    /// over its input, by the input's logarithm.
    static let tone = """
    uniform highp sampler2D u_tone;
    vec3 port_toneAt(vec3 x, float start, float end, float row) {
        vec3 at = clamp((log2(max(x, vec3(1e-9))) - start) / (end - start), 0.0, 1.0);
        at = (at * \(Float(LightTables.tone.count - 1)) + 0.5) / \(Float(LightTables.tone.count));
        return vec3(texture(u_tone, vec2(at.r, row)).r, texture(u_tone, vec2(at.g, row)).r, texture(u_tone, vec2(at.b, row)).r);
    }
    vec3 port_tone(vec3 light) {
        light = clamp(light, 0.0, exp2(\(LightTables.toneEnd)));
        return light * port_toneAt(light, \(LightTables.toneStart), \(LightTables.toneEnd), 0.25);
    }
    vec3 port_untone(vec3 value) {
        value = clamp(value, 0.0, exp2(\(LightTables.untoneEnd)));
        return value * port_toneAt(value, \(LightTables.untoneStart), \(LightTables.untoneEnd), 0.75);
    }

    """

    /// How much of a light gets through, as measured of Apple's: five by five
    /// looks at the map, a texel apart, each between four texels, weighted
    /// towards the middle. The weights of the six by six texels under them come
    /// apart into three pairs each way, and the sampler takes a pair at once.
    static let shadow = """
    uniform mediump sampler2DArrayShadow u_shadows;
    mediump float port_through(int map, vec3 G, mediump float GL) {
        const float size = \(Float(RealityFrame.shadowTexels));
        const float rim = \(Float(RealityFrame.shadowTexels - RealityFrame.shadowCover) / 2);
        const mediump vec3 weights = vec3(0.033, 0.2458, 0.4424);
        // Off its own surface, and further at a slant.
        vec3 from = v_position + G * (u_shadowOffsets[map].x * mix(4.601, 1.0629, max(GL, 0.3)));
        vec3 place = (u_shadowPlaces[map] * vec4(from, 1.0)).xyz;
        // No shadows past what the map covers.
        if (any(lessThan(place.xy, vec2(rim))) || any(greaterThanEqual(place.xy, vec2(size - rim)))) return 1.0;
        float depth = clamp(place.z, 0.0, 1.0);
        vec2 texel = floor(place.xy - 0.5);
        mediump vec2 f = place.xy - 0.5 - texel;
        mediump vec2 first = weights.x + weights.y * (1.0 - f), last = weights.x + weights.y * f;
        mediump float middle = weights.y + weights.z;
        // Each pair's place, in texels from the first texel's middle.
        mediump vec2 x = vec2(first.x, last.x), y = vec2(first.y, last.y);
        mediump vec3 fromX = vec3(-2.0 + (weights.x * f.x + weights.y * (1.0 - f.x)) / x.x, (weights.y * (1.0 - f.x) + weights.z * f.x) / middle, 2.0 + weights.x * f.x / x.y);
        mediump vec3 fromY = vec3(-2.0 + (weights.x * f.y + weights.y * (1.0 - f.y)) / y.x, (weights.y * (1.0 - f.y) + weights.z * f.y) / middle, 2.0 + weights.x * f.y / y.y);
        vec3 atX = (texel.x + 0.5 + fromX) / size, atY = (texel.y + 0.5 + fromY) / size;
        mediump vec3 wide = vec3(x.x, middle, x.y), high = vec3(y.x, middle, y.y);
        float layer = float(map);
        mediump float sum = 0.0;
        for (int row = 0; row < 3; row++) {
            mediump vec3 lit = vec3(
                texture(u_shadows, vec4(atX.x, atY[row], layer, depth)),
                texture(u_shadows, vec4(atX.y, atY[row], layer, depth)),
                texture(u_shadows, vec4(atX.z, atY[row], layer, depth))
            );
            sum += high[row] * dot(wide, lit);
        }
        return sum;
    }

    """

    static func lighting(hasShadows: Bool) -> String { """
    uniform sampler2D u_shine;
    mediump float port_fifth(mediump float x) { mediump float x2 = x * x; return x2 * x2 * x; }
    // G is the mesh's own normal, and N the one the surface has. What comes
    // out within a thousandth is in 16 bits, which a phone's GPU works out
    // twice as fast; directions, and what a small highlight is made of, isn't.
    mediump vec3 port_lit(mediump vec3 base, mediump float roughness, mediump float metallic, mediump float specular, vec3 N, vec3 G, vec3 V) {
        const mediump float PI = 3.14159265;
        roughness = clamp(roughness, 0.0, 1.0);
        metallic = clamp(metallic, 0.0, 1.0);
        float rough2 = float(roughness) * float(roughness);
        // A normal that turns within a pixel makes the surface rougher, so
        // that a small highlight doesn't flicker (Tokuyoshi and Kaplanyan's
        // filter).
        vec3 dx = dFdx(N), dy = dFdy(N);
        float a2 = min(1.0, rough2 * rough2 + min(0.25 * (dot(dx, dx) + dot(dy, dy)), 0.18));
        mediump float a = sqrt(a2);
        roughness = sqrt(a);
        mediump vec3 F0 = mix(vec3(0.08 * specular), base, metallic);
        mediump vec3 albedo = base * (1.0 - metallic);
        // What the specular part takes from the diffuse.
        mediump vec3 left = 1.0 - F0 * (1.0 - 0.35 * a + 0.05 * a * a) - 0.1 * metallic * min(1.0, 1.9 * a);
        // What leans away from the eye is seen as from its other side.
        float toEye = dot(N, V);
        V -= 2.0 * min(toEye, 0.0) * N;
        float NV = clamp(abs(toEye), 1e-3, 1.0), maskV = sqrt(NV * NV * (1.0 - a2) + a2);
        mediump float awayV = 1.0 - port_fifth(1.0 - NV);
        mediump float row = (roughness * \(Float(LightTables.roughnesses - 1)) + 0.5) / \(Float(LightTables.roughnesses));
        mediump vec2 shine = texture(u_shine, vec2(NV, row)).rg;
        // Light that bounces between facets before it leaves.
        mediump vec3 mean = (20.0 * F0 + 1.0) / 21.0;
        mediump vec3 bounced = mean * mean * shine.g / (1.0 - mean * (1.0 - shine.g)) * shine.r / PI;
        mediump vec3 sum = vec3(0.0);
        for (int i = 0; i < u_lightCount.x; i++) {
            vec3 L = u_lights[i * 2].xyz;
            float NL = dot(N, L);
            if (NL <= 0.0) continue;
            NL = min(NL, 1.0);
            mediump float through = 1.0;
            \(hasShadows ? "if (u_lights[i * 2].w >= 0.0) through = port_through(int(u_lights[i * 2].w), G, min(dot(G, L), 1.0));" : "")
            if (through <= 0.0) continue;
            vec3 H = L + V;
            float size = inversesqrt(dot(H, H));
            H *= size;
            float NH = clamp((NL + NV) * size, 1e-3, 1.0);
            mediump float VH = clamp(dot(V, H), 0.0, 1.0);
            // Hammon's diffuse, for GGX.
            mediump float facing = 0.5 + 0.5 * dot(L, V), half0 = NH;
            mediump float rough = facing * (0.9 - 0.4 * facing) * ((0.5 + half0) / half0);
            mediump float flatPart = 1.05 * (1.0 - port_fifth(1.0 - NL)) * awayV;
            mediump vec3 diffuse = albedo * (mix(flatPart, rough, a) / PI + albedo * (0.1159 * a)) * left;
            // GGX, Smith's height-correlated masking, Schlick's Fresnel. The
            // bracket is NH² (a² − 1) + 1 without the loss near NH = 1. What
            // is turned away has Hammon's shorter form of the masking.
            vec3 NxH = cross(N, H);
            float d = dot(NxH, NxH) + NH * NH * a2;
            float masked = toEye < 0.0 ? mix(2.0 * NL * NV, NL + NV, a) : NL * maskV + NV * sqrt(NL * NL * (1.0 - a2) + a2);
            // With the light that falls there, which keeps it in bounds.
            mediump float DG = min(a2 * 0.5 * NL / (3.14159265 * d * d * masked), 16000.0);
            mediump vec3 F = F0 + (1.0 - F0) * port_fifth(1.0 - VH);
            mediump vec3 color = u_lights[i * 2 + 1].rgb;
            mediump float falls = NL, again = texture(u_shine, vec2(NL, row)).r;
            sum += (DG * F + (diffuse + bounced * again) * falls) * through * color;
        }
        return sum;
    }

    """ }

    static func litFragment(hasShadows: Bool) -> String {
        header + blocks + """
    in vec3 v_position;
    in vec3 v_normal;

    """ + (hasShadows ? shadow : "") + lighting(hasShadows: hasShadows) + litMain
    }

    private static let litMain = """
    out vec4 o_color;
    void main() {
        // A flattened model's may be gone, and then no light falls on it.
        float size = length(v_normal);
        vec3 N = size > 0.0 ? v_normal / size : vec3(0.0);
        if (!gl_FrontFacing) N = -N;
        vec3 V = normalize(u_camera.xyz - v_position);
        o_color = vec4(port_lit(u_base.rgb, u_base.a, u_emissive.a, u_finish.x, N, N, V) + u_emissive.rgb, u_finish.y);
    }
    """

    static func shadowVertex(isInstanced: Bool) -> String { header + placing(isInstanced: isInstanced) + """
    layout(location = 0) in vec3 a_position;
    uniform mat4 u_place;
    void main() { gl_Position = u_place * port_placed(a_position); }
    """ }

    /// The same place to the last bit as the other vertex shaders give, for a
    /// first pass that finds what hides what.
    static func depthVertex(isInstanced: Bool) -> String { header + blocks + placing(isInstanced: isInstanced) + """
    layout(location = 0) in vec3 a_position;
    invariant gl_Position;
    void main() {
        vec4 world = u_world * port_placed(a_position);
        gl_Position = u_viewProjection * world;
    }
    """ }

    static let shadowFragment = header + "void main() {}"

    static func unlitFragment(isToneMapped: Bool) -> String {
        header + blocks + (isToneMapped ? "" : tone) + """
        out vec4 o_color;
        void main() {
            o_color = vec4(\(isToneMapped ? "u_base.rgb" : "port_untone(u_base.rgb)"), u_finish.y);
        }
        """
    }

    /// One triangle over the whole viewport.
    static let coverVertex = header + """
    void main() {
        gl_Position = vec4(float((gl_VertexID & 1) << 2) - 1.0, float((gl_VertexID & 2) << 1) - 1.0, 0.0, 1.0);
    }
    """

    /// The same, and how far across and down the picture each pixel is.
    static let presentVertex = header + """
    out vec2 v_place;
    void main() {
        vec2 corner = vec2(float((gl_VertexID & 1) << 2), float((gl_VertexID & 2) << 1));
        v_place = vec2(corner.x, 2.0 - corner.y) * 0.5;
        gl_Position = vec4(corner - 1.0, 0.0, 1.0);
    }
    """

    /// Where a pixel is in the picture. One shown pixel for pixel is read at the
    /// very middle of its texels: a phone's GPU rounds what lies beside it
    /// enough to let the next one through, which shows beside black.
    static let place = """
    uniform sampler2D u_layer;
    in vec2 v_place;
    vec2 port_place() {
        vec2 size = vec2(textureSize(u_layer, 0)), texel = v_place * size;
        bool isWhole = all(lessThan(abs(fwidth(texel) - 1.0), vec2(0.001)));
        return isWhole ? (floor(texel) + 0.5) / size : v_place;
    }

    """

    /// A picture for the screen: from linear Display P3, which Apple's light is
    /// worked out in, to sRGB, which the 2D renderer and the display take the
    /// window for.
    static let present = header + place + """
    out vec4 o_color;
    void main() {
        vec3 p3 = texture(u_layer, port_place()).rgb;
        vec3 color = clamp(mat3(1.224940, -0.0420569, -0.0196376, -0.224940, 1.0420569, -0.0786361, 0.0, 0.0, 1.0982735) * p3, 0.0, 1.0);
        o_color = vec4(mix(color * 12.92, 1.055 * pow(color, vec3(1.0 / 2.4)) - 0.055, step(0.0031308, color)), 1.0);
    }
    """

    /// Puts the drawn layer over the background, tone-mapped or not: the
    /// curve is for what was drawn, never the background. The layer's alpha is
    /// how much shows through it.
    static func composite(isToneMapped: Bool) -> String {
        header + tone + """
        uniform sampler2D u_layer;
        uniform ivec2 u_origin;
        uniform vec4 u_background;
        out vec4 o_color;
        void main() {
            vec4 layer = texelFetch(u_layer, ivec2(gl_FragCoord.xy) - u_origin, 0);
            vec3 color = \(isToneMapped ? "port_tone(layer.rgb)" : "layer.rgb");
            o_color = vec4(color + layer.a * u_background.rgb, 1.0 - layer.a + layer.a * u_background.a);
        }
        """
    }
}
#endif
