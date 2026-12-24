import Foundation
#if SPRITEKIT_SHIM
import RealityKitShim
#else
import AppKit
import Metal
import RealityKit
#endif

/// The scenes' own shaders, written twice as a game's are: in Metal for Apple
/// and in GLSL for the port.
@MainActor enum ShaderPairs {
    static let library: any MTLLibrary = {
        guard let device = MTLCreateSystemDefaultDevice() else { fatalError("no device") }
        do {
            #if SPRITEKIT_SHIM
            return try device.makeLibrary(source: glsl, options: nil)
            #else
            return try device.makeLibrary(source: withRealityKit(metal), options: nil)
            #endif
        } catch { fatalError("the scenes' shaders: \(error)") }
    }()

    static func material(_ name: String, modifier: String? = nil, _ value: SIMD4<Float> = SIMD4(), lit: Bool = true, _ change: (inout CustomMaterial) -> Void = { _ in }) throws -> CustomMaterial {
        var material = try CustomMaterial(surfaceShader: .init(named: name, in: library), geometryModifier: modifier.map { .init(named: $0, in: library) }, lightingModel: lit ? .lit : .unlit)
        material.custom.value = value
        change(&material)
        return material
    }

    #if SPRITEKIT_SHIM
    private static let glsl = """
    void nothing() {}

    // All that a material says, passed on.
    void passed() {
        surface_set_base_color(half3(material_constants_base_color_tint()));
        surface_set_emissive_color(half3(material_constants_emissive_color()));
        surface_set_roughness(half(material_constants_roughness_scale()));
        surface_set_metallic(half(material_constants_metallic_scale()));
        surface_set_specular(half(material_constants_specular_scale()));
    }

    // Values past their ends.
    void beyond() {
        float4 c = uniforms_custom_parameter();
        surface_set_base_color(half3(c.x, 0.4, 0.3));
        surface_set_roughness(half(c.y));
        surface_set_metallic(half(c.z));
        surface_set_specular(half(c.w));
        surface_set_emissive_color(half3(0.0, c.x - 1.0, 0.0));
    }

    // Waves for a normal map, and a normal of the shader's own.
    void waves() {
        float4 c = uniforms_custom_parameter();
        float2 uv = geometry_uv0();
        surface_set_normal(float3(sin(uv.x * c.x) * c.y, cos(uv.y * c.x) * c.z, 1.0));
        surface_set_base_color(half3(0.8, 0.6, 0.4));
        surface_set_roughness(half(c.w));
        surface_set_specular(half(0.5));
    }

    // What one accessor answers, brought into what a picture shows.
    void reading() {
        int k = int(uniforms_custom_parameter().x);
        float3 v = float3(0.0);
        if (k == 0) v = geometry_normal();
        if (k == 1) v = geometry_tangent();
        if (k == 2) v = geometry_bitangent();
        if (k == 3) v = geometry_view_direction();
        if (k == 4) v = geometry_model_position();
        if (k == 5) v = geometry_world_position();
        if (k == 6) v = float3(geometry_uv0(), geometry_uv1().x);
        if (k == 7) v = float3(geometry_uv1(), geometry_uv2().x);
        if (k == 8) v = geometry_uv2().yzw;
        if (k == 9) v = geometry_color().rgb;
        if (k == 10) v = geometry_color().aaa;
        if (k == 11) v = geometry_screen_position().xyz / float3(300.0, 300.0, 1.0);
        if (k == 12) v = (uniforms_model_to_world() * float4(1.0, 0.5, 0.2, 1.0)).xyz;
        if (k == 13) v = (uniforms_model_to_view() * float4(1.0, 0.5, 0.2, 1.0)).xyz * 0.2;
        if (k == 14) v = (uniforms_world_to_view() * float4(1.0, 0.5, 0.2, 1.0)).xyz * 0.2;
        if (k == 15) v = (uniforms_view_to_projection() * float4(1.0, 0.5, -3.0, 1.0)).xyz;
        if (k == 16) v = (uniforms_projection_to_view() * float4(0.1, 0.2, 0.9, 1.0)).xyz * 0.2;
        if (k == 17) v = surface_normal();
        if (k == 18) v = float3(surface_roughness(), surface_metallic(), surface_specular());
        if (k == 19) v = float3(surface_ambient_occlusion(), surface_opacity(), surface_base_color().r);
        if (k == 20) v = float3(material_constants_opacity_scale(), material_constants_opacity_threshold(), material_constants_roughness_scale());
        if (k == 21) v = dfdx(geometry_world_position()) * 20.0;
        if (k == 22) v = dfdy(geometry_world_position()) * 20.0;
        if (k == 23) v = float3(unpack_normal(half3(0.7, 0.6, 0.9)));
        surface_set_emissive_color(half3(v * 0.25 + 0.5));
    }

    // What a texture's slot holds.
    void slot() {
        int k = int(uniforms_custom_parameter().x);
        float2 uv = geometry_uv0();
        half4 v = half4(0.0);
        if (k == 0) v = texture(textures_base_color, uv);
        if (k == 1) v = texture(textures_emissive_color, uv);
        if (k == 2) v = texture(textures_roughness, uv);
        if (k == 3) v = texture(textures_metallic, uv);
        if (k == 4) v = texture(textures_specular, uv);
        if (k == 5) v = texture(textures_normal, uv);
        if (k == 6) v = texture(textures_ambient_occlusion, uv);
        if (k == 7) v = texture(textures_opacity, uv);
        surface_set_emissive_color(v.rgb * (0.5 + 0.5 * v.a));
    }

    #pragma sampler custom nearest repeat
    void nearest() { surface_set_emissive_color(texture(textures_custom, geometry_uv0() * uniforms_custom_parameter().x).rgb); }
    #pragma sampler custom linear clamp_to_edge
    void clamped() { surface_set_emissive_color(texture(textures_custom, geometry_uv0() * uniforms_custom_parameter().x).rgb); }
    #pragma sampler custom linear mirrored_repeat
    void mirrored() { surface_set_emissive_color(texture(textures_custom, geometry_uv0() * uniforms_custom_parameter().x).rgb); }
    #pragma sampler custom linear repeat mip_linear
    void smaller() { surface_set_emissive_color(texture(textures_custom, geometry_uv0() * uniforms_custom_parameter().x).rgb); }
    #pragma sampler custom linear repeat mip_nearest
    void smallerSharply() { surface_set_emissive_color(texture(textures_custom, geometry_uv0() * uniforms_custom_parameter().x).rgb); }
    void level() { surface_set_emissive_color(textureLod(textures_custom, geometry_uv0(), uniforms_custom_parameter().x).rgb); }

    void holes() {
        float2 uv = fract(geometry_uv0() * uniforms_custom_parameter().x) - 0.5;
        if (dot(uv, uv) < 0.09) discard_fragment();
        surface_set_base_color(half3(0.8, 0.5, 0.3));
        surface_set_roughness(half(0.7));
    }

    void occluded() {
        surface_set_base_color(half3(material_constants_base_color_tint()));
        surface_set_roughness(half(uniforms_custom_parameter().x));
        surface_set_metallic(half(uniforms_custom_parameter().y));
        surface_set_ambient_occlusion(half(geometry_uv0().y));
    }

    // What is under a half shows nowhere.
    void hiding() {
        passed();
        if (surface_opacity() < 0.5) discard_fragment();
    }

    void fading() {
        passed();
        surface_set_opacity(half(geometry_uv0().x));
    }

    // Lit by a ramp, a row of colours changed as time goes by.
    #pragma sampler custom linear clamp_to_edge
    void ramp() {
        float facing = dot(geometry_normal(), normalize(uniforms_custom_parameter().xyz)) * 0.5 + 0.5;
        surface_set_emissive_color(texture(textures_custom, float2(facing, 0.5)).rgb);
    }

    // Geometry modifiers. This one tells what one accessor answers.
    void tells() {
        int k = int(uniforms_custom_parameter().x);
        float4 v = float4(0.0);
        if (k == 0) v.xyz = geometry_normal();
        if (k == 1) v.xyz = geometry_bitangent();
        if (k == 2) v = geometry_color();
        if (k == 3) v = float4(geometry_uv0(), geometry_uv1());
        if (k == 4) v = geometry_uv2();
        if (k == 5) v = geometry_custom_attribute();
        if (k == 6) v.xyz = geometry_model_position();
        if (k == 7) v.xyz = geometry_world_position();
        if (k == 8) v.xyz = geometry_model_position_offset() + geometry_world_position_offset();
        if (k == 9) { geometry_set_model_position_offset(float3(0.1, 0.2, 0.3)); v.xyz = geometry_model_position() + geometry_model_position_offset() * 3.0; }
        if (k == 10) { geometry_set_world_position_offset(float3(0.1, 0.2, 0.3)); v.xyz = geometry_model_position_offset(); }
        if (k == 11) { geometry_set_model_position_offset(float3(0.1, 0.05, 0.1)); v.xyz = geometry_world_position_offset(); }
        if (k == 12) v.xyz = float3(float(geometry_instance_id()), float(geometry_vertex_id()) * 0.5, 0.0);
        if (k == 13) v = uniforms_model_to_world() * float4(0.3, 0.2, 0.1, 1.0);
        if (k == 14) v = uniforms_world_to_model() * float4(0.3, 0.2, 0.1, 1.0) * 0.2;
        if (k == 15) v.xyz = uniforms_normal_to_world() * float3(0.3, 0.2, 0.1);
        if (k == 16) v = uniforms_model_to_view() * float4(0.3, 0.2, 0.1, 1.0) * 0.2;
        if (k == 17) v = uniforms_view_to_projection() * float4(0.3, 0.2, -3.0, 1.0);
        if (k == 18) v = uniforms_projection_to_view() * float4(0.3, 0.2, 0.9, 1.0) * 0.1;
        if (k == 19) v = float4(material_constants_base_color_tint(), material_constants_roughness_scale());
        if (k == 20) v = float4(material_constants_metallic_scale(), material_constants_specular_scale(), material_constants_opacity_scale(), material_constants_opacity_threshold());
        if (k == 21) v.xyz = float3(material_constants_emissive_color());
        if (k == 22) v = float4(textureLod(textures_custom, float2(0.3, 0.6), 0.0));
        if (k == 23) v = uniforms_custom_parameter() * 0.1;
        if (k == 24) { geometry_set_normal(float3(0.0, 0.0, 3.0)); v.xyz = geometry_normal(); }
        if (k == 25) { geometry_set_bitangent(float3(0.0, 1.5, 0.0)); v.xyz = geometry_bitangent(); }
        if (k == 26) { geometry_set_color(float4(1.6, -1.0, 0.5, 0.25)); v = geometry_color(); }
        if (k == 27) { geometry_set_uv0(float2(1.5, -1.0)); geometry_set_uv1(float2(0.4, 0.2)); v = float4(geometry_uv0(), geometry_uv1()); }
        if (k == 28) { geometry_set_uv2(float4(1.0, -1.0, 0.5, 0.0)); v = geometry_uv2(); }
        if (k == 29) v = float4(textureLod(textures_base_color, geometry_uv0(), 0.0));
        if (k == 30) v = float4(textureLod(textures_normal, geometry_uv0(), 0.0));
        if (k == 31) v.xyz = float3(unpack_normal(half3(0.7, 0.6, 0.9)));
        // Of a mesh without them.
        if (k == 33) v.xyz = geometry_bitangent();
        if (k == 34) v = geometry_color();
        if (k == 35) v = float4(geometry_uv1(), geometry_uv2().zw);
        geometry_set_custom_attribute(v);
    }

    void told() { surface_set_emissive_color(half3((geometry_custom_attribute().xyz + geometry_custom_attribute().w * 0.3) * 0.25 + 0.5)); }

    void leaves() {}

    void sets() {
        geometry_set_model_position_offset(float3(0.05, 0.1, 0.2));
        geometry_set_normal(float3(0.4, 0.6, 1.8));
        geometry_set_bitangent(float3(0.3, 2.0, 0.1));
        geometry_set_color(float4(1.5, -1.0, 0.5, 0.25));
        geometry_set_uv0(geometry_uv0().yx * 0.7);
        geometry_set_uv1(float2(0.9, 0.1));
        geometry_set_uv2(float4(1.0, -0.5, 0.3, 0.2));
        geometry_set_custom_attribute(float4(-1.0, 1.4, 0.5, 1.0));
    }

    void moves() { geometry_set_model_position_offset(uniforms_custom_parameter().xyz); }
    void pushes() { geometry_set_world_position_offset(uniforms_custom_parameter().xyz); }

    // The higher the further, by where it stands.
    void leans() {
        float4 c = uniforms_custom_parameter();
        float3 at = geometry_model_position();
        float up = max(at.y + 0.5, 0.0), by = c.y * (0.6 + 0.4 * sin(uniforms_model_to_world()[3].x * c.z * 4.0));
        geometry_set_model_position_offset(float3(by * up * up, 0.0, 0.0));
        geometry_set_normal(geometry_normal() - float3(0.0, 2.0 * by * up * geometry_normal().x, 0.0));
    }

    #pragma sampler custom nearest repeat
    void swells() { geometry_set_model_position_offset(geometry_normal() * textureLod(textures_custom, geometry_uv0(), 0.0).r * uniforms_custom_parameter().x * (uniforms_custom_parameter().x > 1.0 ? 0.1 : 1.0)); }

    void byEye() {
        int k = int(uniforms_custom_parameter().x);
        float v = 0.0;
        if (k == 0) v = uniforms_model_to_view()[3][2] * -0.04;
        if (k == 1) v = uniforms_view_to_projection()[1][1] * 2.0;
        if (k == 2) v = (uniforms_view_to_projection() * uniforms_model_to_view() * float4(geometry_model_position(), 1.0)).z * 0.7;
        if (k == 3) v = uniforms_projection_to_view()[1][1] * 0.1;
        geometry_set_model_position_offset(float3(0.0, 0.0, v));
    }

    void cutsByEye() {
        int k = int(uniforms_custom_parameter().x);
        if (k == 1 && uniforms_view_to_projection()[1][1] > 0.2) discard_fragment();
        if (k == 2 && geometry_view_direction().x > 0.0) discard_fragment();
        if (k == 3 && fract(geometry_view_direction().y * 40.0) > 0.5) discard_fragment();
        passed();
    }
    """
    #else
    private static let metal = """
    #include <metal_stdlib>
    #include <RealityKit/RealityKit.h>
    using namespace metal;
    using parameters = realitykit::surface_parameters;
    using geometry_parameters = realitykit::geometry_parameters;

    [[visible]] void nothing(parameters p) {}

    // No visible function calls another.
    static void pass(parameters p) {
        auto s = p.surface();
        auto m = p.material_constants();
        s.set_base_color(half3(m.base_color_tint()));
        s.set_emissive_color(half3(m.emissive_color()));
        s.set_roughness(half(m.roughness_scale()));
        s.set_metallic(half(m.metallic_scale()));
        s.set_specular(half(m.specular_scale()));
    }
    [[visible]] void passed(parameters p) { pass(p); }

    [[visible]] void beyond(parameters p) {
        auto s = p.surface();
        float4 c = p.uniforms().custom_parameter();
        s.set_base_color(half3(c.x, 0.4, 0.3));
        s.set_roughness(half(c.y));
        s.set_metallic(half(c.z));
        s.set_specular(half(c.w));
        s.set_emissive_color(half3(0.0, c.x - 1.0, 0.0));
    }

    [[visible]] void waves(parameters p) {
        auto s = p.surface();
        float4 c = p.uniforms().custom_parameter();
        float2 uv = p.geometry().uv0();
        s.set_normal(float3(sin(uv.x * c.x) * c.y, cos(uv.y * c.x) * c.z, 1.0));
        s.set_base_color(half3(0.8, 0.6, 0.4));
        s.set_roughness(half(c.w));
        s.set_specular(half(0.5));
    }

    [[visible]] void reading(parameters p) {
        auto g = p.geometry();
        auto s = p.surface();
        auto u = p.uniforms();
        auto m = p.material_constants();
        int k = int(u.custom_parameter().x);
        float3 v = float3(0.0);
        if (k == 0) v = g.normal();
        if (k == 1) v = g.tangent();
        if (k == 2) v = g.bitangent();
        if (k == 3) v = g.view_direction();
        if (k == 4) v = g.model_position();
        if (k == 5) v = g.world_position();
        if (k == 6) v = float3(g.uv0(), g.uv1().x);
        if (k == 7) v = float3(g.uv1(), g.uv2().x);
        if (k == 8) v = g.uv2().yzw;
        if (k == 9) v = g.color().rgb;
        if (k == 10) v = g.color().aaa;
        if (k == 11) v = g.screen_position().xyz / float3(300.0, 300.0, 1.0);
        if (k == 12) v = (u.model_to_world() * float4(1.0, 0.5, 0.2, 1.0)).xyz;
        if (k == 13) v = (u.model_to_view() * float4(1.0, 0.5, 0.2, 1.0)).xyz * 0.2;
        if (k == 14) v = (u.world_to_view() * float4(1.0, 0.5, 0.2, 1.0)).xyz * 0.2;
        if (k == 15) v = (u.view_to_projection() * float4(1.0, 0.5, -3.0, 1.0)).xyz;
        if (k == 16) v = (u.projection_to_view() * float4(0.1, 0.2, 0.9, 1.0)).xyz * 0.2;
        if (k == 17) v = s.normal();
        if (k == 18) v = float3(s.roughness(), s.metallic(), s.specular());
        if (k == 19) v = float3(s.ambient_occlusion(), s.opacity(), s.base_color().r);
        if (k == 20) v = float3(m.opacity_scale(), m.opacity_threshold(), m.roughness_scale());
        if (k == 21) v = dfdx(g.world_position()) * 20.0;
        if (k == 22) v = dfdy(g.world_position()) * 20.0;
        if (k == 23) v = float3(realitykit::unpack_normal(half3(0.7, 0.6, 0.9)));
        s.set_emissive_color(half3(v * 0.25 + 0.5));
    }

    [[visible]] void slot(parameters p) {
        constexpr sampler plain;
        auto t = p.textures();
        int k = int(p.uniforms().custom_parameter().x);
        float2 uv = p.geometry().uv0();
        half4 v = half4(0.0);
        if (k == 0) v = t.base_color().sample(plain, uv);
        if (k == 1) v = t.emissive_color().sample(plain, uv);
        if (k == 2) v = t.roughness().sample(plain, uv);
        if (k == 3) v = t.metallic().sample(plain, uv);
        if (k == 4) v = t.specular().sample(plain, uv);
        if (k == 5) v = t.normal().sample(plain, uv);
        if (k == 6) v = t.ambient_occlusion().sample(plain, uv);
        if (k == 7) v = t.opacity().sample(plain, uv);
        p.surface().set_emissive_color(v.rgb * (0.5h + 0.5h * v.a));
    }

    #define SAMPLED(name, ...) \\
        [[visible]] void name(parameters p) { \\
            constexpr sampler how(__VA_ARGS__); \\
            p.surface().set_emissive_color(p.textures().custom().sample(how, p.geometry().uv0() * p.uniforms().custom_parameter().x).rgb); \\
        }
    SAMPLED(nearest, filter::nearest, address::repeat)
    SAMPLED(clamped, filter::linear, address::clamp_to_edge)
    SAMPLED(mirrored, filter::linear, address::mirrored_repeat)
    SAMPLED(smaller, filter::linear, address::repeat, mip_filter::linear)
    SAMPLED(smallerSharply, filter::linear, address::repeat, mip_filter::nearest)
    [[visible]] void level(parameters p) {
        constexpr sampler how(filter::linear, address::repeat, mip_filter::nearest);
        p.surface().set_emissive_color(p.textures().custom().sample(how, p.geometry().uv0(), metal::level(p.uniforms().custom_parameter().x)).rgb);
    }

    [[visible]] void holes(parameters p) {
        float2 uv = fract(p.geometry().uv0() * p.uniforms().custom_parameter().x) - 0.5;
        if (dot(uv, uv) < 0.09) discard_fragment();
        p.surface().set_base_color(half3(0.8, 0.5, 0.3));
        p.surface().set_roughness(0.7h);
    }

    [[visible]] void occluded(parameters p) {
        p.surface().set_base_color(half3(p.material_constants().base_color_tint()));
        p.surface().set_roughness(half(p.uniforms().custom_parameter().x));
        p.surface().set_metallic(half(p.uniforms().custom_parameter().y));
        p.surface().set_ambient_occlusion(half(p.geometry().uv0().y));
    }

    [[visible]] void hiding(parameters p) {
        pass(p);
        if (p.surface().opacity() < 0.5) discard_fragment();
    }

    [[visible]] void fading(parameters p) {
        pass(p);
        p.surface().set_opacity(half(p.geometry().uv0().x));
    }

    [[visible]] void ramp(parameters p) {
        constexpr sampler how(filter::linear, address::clamp_to_edge);
        float facing = dot(p.geometry().normal(), normalize(p.uniforms().custom_parameter().xyz)) * 0.5 + 0.5;
        p.surface().set_emissive_color(p.textures().custom().sample(how, float2(facing, 0.5)).rgb);
    }

    // Geometry modifiers. This one tells what one accessor answers.
    [[visible]] void tells(geometry_parameters p) { constexpr sampler plain;
        int k = int(p.uniforms().custom_parameter().x);
        float4 v = float4(0.0);
        if (k == 0) v.xyz = p.geometry().normal();
        if (k == 1) v.xyz = p.geometry().bitangent();
        if (k == 2) v = p.geometry().color();
        if (k == 3) v = float4(p.geometry().uv0(), p.geometry().uv1());
        if (k == 4) v = p.geometry().uv2();
        if (k == 5) v = p.geometry().custom_attribute();
        if (k == 6) v.xyz = p.geometry().model_position();
        if (k == 7) v.xyz = p.geometry().world_position();
        if (k == 8) v.xyz = p.geometry().model_position_offset() + p.geometry().world_position_offset();
        if (k == 9) { p.geometry().set_model_position_offset(float3(0.1, 0.2, 0.3)); v.xyz = p.geometry().model_position() + p.geometry().model_position_offset() * 3.0; }
        if (k == 10) { p.geometry().set_world_position_offset(float3(0.1, 0.2, 0.3)); v.xyz = p.geometry().model_position_offset(); }
        if (k == 11) { p.geometry().set_model_position_offset(float3(0.1, 0.05, 0.1)); v.xyz = p.geometry().world_position_offset(); }
        if (k == 12) v.xyz = float3(float(p.geometry().instance_id()), float(p.geometry().vertex_id()) * 0.5, 0.0);
        if (k == 13) v = p.uniforms().model_to_world() * float4(0.3, 0.2, 0.1, 1.0);
        if (k == 14) v = p.uniforms().world_to_model() * float4(0.3, 0.2, 0.1, 1.0) * 0.2;
        if (k == 15) v.xyz = p.uniforms().normal_to_world() * float3(0.3, 0.2, 0.1);
        if (k == 16) v = p.uniforms().model_to_view() * float4(0.3, 0.2, 0.1, 1.0) * 0.2;
        if (k == 17) v = p.uniforms().view_to_projection() * float4(0.3, 0.2, -3.0, 1.0);
        if (k == 18) v = p.uniforms().projection_to_view() * float4(0.3, 0.2, 0.9, 1.0) * 0.1;
        if (k == 19) v = float4(p.material_constants().base_color_tint(), p.material_constants().roughness_scale());
        if (k == 20) v = float4(p.material_constants().metallic_scale(), p.material_constants().specular_scale(), p.material_constants().opacity_scale(), p.material_constants().opacity_threshold());
        if (k == 21) v.xyz = float3(p.material_constants().emissive_color());
        if (k == 22) v = float4(p.textures().custom().sample(plain, float2(0.3, 0.6), metal::level(0)));
        if (k == 23) v = p.uniforms().custom_parameter() * 0.1;
        if (k == 24) { p.geometry().set_normal(float3(0.0, 0.0, 3.0)); v.xyz = p.geometry().normal(); }
        if (k == 25) { p.geometry().set_bitangent(float3(0.0, 1.5, 0.0)); v.xyz = p.geometry().bitangent(); }
        if (k == 26) { p.geometry().set_color(float4(1.6, -1.0, 0.5, 0.25)); v = p.geometry().color(); }
        if (k == 27) { p.geometry().set_uv0(float2(1.5, -1.0)); p.geometry().set_uv1(float2(0.4, 0.2)); v = float4(p.geometry().uv0(), p.geometry().uv1()); }
        if (k == 28) { p.geometry().set_uv2(float4(1.0, -1.0, 0.5, 0.0)); v = p.geometry().uv2(); }
        if (k == 29) v = float4(p.textures().base_color().sample(plain, p.geometry().uv0(), metal::level(0)));
        if (k == 30) v = float4(p.textures().normal().sample(plain, p.geometry().uv0(), metal::level(0)));
        if (k == 31) v.xyz = float3(realitykit::unpack_normal(half3(0.7, 0.6, 0.9)));
        // Of a mesh without them.
        if (k == 33) v.xyz = p.geometry().bitangent();
        if (k == 34) v = p.geometry().color();
        if (k == 35) v = float4(p.geometry().uv1(), p.geometry().uv2().zw);
        p.geometry().set_custom_attribute(v);
    }

    [[visible]] void told(parameters p) { p.surface().set_emissive_color(half3((p.geometry().custom_attribute().xyz + p.geometry().custom_attribute().w * 0.3) * 0.25 + 0.5)); }

    [[visible]] void leaves(geometry_parameters p) {}

    [[visible]] void sets(geometry_parameters p) {
        p.geometry().set_model_position_offset(float3(0.05, 0.1, 0.2));
        p.geometry().set_normal(float3(0.4, 0.6, 1.8));
        p.geometry().set_bitangent(float3(0.3, 2.0, 0.1));
        p.geometry().set_color(float4(1.5, -1.0, 0.5, 0.25));
        p.geometry().set_uv0(p.geometry().uv0().yx * 0.7);
        p.geometry().set_uv1(float2(0.9, 0.1));
        p.geometry().set_uv2(float4(1.0, -0.5, 0.3, 0.2));
        p.geometry().set_custom_attribute(float4(-1.0, 1.4, 0.5, 1.0));
    }

    [[visible]] void moves(geometry_parameters p) { p.geometry().set_model_position_offset(p.uniforms().custom_parameter().xyz); }
    [[visible]] void pushes(geometry_parameters p) { p.geometry().set_world_position_offset(p.uniforms().custom_parameter().xyz); }

    // The higher the further, by where it stands.
    [[visible]] void leans(geometry_parameters p) {
        float4 c = p.uniforms().custom_parameter();
        float3 at = p.geometry().model_position();
        float up = max(at.y + 0.5, 0.0), by = c.y * (0.6 + 0.4 * sin(p.uniforms().model_to_world()[3].x * c.z * 4.0));
        p.geometry().set_model_position_offset(float3(by * up * up, 0.0, 0.0));
        p.geometry().set_normal(p.geometry().normal() - float3(0.0, 2.0 * by * up * p.geometry().normal().x, 0.0));
    }

    [[visible]] void swells(geometry_parameters p) { constexpr sampler plain(address::repeat); p.geometry().set_model_position_offset(p.geometry().normal() * p.textures().custom().sample(plain, p.geometry().uv0(), metal::level(0)).r * p.uniforms().custom_parameter().x * (p.uniforms().custom_parameter().x > 1.0 ? 0.1 : 1.0)); }

    [[visible]] void byEye(geometry_parameters p) {
        int k = int(p.uniforms().custom_parameter().x);
        float v = 0.0;
        if (k == 0) v = p.uniforms().model_to_view()[3][2] * -0.04;
        if (k == 1) v = p.uniforms().view_to_projection()[1][1] * 2.0;
        if (k == 2) v = (p.uniforms().view_to_projection() * p.uniforms().model_to_view() * float4(p.geometry().model_position(), 1.0)).z * 0.7;
        if (k == 3) v = p.uniforms().projection_to_view()[1][1] * 0.1;
        p.geometry().set_model_position_offset(float3(0.0, 0.0, v));
    }

    [[visible]] void cutsByEye(parameters p) {
        int k = int(p.uniforms().custom_parameter().x);
        if (k == 1 && p.uniforms().view_to_projection()[1][1] > 0.2) discard_fragment();
        if (k == 2 && p.geometry().view_direction().x > 0.0) discard_fragment();
        if (k == 3 && fract(p.geometry().view_direction().y * 40.0) > 0.5) discard_fragment();
        pass(p);
    }
    """
    #endif
}
