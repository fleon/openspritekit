#if SPRITEKIT_SHIM
import RealityKitShim

// Light from an environment: how a surface is lit by it, and how the pictures
// it is lit by are made (`Docs/RealityKit.md`, "Light from an environment").
nonisolated extension Shaders {
    /// What a mirror shows of the first and the second environment, the light
    /// that falls on a surface from each, and the numbers for all of them. Past
    /// every texture of a surface's own.
    static let skyUnits: [(name: String, unit: Int32)] = {
        let first = modifierUnit(of: .baseColor) + Int32(TextureSlot.allCases.count)
        return [("u_skyShine0", first), ("u_skyLight0", first + 1), ("u_skyShine1", first + 2), ("u_skyLight1", first + 3), ("u_skyTable", first + 4)]
    }()

    static func skyLooks(_ count: Int) -> String {
        guard count > 0 else { return "" }
        func both(_ name: String, _ look: (Int) -> String) -> String {
            let parts = (0..<count).map(look).joined(separator: " + ")
            // Of two, one may be taken away more than the other gives.
            return "mediump vec3 \(name) = clamp(\(parts), 0.0, 64000.0);"
        }
        return (0..<count).map { "uniform mediump samplerCube u_skyShine\($0), u_skyLight\($0);\n" }.joined() + """
        uniform sampler2D u_skyTable;
        uniform mat3 u_skyTurn;
        // How much there is of each, and its last level.
        uniform vec4 u_skyParts;
        // `mean` and `back` are of the light that bounces between facets.
        mediump vec3 port_sky(vec3 N, vec3 V, float NV, mediump float roughness, mediump float a, mediump float row, mediump vec3 F0, mediump float F90, mediump vec3 albedo, mediump vec3 mean, mediump float back) {
            // What is rough reflects more of what is above it, and sends more
            // of what falls from the eye's side back at a grazing angle
            // (Lagarde and de Rousiers's fits).
            float turned = (1.0 - a) * (sqrt(1.0 - a) + a), leaning = max(0.0, (1.0 - 2.0 * NV) * (0.755868 - 0.511705 * roughness) * roughness);
            vec3 up = u_skyTurn * mix(N, V, leaning), way = u_skyTurn * mix(N, 2.0 * NV * N - V, turned);
            \(both("shine") { "textureLod(u_skyShine\($0), way, roughness * u_skyParts.\(["y", "w"][$0])).rgb * u_skyParts.\(["x", "z"][$0])" })
            \(both("light") { "texture(u_skyLight\($0), up).rgb * u_skyParts.\(["x", "z"][$0])" })
            mediump vec4 part = texture(u_skyTable, vec2(NV, row));
            return shine * (F0 * part.r + F90 * part.g)
                + light * (mean * mean * back / (1.0 - mean * (1.0 - back)) * part.a + albedo * (part.b * (1.0 - F0) + albedo * (0.36 * a)));
        }

        """
    }

    // MARK: Making them

    /// How many ways one texel looks. A shader is sure of 224 vectors.
    static let skyWays = 128

    /// Which way each texel of a cube's face looks. Its first row is the first
    /// in memory, as in what a game sends.
    private static let skyFace = """
    uniform mat3 u_face;
    uniform float u_size;
    out vec4 o_color;
    vec3 port_way(vec2 at) { return u_face * vec3(at / u_size * 2.0 - 1.0, 1.0); }

    """

    /// A face of the picture everything else is made from.
    static func skySource(isSheet: Bool) -> String {
        header + skyFace + (isSheet ? """
        uniform highp sampler2D u_from;
        // To linear Display P3 from sRGB, whose curve the sampler undoes.
        const mat3 toP3 = mat3(0.822462, 0.0331942, 0.0170826, 0.177538, 0.9668058, 0.0723974, 0.0, 0.0, 0.91052);
        void main() {
            vec3 sum = vec3(0.0);
            // A sheet's texels are smaller, and near the poles much narrower.
            for (int i = 0; i < 16; i++) {
                vec3 way = normalize(port_way(floor(gl_FragCoord.xy) + (vec2(i & 3, i >> 2) + 0.5) / 4.0));
                sum += textureLod(u_from, vec2(0.5 + atan(way.x, -way.z) / 6.28318531, acos(clamp(way.y, -1.0, 1.0)) / 3.14159265), 0.0).rgb;
            }
            o_color = vec4(toP3 * (sum / 16.0), 1.0);
        }
        """ : """
        uniform highp samplerCube u_from;
        void main() { o_color = vec4(clamp(textureLod(u_from, port_way(gl_FragCoord.xy), 0.0).rgb, 0.0, 65504.0), 1.0); }
        """)
    }

    /// One of its blurred copies: the mean of what is seen so many ways round
    /// each texel's own, as long as each counts, in a level as coarse as they
    /// are far apart.
    static let skyBlur = header + skyFace + """
    uniform highp samplerCube u_from;
    uniform vec4 u_ways[\(skyWays)];
    uniform int u_count;
    void main() {
        vec3 N = normalize(port_way(gl_FragCoord.xy));
        vec3 T = normalize(cross(abs(N.y) < 0.99 ? vec3(0.0, 1.0, 0.0) : vec3(1.0, 0.0, 0.0), N)), B = cross(N, T);
        vec3 sum = vec3(0.0);
        float all = 0.0;
        for (int i = 0; i < u_count; i++) {
            vec4 way = u_ways[i];
            float counts = length(way.xyz);
            sum += textureLod(u_from, T * way.x + B * way.y + N * way.z, way.w).rgb * counts;
            all += counts;
        }
        o_color = vec4(sum / all, 1.0);
    }
    """

    /// The light that falls on a surface facing each texel's way: every texel of
    /// a small level, by how much of what is seen it takes up and how high it
    /// stands. Any fewer would show, since the eye follows it over large faces.
    static let skyFall = header + skyFace + """
    uniform highp samplerCube u_from;
    uniform mat3 u_faces[6];
    uniform int u_count, u_level;
    void main() {
        vec3 N = normalize(port_way(gl_FragCoord.xy)), sum = vec3(0.0);
        float all = 0.0;
        for (int face = 0; face < 6; face++) {
            for (int i = 0; i < u_count * u_count; i++) {
                vec3 way = u_faces[face] * vec3((vec2(i % u_count, i / u_count) + 0.5) / float(u_count) * 2.0 - 1.0, 1.0);
                float far = dot(way, way), counts = max(dot(N, way), 0.0) / (far * far);
                sum += textureLod(u_from, way, float(u_level)).rgb * counts;
                all += counts;
            }
        }
        o_color = vec4(sum / all, 1.0);
    }
    """
}
#endif
