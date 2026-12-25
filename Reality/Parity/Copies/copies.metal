#include "../../Metal/MeshCopies.h"
using namespace metal;

// Two texels a copy: its place and turn, then its colour and how far it leans.
static void reedAt(realitykit::geometry_parameters params, uint copy) {
    auto geometry = params.geometry();
    auto crowd = params.textures().custom();
    uint row = uint(params.uniforms().custom_parameter().x + 0.5);
    float4 stands = float4(crowd.read(uint2(copy * 2, row))), looks = float4(crowd.read(uint2(copy * 2 + 1, row)));
    float3 at = geometry.model_position(), normal = geometry.normal();
    float s = sin(stands.w), c = cos(stands.w);
    at.x += looks.a * at.y * at.y;
    at = float3(at.x * c + at.z * s, at.y, at.z * c - at.x * s) + stands.xyz;
    geometry.set_model_position_offset(at - geometry.model_position());
    geometry.set_normal(normalize(float3(normal.x * c + normal.z * s, normal.y, normal.z * c - normal.x * s)));
    geometry.set_custom_attribute(float4(looks.rgb, 1.0));
}
MESH_COPIES(reed)

[[visible]] void ground(realitykit::geometry_parameters params) { params.geometry().set_custom_attribute(float4(0.6, 0.5, 0.4, 1.0)); }

[[visible]] void painted(realitykit::surface_parameters params) {
    params.surface().set_base_color(half3(params.geometry().custom_attribute().rgb * (0.6 + 0.4 * params.geometry().uv0().y)));
    params.surface().set_roughness(0.7);
}
[[visible]] void smoke(realitykit::surface_parameters params) {
    params.surface().set_base_color(half3(params.geometry().custom_attribute().rgb));
    params.surface().set_opacity(0.4);
}
