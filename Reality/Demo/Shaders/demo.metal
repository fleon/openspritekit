// The twins of `demo.glsl`, for Apple's RealityKit.
#include <metal_stdlib>
#include <RealityKit/RealityKit.h>
using namespace metal;

[[visible]] void bands(realitykit::surface_parameters params) {
    float3 place = params.geometry().model_position();
    float band = smoothstep(-0.08, 0.08, sin(place.y * 9.0 + sin(place.x * 4.0 + params.uniforms().time()) * 1.4));
    params.surface().set_base_color(half3(mix(float3(0.05, 0.12, 0.3), float3(0.95, 0.8, 0.55), band)));
    params.surface().set_roughness(mix(0.18, 0.7, band));
}

[[visible]] void post(realitykit::surface_parameters params) {
    params.surface().set_base_color(half3(0.6, 0.64, 0.79));
    params.surface().set_roughness(0.7);
}

// A geometry modifier: a flag in the wind, held where x is 0.
[[visible]] void flag(realitykit::geometry_parameters params) {
    float3 at = params.geometry().model_position();
    float phase = at.x * 4.5 + at.y - params.uniforms().time() * 5.0, loose = at.x * 0.16;
    params.geometry().set_model_position_offset(float3(0.0, -0.06 * at.x * at.x, sin(phase) * loose));
    params.geometry().set_normal(normalize(float3(-cos(phase) * loose * 4.5 - sin(phase) * 0.16, -cos(phase) * loose, 1.0)));
}

struct Post { float4 position [[position]]; float2 uv [[user(post_uv)]]; };

// From the picture to the screen: `values[0]` is the exposure, and how much
// darker the corners are.
fragment float4 grade(Post in [[stage_in]], texture2d<float> picture [[texture(0)]], constant float4 *values [[buffer(0)]]) {
    constexpr sampler smooth(filter::linear);
    float3 color = picture.sample(smooth, in.uv).rgb * values[0].x;
    float2 off = in.uv - 0.5;
    color *= 1.0 - values[0].y * smoothstep(0.1, 0.5, dot(off, off));
    // Bright light gives way slowly, and white is never passed.
    color = color * (1.0 + color * 0.12) / (1.0 + color * 0.4);
    // From Display P3, which the picture is in, to the screen's sRGB.
    color = saturate(float3x3(float3(1.22494, -0.0420569, -0.0196376), float3(-0.22494, 1.0420569, -0.0786361), float3(0.0, 0.0, 1.0982735)) * color);
    return float4(select(1.055 * pow(color, 1.0 / 2.4) - 0.055, color * 12.92, color <= 0.0031308), 1.0);
}
