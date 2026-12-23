#include <metal_stdlib>
#include <RealityKit/RealityKit.h>
using namespace metal;

// A half sphere's normals over a flat plane: one picture is every angle of
// view at once. Roughness, metallic and specular in the custom value; the
// base colour in a texture, which no colour space touches.
[[visible]] void sweep(realitykit::surface_parameters params) {
    constexpr sampler nearest(filter::nearest);
    float2 q = params.geometry().uv0() * 2 - 1;
    float4 look = params.uniforms().custom_parameter();
    auto surface = params.surface();
    if (dot(q, q) > 0.998) {
        surface.set_base_color(0);
        surface.set_specular(0);
        return;
    }
    surface.set_normal(float3(q, sqrt(1 - dot(q, q))));
    surface.set_base_color(half3(params.textures().custom().sample(nearest, float2(0.5)).r));
    surface.set_roughness(look.x);
    surface.set_metallic(look.y);
    surface.set_specular(look.z);
}

// Light of its own and nothing else, for the tone curve.
[[visible]] void glow(realitykit::surface_parameters params) {
    auto surface = params.surface();
    surface.set_base_color(0);
    surface.set_specular(0);
    surface.set_emissive_color(half3(params.uniforms().custom_parameter().xyz));
}
