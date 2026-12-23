# RealityKit off Apple: the design

A game that draws in 3D writes to Apple's RealityKit. On Apple platforms it
runs on RealityKit itself. Everywhere else a port of the subset below stands
in for it, with the same names and signatures, and draws through the runtime's
OpenGL ES 3 family: ES 3 on Android, ANGLE on Windows, WebGL 2 on the web.

This document says what the port covers, how it is laid out and how it is
held to Apple's. It comes before the code: a part that isn't built yet says so
under "Order of work". What it states about RealityKit was measured on
macOS 27.2 (Apple M4 Max) through `RealityRenderer`, tone mapping off, into an
`rgba16Float` texture. Nothing here comes from anywhere but Apple's public
documentation, its public SDK interfaces and headers, published papers, and
those measurements.

## Rules

- **Apple's signatures, exactly.** A game's file compiles unchanged on both
  sides. What the port lacks doesn't compile, rather than silently drawing
  something else.
- **Free when unused.** A 2D game gets none of it: a package of its own that
  no 2D target depends on, and one optional hook in the 2D renderer.
- **ES 3.0 and WebGL 2 are the floor.** No compute, no storage buffers, no
  base instance. Anything optional is asked for and has a fallback.
- **Measured, then pinned.** Every claim about Apple's behaviour has a probe
  that measured it and a test that holds the port to it.

## The subset

| First | Soon after | Not planned |
|---|---|---|
| `Entity`, `ModelEntity`, `Transform`, `Component`, custom components | Skeletons, `SkeletalPosesComponent`, `AnimationResource`, blending | Physics, collision response |
| `ModelComponent`, `MeshResource` (`from:`, `generate…`), `LowLevelMesh` | `PerspectiveCameraComponent`, picking | AR, anchors, `ARView`, `RealityView` |
| `CustomMaterial` surface shaders, `UnlitMaterial`, `PhysicallyBasedMaterial` without image-based light | Geometry modifiers, transparency, `OpacityComponent` | Reality Composer files, USD loading |
| `LowLevelTexture`, `TextureResource` | `PointLightComponent`, `SpotLightComponent` | Shader graph materials |
| `DirectionalLightComponent` and `Shadow` (`.fixed`, then `.automatic`) | `EnvironmentResource` | Spatial audio, video |
| `MeshInstancesComponent`, `LowLevelInstanceData` | | Particle emitters |
| `OrthographicCameraComponent`, `RealityRenderer` | | |

Models arrive through `LowLevelMesh` and `MeshResource.Contents`, both of which
take plain arrays: a game brings its own file format, or shares one through
the toolkit. USD has no reader off Apple.

## Layout

```
Reality/               A package of its own, which only a 3D game depends on
  Package.swift
  Sources/
    RealityKitShim/    Entities, components, meshes, materials, animation,
                       and the frame they make. No GL. Builds and tests on a
                       Mac. On iOS, tvOS and Catalyst it re-exports
                       RealityKit, as SpriteKitShim does SpriteKit.
    CRealityGL/        The GLES 3 headers, by platform; on a Mac, ANGLE's
                       functions looked up at run time (tests and parity).
    RealityGLES/       Every GL call: programs, meshes, shadow map, passes.
  Tests/
  Parity/              Neutral scenes, drawn by both sides and compared.
Modules/Sources/RealityKit   Owns the module name off Apple.
```

As in 2D, **a frame is a value**. `RealityRenderer.updateAndRender` runs the
animations, walks the entities and makes a `RealityFrame`: camera, lights, and
a flat, sorted list of draws. `RealityGLES` consumes it. Culling, sorting,
transforms, skinning and blending are therefore testable with no GPU, and the
GL half stays small.

## One device, one frame

The 3D and 2D renderers share the shell's GL context and thread. The 2D
renderer gains one optional: a backdrop on its `SKView`, drawn into the bound
target before the scene in place of the clear, after which the 2D renderer
forgets its cached GL state. With no backdrop set it costs one `nil` check a
frame.

A frame with 3D goes:

1. The scene ticks (`SKScene.update`, actions), where a game moves its
   entities.
2. The backdrop runs `RealityRenderer.updateAndRender`: shadow map, then the
   3D pass into a texture of the renderer's own.
3. That texture is drawn into the frame, through the game's post effect if
   it has one.
4. The 2D scene is drawn over it: interface, text, menus.

The 3D pass never draws straight into the window. It needs depth, four samples
a pixel and a linear, floating-point colour, and the window has none of these,
nor should a 2D game pay for them. It can also have its own size, so 3D runs at
a lower render scale under an interface at full sharpness.

The pass is drawn upside down, so its first row is the top of the picture, as
Metal's is. `screen_position`, `dfdy` and `CameraOutput.colorTextures` then
mean the same on both sides with no correction in a shader.

| Wanted | Asked for | Without it |
|---|---|---|
| Linear, unclamped colour | `GL_EXT_color_buffer_half_float` or `_float` (RGBA16F) | RGB10_A2, scaled by the exposure; brighter light clips |
| 4 samples, resolved in tile memory | `GL_EXT_multisampled_render_to_texture` | Multisampled renderbuffers and a blit |
| Anisotropic filtering | `GL_EXT_texture_filter_anisotropic` | Trilinear |
| Float textures filtered | Half float: core in ES 3 | |

**On Apple** the same arrangement is a view that draws `RealityRenderer`'s
texture, under an `SKView` with `allowsTransparency`. A toolkit module,
`PlatformReality`, will hold it for both sides, so a game writes neither: it
hands over its `RealityRenderer`, a post effect and its `SKView`.

## Metal's types off Apple

RealityKit's low-level calls take Metal's. `SpriteKitShim` already stands in
for the part `SKRenderer` needs (`MTLDevice`, `MTLCommandBuffer`,
`MTLTexture`), so the port extends that rather than starting another.

- **In:** what *describes and fills* resources. `MTLVertexFormat`,
  `MTLIndexType`, `MTLPrimitiveType`, the pixel formats ES 3 has, texture
  descriptors and swizzles; `MTLBuffer` as memory; a blit encoder that copies a
  buffer into a texture and makes mipmaps; `MTLEvent`, which orders nothing
  since one context already does; `MTLLibrary` as a set of named shaders.
- **Out:** what *draws or computes*. Render pipelines, render and compute
  encoders and argument buffers don't exist, so code that needs them doesn't
  compile. A game's own full-screen Metal pass goes through the toolkit's post
  effect, which takes a Metal and a GLSL function.

A format ES 3 can't sample fails to make the texture (`init` throws), as an
unsupported format does on Apple.

## Shaders, written twice

A game writes each `CustomMaterial` function in Metal and again in GLSL, **under
the same name**. Its Swift doesn't change:

```swift
let library = device.makeDefaultLibrary()!
let brick = CustomMaterial.SurfaceShader(named: "brick", in: library)
```

On Apple that is the app's compiled Metal library. Off Apple it is every
`.glsl` file in the game's `Shaders` resource folder, joined. A function named
`brick` in one is the other's twin. A name with no twin throws where Apple's
throws for a missing function. `makeLibrary(source:options:)` takes GLSL off
Apple, for shaders made at run time.

GLSL has no methods, so the port spells Apple's accessors with an underscore
for each dot and drops `params`:

```metal
[[visible]] void brick(realitykit::surface_parameters params) {
    constexpr sampler tiled(address::repeat, filter::linear, mip_filter::linear);
    float2 uv = params.geometry().uv0();
    half4 c = params.textures().base_color().sample(tiled, uv);
    params.surface().set_base_color(c.rgb);
    params.surface().set_roughness(0.9);
}
```

```glsl
#pragma sampler base_color repeat linear mip_linear
void brick() {
    float2 uv = geometry_uv0();
    float4 c = texture(textures_base_color, uv);
    surface_set_base_color(c.rgb);
    surface_set_roughness(0.9);
}
```

- **Types and small functions:** the port defines Metal's names where GLSL's
  differ (`float2`, `half3`, `float4x4`, `saturate`, `dfdx`, `dfdy`), so
  arithmetic pastes across.
- **Samplers:** Metal's are in the shader; GLSL's belong to the texture. A
  `#pragma sampler <slot> <address> <filter> <mip> [anisotropy(n)]` sets the
  slot's.
- **Lighting:** the function only describes the surface, as on Apple. The port
  adds its own vertex stage, lights and shadow round it and builds one program
  for each function, lighting model and kind of mesh.
- **Checking:** a tool will hold the two sets of names together and compile
  every GLSL function, so a missing or broken twin fails a build and not a
  player.

## What Apple's renderer does

### Light

Apple's lighting is closed, but its output follows published models closely.
For light of illuminance *E* lux, the port computes, with radiance scaled by
1 / 683 (lumens a watt):

- **Diffuse:** Hammon's diffuse for GGX with Smith (GDC 2017), its
  multiple-scattering part included, which is why a surface's brightness isn't
  proportional to its base colour: 0.5 gives 0.42 of what 1 does.
- **Specular:** GGX with *α* = roughness², Smith's height-correlated masking,
  Schlick's Fresnel, and F0 = 0.08 × specular mixed towards the base colour by
  metallic.
- **Multiple scattering** between microfacets: Kulla and Conty's term. It
  matters on rough metal, where it is most of the light.
- **Point lights:** intensity / 4π / d², times (1 − (d/r)⁴)² for an
  attenuation radius *r*.

| Case | Apple | The model |
|---|---|---|
| 1,000 lux on white, facing, roughness 1 | 0.5190 | 0.5192 |
| The same, roughness 0.5 | 0.4963 | 0.4968 |
| The same, roughness 0 | 0.4893 | 0.4893 |
| Rough white metal, light at 0°, 45° and 75° | | within 2% |
| 10,000 lm at 4 m, radius 10 | 0.0245 | 0.0245 |

There is no ambient light without an environment.

### Things that surprise

- **Instancing has a ceiling:** an entity whose instances add up to
  10,000,000 indices or more draws nothing, with no error. It isn't the number
  of instances: 20,000 quads draw, and 167 copies of a 20,000-triangle mesh
  don't, where 166 do. Splitting the mesh into parts doesn't raise it. The
  port draws them, and says in a debug build that Apple wouldn't.
- **Instancing and skinning combine,** and every instance takes the entity's
  one pose. A crowd is thus a few posed entities with many instances each,
  which suits ES 3 just as well.
- **Texture slots differ:** `base_color` and `emissive_color` decode sRGB even
  from a `rgba8Unorm` texture. `roughness`, `metallic`, `normal`, `specular`,
  `ambient_occlusion`, `opacity` and `custom` read what is stored, and decode
  only an sRGB format.
- **Back faces:** with culling off, a face seen from behind has its normal
  turned towards the viewer, in `geometry().normal()` and in the lighting.
- **The view direction** is measured from the camera's place even under an
  orthographic camera, so highlights shift with the camera's distance.
- **Depth is reversed** in `screen_position().z`: 1 at the near plane.
- **Shadows** from `.fixed` come from a 2,048-texel map over
  2 × `orthographicScale`. Their edge is five texels wide whatever the caster's
  height, weighted about 0.03, 0.25, 0.44, 0.25, 0.03. A depth bias of 0 puts
  the whole surface in its own shadow. Beyond `zFar` nothing casts.
- **Colours:** the shader's output is written as is, linear. An sRGB
  background colour is decoded; a light's colour too.

## Parity

`Reality/Scripts/parity.sh` draws each neutral scene in `Reality/Parity` twice
on a Mac from the same Swift source: with Apple's RealityKit, and with the port
through ANGLE, the GLES that Chrome and the Windows build use. It compares the
two as linear, floating-point pictures and fails outside the scene's tolerance.

- **Shading** (flat areas): within 2% of Apple's value, or 0.004 where dark.
  Known exceptions are listed in the scene with their size and reason.
- **Edges and shadows:** a pixel may differ within one pixel of an edge or
  one shadow texel of a shadow's; the share of pixels outside that is
  limited for each scene.
- **Behaviour** (transforms, bounds, animation, picking): exact numbers from
  Apple in host tests, to float precision.

Apple's pictures are kept as small fixtures, so CI checks the port on a
machine whose GPU can't run RealityKit. The probes that measured the facts
above are kept beside them and run again for a new version of the system.

An emulator, a browser and Windows check that each platform draws the same
picture as the Mac's ANGLE. Only a real phone says how fast.

## Speed on phones

Unmeasured, and the largest unknown. The first slice that draws a lit mesh
also brings a benchmark: triangles, instances and skinned characters raised
until a mid-range phone (Mali-G72 MP3) leaves 60 and then 30 frames a second,
at each render scale. The table goes here.

What the design already leans on:

- Instance transforms go to the GPU as they lie in `LowLevelInstanceData`.
- Skinning happens in the vertex shader, from a texture of joint matrices, one
  row a pose; nothing is skinned on the CPU.
- Draws are sorted by program, material and mesh, opaque ones front to back.
- The shadow map is drawn again only when a caster or the light moved.

## Order of work

Each step draws something, and has its parity scenes and its tests:

1. This document.
2. The package, the harness and a lit mesh, with the phone benchmark.
3. Shadows.
4. Textures and custom shaders in pairs.
5. Instancing.
6. The backdrop under an `SKView`, on Android, the web and Windows.
7. A whole scene of over a million triangles, on every platform.
8. Skeletons, clips and blending.
9. Picking, perspective, point lights, transparency, the rest of the subset.
10. `PlatformReality` and the shader pair checker.

## Not matched

Nothing yet. What the port can't match, by how much and why, is listed here.
