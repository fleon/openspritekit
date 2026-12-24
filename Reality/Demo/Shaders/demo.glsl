// The demo's shaders. `demo.metal` has a function of each name for Apple's.

void bands() {
    float3 place = geometry_model_position();
    float band = smoothstep(-0.08, 0.08, sin(place.y * 9.0 + sin(place.x * 4.0 + uniforms_time()) * 1.4));
    surface_set_base_color(mix(float3(0.05, 0.12, 0.3), float3(0.95, 0.8, 0.55), band));
    surface_set_roughness(mix(0.18, 0.7, band));
}

void post() {
    surface_set_base_color(float3(0.6, 0.64, 0.79));
    surface_set_roughness(0.7);
}

// A geometry modifier: a flag in the wind, held where x is 0.
void flag() {
    float3 at = geometry_model_position();
    float phase = at.x * 4.5 + at.y - uniforms_time() * 5.0, loose = at.x * 0.16;
    geometry_set_model_position_offset(float3(0.0, -0.06 * at.x * at.x, sin(phase) * loose));
    geometry_set_normal(normalize(float3(-cos(phase) * loose * 4.5 - sin(phase) * 0.16, -cos(phase) * loose, 1.0)));
}

// From the picture to the screen: `post_value(0)` is the exposure, and how
// much darker the corners are.
void grade() {
    float3 color = texture(post_picture, post_uv()).rgb * post_value(0).x;
    float2 off = post_uv() - 0.5;
    color *= 1.0 - post_value(0).y * smoothstep(0.1, 0.5, dot(off, off));
    // Bright light gives way slowly, and white is never passed.
    color = color * (1.0 + color * 0.12) / (1.0 + color * 0.4);
    // From Display P3, which the picture is in, to the screen's sRGB.
    color = saturate(float3x3(1.22494, -0.0420569, -0.0196376, -0.22494, 1.0420569, -0.0786361, 0.0, 0.0, 1.0982735) * color);
    post_set_color(select(1.055 * pow(color, float3(1.0 / 2.4)) - 0.055, color * 12.92, lessThanEqual(color, float3(0.0031308))));
}
