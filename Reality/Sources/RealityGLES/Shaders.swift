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
        /// Which joints move a vertex and by how much, then four more of each.
        case joints, weights, moreJoints, moreWeights
    }

    /// Texture units.
    static let shineUnit: Int32 = 0
    static let toneUnit: Int32 = 1
    static let layerUnit: Int32 = 2
    static let shadowUnit: Int32 = 3
    /// Past those of a surface's own.
    static let jointUnit = unit(of: .baseColor) + Int32(TextureSlot.allCases.count)
    /// The same textures for a geometry modifier, which reads them its own way.
    static func modifierUnit(of slot: TextureSlot) -> Int32 { jointUnit + 1 + Int32(slot.rawValue) }

    static let frameBinding: UInt32 = 0
    static let drawBinding: UInt32 = 1
    static let localBinding: UInt32 = 2
    static let nearbyBinding: UInt32 = 3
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

    /// What a lit surface may be lit by, apart from suns without shadows.
    struct Lights: Hashable {
        var haveShadows = false
        /// Whether there are point or spot lights.
        var areLocal = false
        /// By how many environments: none, one, or two and something between.
        var skies = 0
    }

    /// Four values a local light: its place and one over its radius squared; its
    /// colour and the power of the distance's square it falls with; the way
    /// back along a spot light's axis; and the cosine it begins at, by how much
    /// that then grows, and its shadow map or -1. Then how many tiles there are
    /// to a pixel, and across. For each tile, which run of lights may reach what
    /// it shows; and the runs, a byte a light.
    private static let localLights = """
    layout(std140) uniform Local { vec4 u_local[\(localValues)]; vec4 u_tiling; };
    layout(std140) uniform Nearby { uvec4 u_tiles[\(RealityFrame.maximumTiles / 4)]; uvec4 u_nearby[\(RealityFrame.maximumNearby / 16)]; };

    """
    static let localValues = RealityFrame.maximumLocalLights * 4

    /// How a mesh's vertices come to stand in their entity's space.
    struct Way: Hashable {
        /// Whether it is drawn many times at once.
        var isInstanced: Bool
        /// How many joints may move a vertex: none, 4 or 8.
        var joints = 0
        /// What a posed vertex's place is read for.
        var lacks: LackingValues = []

        /// For a pass that reads nothing but places.
        var placesOnly: Way { Way(isInstanced: isInstanced, joints: joints) }
    }

    /// Three rows of four numbers a joint, 256 joints a row of texels.
    static let jointsAcross = 256

    /// A vertex's place, normal and bitangent in its entity's space: the
    /// mesh's own or, drawn many times at once, one copy's, and before that as
    /// its joints have it. Each `main` begins with `port_ready()`.
    static func placing(_ way: Way) -> String {
        let place = "layout(location = \(Location.position.rawValue)) in vec3 a_position;\n"
        let copied = place + (way.isInstanced ? """
        \(way.joints == 0 ? "layout(location = \(Location.instance.rawValue)) in mat4x3 a_instance;" : """
        layout(location = \(Location.instance.rawValue)) in vec4 a_instance0;
        layout(location = \(Location.instance.rawValue + 1)) in vec3 a_instance1;
        layout(location = \(Location.instance.rawValue + 2)) in vec3 a_instance2;
        layout(location = \(Location.instance.rawValue + 3)) in vec3 a_instance3;
        #define a_instance mat4x3(a_instance0.xyz, a_instance1, a_instance2, a_instance3)
        """)
        vec4 port_stood(vec3 p) { return vec4(a_instance * vec4(p, 1.0), 1.0); }
        // By the inverse transposed, but for its size.
        vec3 port_turned(vec3 n) {
            mat4x3 at = a_instance;
            vec3 x = at[0], y = at[1], z = at[2], yz = cross(y, z);
            return (yz * n.x + cross(z, x) * n.y + cross(x, y) * n.z) * sign(dot(x, yz));
        }
        vec3 port_carried(vec3 b) { return mat3(a_instance) * b; }

        """ : """
        #define port_stood(p) vec4(p, 1.0)
        #define port_turned(n) (n)
        #define port_carried(b) (b)

        """)
        guard way.joints > 0 else { return copied + """
        #define port_ready()
        #define port_posed(p) (p)
        #define port_normal_posed(n) (n)

        """ }
        // The largest weights come first, and few vertices have many.
        func joint(_ index: Int) -> String {
            let (joints, weights) = index < 4 ? ("a_joints", "a_weights") : ("a_moreJoints", "a_moreWeights"), axis = "\(joints).\(Array("xyzw")[index % 4])", weight = "\(weights).\(Array("xyzw")[index % 4])"
            return index == 0 ? "port_bones = port_joint(first, \(axis)) * \(weight);" : "    if (\(weight) != 0.0) { port_bones += port_joint(first, \(axis)) * \(weight);"
        }
        return copied + """
        layout(location = \(Location.joints.rawValue)) in vec4 a_joints;
        layout(location = \(Location.weights.rawValue)) in vec4 a_weights;
        \(way.joints > 4 ? "layout(location = \(Location.moreJoints.rawValue)) in vec4 a_moreJoints;\nlayout(location = \(Location.moreWeights.rawValue)) in vec4 a_moreWeights;" : "")
        uniform highp sampler2D u_joints;
        // Where its joints begin, or -1 where each copy says.
        uniform int u_pose;
        mat3x4 port_joint(int first, float joint) {
            int at = first + int(joint);
            ivec2 texel = ivec2((at % \(jointsAcross)) * 3, at / \(jointsAcross));
            return mat3x4(texelFetch(u_joints, texel, 0), texelFetch(u_joints, texel + ivec2(1, 0), 0), texelFetch(u_joints, texel + ivec2(2, 0), 0));
        }
        mat3x4 port_bones;
        void port_ready() {
            int first = \(way.isInstanced ? "u_pose < 0 ? int(a_instance0.w) : u_pose" : "u_pose");
            \((0..<way.joints).map(joint).joined(separator: "\n    "))
            \(String(repeating: "}", count: way.joints - 1))
        }
        vec3 port_posed(vec3 p) { return vec4(p, 1.0) * port_bones; }
        vec3 port_direction(vec3 v) { float size = dot(v, v); return size > 0.0 ? v * inversesqrt(size) : vec3(0.0); }
        // As Apple's: by the joints' own turns and scales, not their inverses.
        vec3 port_normal_posed(vec3 n) { return \(way.lacks.contains(.normals) ? "port_posed(a_position)" : "port_direction(vec4(n, 0.0) * port_bones)"); }
        vec3 port_tangent_posed(vec3 t, vec3 n) {
            t = vec4(t, 0.0) * port_bones;
            return port_direction(t - n * dot(n, t));
        }
        // From the posed normal, and the mesh's own tangent.
        vec3 port_across_posed(vec3 n, vec3 t) { return cross(n, port_tangent_posed(t, n)); }

        """
    }

    static func vertex(_ way: Way) -> String { header + blocks + placing(way) + """
    layout(location = 1) in vec3 a_normal;
    out vec3 v_position;
    out vec3 v_normal;
    invariant gl_Position;
    void main() {
        port_ready();
        vec4 world = u_world * port_stood(port_posed(a_position));
        v_position = world.xyz;
        v_normal = u_normal * port_turned(port_normal_posed(a_normal));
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
    static func shadow(hasSpots: Bool) -> String { """
    uniform mediump sampler2DArrayShadow u_shadows;
    mediump float port_through(int map, vec3 G, mediump float GL) {
        const float size = \(Float(RealityFrame.shadowTexels));
        const float rim = \(Float(RealityFrame.shadowTexels - RealityFrame.shadowCover) / 2);
        const mediump vec3 weights = vec3(0.033, 0.2458, 0.4424);
        // Off its own surface, and further at a slant.
        \(hasSpots ? """
    // A spot light's map is of a view that widens, by 1 for each metre.
        vec4 way = u_shadowOffsets[map];
        vec3 from = v_position + G * ((way.x + way.y * (u_shadowPlaces[map] * vec4(v_position, 1.0)).w) * mix(4.601, 1.0629, max(GL, 0.3)));
        vec4 seen = u_shadowPlaces[map] * vec4(from, 1.0);
        vec3 place = seen.xyz / seen.w;
        // No shadows past what the map covers. A spot light's covers it all.
        bool isQuarter = way.w >= 0.0;
        if (!isQuarter && (any(lessThan(place.xy, vec2(rim))) || any(greaterThanEqual(place.xy, vec2(size - rim))))) return 1.0;
    """ : """
    vec3 from = v_position + G * (u_shadowOffsets[map].x * mix(4.601, 1.0629, max(GL, 0.3)));
        vec3 place = (u_shadowPlaces[map] * vec4(from, 1.0)).xyz;
        // No shadows past what the map covers.
        if (any(lessThan(place.xy, vec2(rim))) || any(greaterThanEqual(place.xy, vec2(size - rim)))) return 1.0;
    """)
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
        \(hasSpots ? """
    // Beside its quarter is another light's.
        if (isQuarter) {
            const float half1 = 0.5 / size;
            vec2 corner = vec2(int(way.w) & 1, int(way.w) >> 1) * 0.5;
            atX = clamp(atX, corner.x + half1, corner.x + 0.5 - half1);
            atY = clamp(atY, corner.y + half1, corner.y + 0.5 - half1);
        }
        mediump vec3 wide = vec3(x.x
    """ : "mediump vec3 wide = vec3(x.x"), middle, x.y), high = vec3(y.x, middle, y.y);
        float layer = \(hasSpots ? "way.z" : "float(map)");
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

    """ }

    /// What one light adds, `through` of its `color` getting there from `L`.
    private static func shine(_ color: String) -> String { """
        vec3 H = L + V;
            float size = inversesqrt(dot(H, H));
            H *= size;
            float NH = clamp((NL + NV) * size, 1e-3, 1.0);
            mediump float VH = clamp(dot(V, H), 0.0, 1.0);
            // Hammon's diffuse, for GGX.
            mediump float facing = 0.5 + 0.5 * dot(L, V), half0 = NH;
            mediump float rough = facing * (0.9 - 0.4 * facing) * ((0.5 + half0) / half0);
            mediump float flatPart = 1.05 * (1.0 - port_fifth(1.0 - NL)) * awayV;
            mediump vec3 diffuse = albedo * (mix(flatPart, rough, a) / PI * (1.0 - F0) + albedo * (0.1159 * a));
            // GGX, Smith's height-correlated masking, Schlick's Fresnel. The
            // bracket is NH² (a² − 1) + 1 without the loss near NH = 1. What
            // is turned away has Hammon's shorter form of the masking.
            vec3 NxH = cross(N, H);
            float d = dot(NxH, NxH) + NH * NH * a2;
            float masked = toEye < 0.0 ? mix(2.0 * NL * NV, NL + NV, a) : NL * maskV + NV * sqrt(NL * NL * (1.0 - a2) + a2);
            // With the light that falls there, which keeps it in bounds.
            mediump float DG = min(a2 * 0.5 * NL / (3.14159265 * d * d * masked), 16000.0);
            mediump vec3 F = F0 + (F90 - F0) * port_fifth(1.0 - VH);
            mediump vec3 color = \(color);
            mediump float falls = NL, again = texture(u_shine, vec2(NL, row)).r;
            sum += (DG * F + (diffuse + bounced * again) * falls) * through * color;
    """ }

    /// Point and spot lights.
    private static func nearbyLighting(hasShadows: Bool) -> String { """
        ivec2 tile = ivec2(gl_FragCoord.xy * u_tiling.x);
            int here = tile.y * int(u_tiling.y) + tile.x;
            uint run = u_tiles[here >> 2][here & 3];
            for (int i = int(run >> 8), end = i + int(run & 255u); i < end; i++) {
                int at = int(u_nearby[i >> 4][i >> 2 & 3] >> uint((i & 3) << 3) & 255u) * 4;
                vec4 place = u_local[at];
                vec3 way = place.xyz - v_position;
                float far2 = dot(way, way), part = far2 * place.w;
                if (part >= 1.0) continue;
                vec3 L = way * inversesqrt(max(far2, 1e-12));
                float NL = dot(N, L);
                if (NL <= 0.0) continue;
                NL = min(NL, 1.0);
                vec4 bright = u_local[at + 1], cone = u_local[at + 3];
                float edge = clamp((dot(L, u_local[at + 2].xyz) - cone.x) * cone.y, 0.0, 1.0), window = (1.0 - part * part) * edge;
                if (window <= 0.0) continue;
                mediump float through = 1.0;
                \(hasShadows ? "if (cone.z >= 0.0) through = port_through(int(cone.z), G, min(dot(G, L), 1.0));" : "")
                if (through <= 0.0) continue;
                // As near as a centimetre.
                \(shine("min(bright.rgb * (window * window * min(pow(max(far2, 1e-4), bright.a), 1e30)), 64000.0)"))
            }
    """ }

    static func lighting(_ lights: Lights) -> String { (lights.areLocal ? localLights : "") + """
    uniform sampler2D u_shine;
    mediump float port_fifth(mediump float x) { mediump float x2 = x * x; return x2 * x2 * x; }
    \(skyLooks(lights.skies))    // G is the mesh's own normal, and N the one the surface has. What comes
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
        // Next to nothing straight on is nothing at a grazing angle either.
        mediump float F90 = clamp(dot(F0, vec3(16.5)), 0.0, 1.0);
        mediump vec3 albedo = base * (1.0 - metallic);
        // What leans away from the eye is seen as from its other side.
        float toEye = dot(N, V);
        V -= 2.0 * min(toEye, 0.0) * N;
        float NV = clamp(abs(toEye), 1e-3, 1.0), maskV = sqrt(NV * NV * (1.0 - a2) + a2);
        mediump float awayV = 1.0 - port_fifth(1.0 - NV);
        mediump float row = (roughness * \(Float(LightTables.roughnesses - 1)) + 0.5) / \(Float(LightTables.roughnesses));
        mediump vec2 shine = texture(u_shine, vec2(NV, row)).rg;
        // Light that bounces between facets before it leaves.
        mediump vec3 mean = (20.0 * F0 + F90) / 21.0;
        mediump vec3 bounced = mean * mean * shine.g / (1.0 - mean * (1.0 - shine.g)) * shine.r / PI;
        mediump vec3 sum = vec3(0.0);
        for (int i = 0; i < u_lightCount.x; i++) {
            vec3 L = u_lights[i * 2].xyz;
            float NL = dot(N, L);
            if (NL <= 0.0) continue;
            NL = min(NL, 1.0);
            mediump float through = 1.0;
            \(lights.haveShadows ? "if (u_lights[i * 2].w >= 0.0) through = port_through(int(u_lights[i * 2].w), G, min(dot(G, L), 1.0));" : "")
            if (through <= 0.0) continue;
        \(shine("u_lights[i * 2 + 1].rgb"))
        }\(lights.areLocal ? "\n" + nearbyLighting(hasShadows: lights.haveShadows) : "")
        \(lights.skies > 0 ? "sum += port_occlusion * port_sky(N, V, NV, roughness, a, row, F0, F90, albedo, mean, shine.g);" : "")
        return sum;
    }

    """ }

    static func litFragment(_ lights: Lights) -> String {
        header + blocks + """
    in vec3 v_position;
    in vec3 v_normal;

    """ + (lights.haveShadows ? shadow(hasSpots: lights.areLocal) : "") + (lights.skies > 0 ? "const mediump float port_occlusion = 1.0;\n" : "") + lighting(lights) + litMain
    }

    /// The most light that Apple's gives a pixel of something lit.
    static let brightest = "1000.0"

    private static let litMain = """
    out vec4 o_color;
    void main() {
        // A flattened model's may be gone, and then no light falls on it.
        float size = length(v_normal);
        vec3 N = size > 0.0 ? v_normal / size : vec3(0.0);
        if (!gl_FrontFacing) N = -N;
        vec3 V = normalize(u_camera.xyz - v_position);
        o_color = vec4(min(port_lit(u_base.rgb, u_base.a, u_emissive.a, u_finish.x, N, N, V) + u_emissive.rgb, \(brightest)), u_finish.y);
    }
    """

    static func shadowVertex(_ way: Way) -> String { header + placing(way) + """
    uniform mat4 u_place;
    void main() { port_ready(); gl_Position = u_place * port_stood(port_posed(a_position)); }
    """ }

    /// The same place to the last bit as the other vertex shaders give, for a
    /// first pass that finds what hides what.
    static func depthVertex(_ way: Way) -> String { header + blocks + placing(way) + """
    invariant gl_Position;
    void main() {
        port_ready();
        vec4 world = u_world * port_stood(port_posed(a_position));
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
    bool port_isWhole() { return all(lessThan(abs(fwidth(v_place * vec2(textureSize(u_layer, 0))) - 1.0), vec2(0.001))); }
    vec2 port_place() {
        vec2 size = vec2(textureSize(u_layer, 0));
        return port_isWhole() ? (floor(v_place * size) + 0.5) / size : v_place;
    }

    """

    /// A picture for the screen: from linear Display P3, which Apple's light is
    /// worked out in, to sRGB, which the 2D renderer and the display take the
    /// window for.
    static let present = header + place + """
    out vec4 o_color;
    void main() {
        // Not through the filter where nothing is stretched, for a phone's still
        // lets a 256th of the next texel in.
        ivec2 texel = ivec2(v_place * vec2(textureSize(u_layer, 0)));
        vec3 p3 = port_isWhole() ? texelFetch(u_layer, texel, 0).rgb : texture(u_layer, v_place).rgb;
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
