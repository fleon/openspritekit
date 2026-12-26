# RealityKit off Apple: the design

A game that draws in 3D writes to Apple's RealityKit. On Apple platforms it
runs on RealityKit itself. Everywhere else a port of the subset below stands
in for it, with the same names and signatures, and draws through the runtime's
OpenGL ES 3 family: ES 3 on Android, ANGLE on Windows, WebGL 2 on the web.

This document says what the port covers, how it is laid out and how it is held
to Apple's. It came before the code: "Order of work" says which parts are
built. What it states about RealityKit was measured on macOS 27.2 (Apple M4
Max) through `RealityRenderer`, tone mapping off, into an `rgba16Float`
texture. Nothing here comes from anywhere but Apple's public documentation, its
public SDK interfaces and headers, published papers, and those measurements.

## Rules

- **Apple's signatures, exactly.** A game's file compiles unchanged on both
  sides. What the port lacks doesn't compile, rather than silently drawing
  something else.
- **Free when unused.** A 2D game gets none of it: a package of its own that
  no 2D target depends on, and one optional hook in the 2D renderer.
- **ES 3.0 and WebGL 2 are the floor.** No compute, no storage buffers, no
  base instance. Anything optional is asked for and has a fallback.
- **Measured, then pinned.** What is built is held to Apple's own numbers and
  pictures by a test, and `parity.sh --record` measures them again.

## The subset

| First | Soon after | Not planned |
|---|---|---|
| `Entity`, `ModelEntity`, `Transform`, `Component`, custom components | | Physics, collision response |
| `ModelComponent`, `OpacityComponent`, `MeshResource` (`from:`, `generate…`), `LowLevelMesh` | | AR, anchors, `ARView`, `RealityView` |
| `CustomMaterial` surface shaders and geometry modifiers, `UnlitMaterial`, `PhysicallyBasedMaterial` | | Reality Composer files, USD loading |
| `LowLevelTexture`, flat or a cube, `TextureResource` | | Shader graph materials |
| `DirectionalLightComponent`, `PointLightComponent`, `SpotLightComponent` and their `Shadow`s | | Spatial audio, video |
| `EnvironmentResource`, `RealityRenderer.lighting`, `ImageBasedLightComponent` and its receiver | | A skybox, `VirtualEnvironmentProbeComponent` |
| `MeshInstancesComponent`, `LowLevelInstanceData` | | Particle emitters |
| `MeshResource.Contents`, skeletons, `SkeletalPosesComponent`, `jointTransforms` | | |
| `SampledAnimation`, `FromToByAnimation`, `AnimationGroup`, `AnimationView`, `AnimationResource`, `playAnimation` and its controller, `move(to:relativeTo:duration:timingFunction:)`, `AnimationEvents` | | |
| `OrthographicCameraComponent`, `PerspectiveCameraComponent`, `RealityRenderer` | | |
| Picking: `Scene.raycast`, `CollisionComponent` and its filter, `ShapeResource`, `generateCollisionShapes` | | `Scene.convexCast`, collision events |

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
    RealityGLES/       Every GL call: programs, meshes, shadow maps, passes.
    PlatformReality/   The picture behind an SKView, by one API: RealityGLES
                       off Apple, a Metal view on it. And copies of a mesh,
                       on Apple's systems before instancing too.
  Metal/               `MeshCopies.h`, which a game's Metal shaders include
                       for those copies.
  Tests/               Host tests, against numbers and pictures of Apple's.
  Parity/              Neutral scenes, drawn by both sides and compared;
                       Apple's pictures; the probes that measured Apple's
                       light; the benchmark.
  Demo/                A SpriteKit scene over a 3D one, for each shell and
                       for an iPhone.
  Scripts/             parity.sh, shaders.sh, copies.sh, on-device.sh,
                       demo-android.sh, demo-apple.sh, angle.sh.
  RealityModules/      A package that owns the module name `RealityKit` off
                       Apple, as Modules/ does SpriteKit's.
```

Entities, components, vector and matrix maths, mesh descriptors and generated
shapes all live in `RealityKitShim`. `simd` has no counterpart off Apple, so
its matrices and quaternions are here too, by their own names.

As in 2D, **a frame is a value**. `RealityRenderer.updateAndRender` runs the
animations, walks the entities and makes a `RealityFrame`: camera, lights, and
a flat, sorted list of draws. `RealityGLES` consumes it. Culling, sorting,
transforms, skinning and blending are therefore testable with no GPU, and the
GL half stays small.

## One device, one frame

The 3D and 2D renderers share the shell's GL context and thread. The 2D
renderer gains one optional, a backdrop on its `SKView`, asked twice a frame:
to draw its passes before the frame's target is bound, and to put its picture
down once that target is cleared, colour and stencil, as it is now. The 2D
renderer forgets its cached GL state after each: the 3D one puts the modes it
set back to GL's defaults, and leaves what it bound. With no backdrop set it
costs two `nil` checks a frame.

A frame with 3D goes:

1. The scene ticks (`SKScene.update`, actions), where a game moves its
   entities.
2. The backdrop runs `RealityRenderer.updateAndRender`: resource copies
   waiting, the shadow map, then the 3D pass into a texture of the renderer's
   own.
3. The frame's target is bound and cleared, and that texture drawn into it,
   through the game's post effect if it has one. Without one it is encoded to
   sRGB here, which is what the 2D scene blends in.
4. The 2D scene is drawn over it: interface, text, menus. As on Apple, the
   view needs `allowsTransparency` and the scene a clear `backgroundColor`,
   which is opaque by default.

Taking the backdrop away frees what it draws into. Meshes and textures go once
the game holds them no more, with the next frame, 3D or not. Turning
`allowsTransparency` off only hides it, and frees nothing.

The 3D pass never draws straight into the window. It needs depth, four samples
a pixel and a linear, floating-point colour, and the window has none of these,
nor should a 2D game pay for them. It also has a size of its own. Where there
is a backdrop the render scale is that picture's and leaves the window at the
screen's, so slow 3D never blurs the interface. `RenderScaleGovernor` still
chooses it once for a device: a game with 3D has it measure those scenes
(`GameHost.isMeasured`), and one that adds 3D later has it choose again.

`PlatformReality` sets it up, with the same few lines on Apple's platforms:

```swift
import PlatformReality

let backdrop = RealityBackdrop(renderer)
backdrop.postEffect = effect        // Nil shows the picture as it is, in sRGB.
backdrop.show(behind: view)         // And `hide()`, which frees what it draws into.
```

The renderer runs with the view: at its frame rate, still while it is paused.
The game moves its entities in the scene's `update` and draws nothing itself.
`Reality/Demo` is all of this at its smallest, one source for Android, the web,
Windows and an iPhone. `-HoldAt 2.6` stops it at a moment, for a picture beside
another platform's, and `-Stones 4000` gives it a field of twelve million
triangles, over three million of them in view on a wide screen.

### The first picture

A program takes a phone 5 to 200 ms to build, and the longest 0.4 s. Apple's
builds its pipelines beside the frames, and holds the picture back until all it
needs is there: a scene's first can take a second on a Mac, and so can the one a
first lamp or shadow is lit in. The interface and the game go on meanwhile, and
the time that went by is made up in the next picture. A backdrop does the same.
The last picture stays, or none, so new things are best shown first behind a
loading screen, which can wait for them on both sides:

```swift
renderer.entities.append(level)
await backdrop.shown()              // A picture with all of it is on the screen.
```

- **On Android** the shell builds them on a thread of its own, in a context that
  shares the frame's, and keeps them between launches (`ProgramCache`). The demo's
  23 take a Galaxy M31 1.3 to 1.8 s the first time, in which the interface never
  stands still for over 0.1 s, where it did for 1.2, and 15 ms the next time.
- **On the web and on Windows** the driver builds them on threads of its own
  (`GL_KHR_parallel_shader_compile`). Without that they are built one a frame.
  What is kept is up to the browser, and on Windows nothing is.
- **A model that is suddenly one of several alike**, or no longer, takes another
  program here, and none on Apple. Where they are built beside the frames, it is
  built ahead, once nothing is waited for.
- **What isn't behind a view waits:** `updateAndRender` called by the game itself
  has drawn all of it when it returns, and so has a film made frame by frame.
- **A view that is paused** while its picture is held back shows it once it goes
  on, and `shown()` waits as long. It doesn't wait where there is nothing to be
  seen: with no camera, or on a GPU that can't draw it.

The pass is drawn upside down, so its first row is the top of the picture, as
Metal's is. `screen_position`, `dfdy` and `CameraOutput.colorTextures` then
mean the same on both sides with no correction in a shader.

| Wanted | Asked for | Without it |
|---|---|---|
| Linear, unclamped colour | `GL_EXT_color_buffer_half_float` or `_float` (RGBA16F) | SRGB8_ALPHA8, which keeps the dark end smooth; light over 1 clips |
| 4 samples, resolved in tile memory | `GL_EXT_multisampled_render_to_texture` | Multisampled renderbuffers and a blit, always so in WebGL 2 and in a pass of over 500,000 triangles (`mostIndicesInTiles`), where a phone may run out of room, resolve halfway and spoil edges |
| 4 samples in RGBA16F | `glGetInternalformativ` | 2, or none |
| Anisotropic filtering | `GL_EXT_texture_filter_anisotropic` | Trilinear |
| Float textures filtered | Half float: core in ES 3 | |

**On Apple** the same arrangement is a view of its own right behind the
`SKView`, in whatever holds that. `PlatformReality` keeps it where the `SKView`
is and as see-through as it is, through animations too. It draws each of
`RealityRenderer`'s textures there once the renderer says it is done. Two views
are two layers, and nothing holds one back for the other: the 3D can be a frame
or two behind the interface, and slow 3D doesn't slow the interface.

**The render scale** is then the backdrop's (`renderScale`), and the interface
keeps the screen's pixels. A game whose `RenderScaleController` chooses it says
so once, and hands it the picture's own frames to choose by, for the view's say
nothing of slow 3D:

```swift
scales.onPictureScale = { backdrop.renderScale = $0 }
backdrop.onFrame = { scales.pictureWasDrawn(after: $0) }
```

Off Apple the shell's renderer does it by itself.

**An app on Apple has to be linked with a current SDK**, as one Xcode builds is.
RealityKit goes by the SDK the executable says it was linked with, and to an old
one it plays `.autoReverse` once and stops. The port does what it does for a
current one. SwiftPM writes the package's oldest iOS there for an executable of
its own, which `Scripts/demo-apple.sh` puts right.

**Versions:** `RealityRenderer`, `LowLevelMesh` and `LowLevelTexture` need
iOS 18 or macOS 15, `MeshInstancesComponent` and a shader's `instance_id` iOS 26
or macOS 26 ("Copies before iOS 26" is the way round that), and on Apple TV
all of it needs tvOS 26. Of `EnvironmentResource`, `init(equirectangular:options:)`
and `init(skybox:specular:diffuse:)` came with the 27 systems, the others with
18. The toolkit's other modules keep their lower floor:
`PlatformReality` marks its own.

## Metal's types off Apple

RealityKit's low-level calls take Metal's. `SpriteKitShim` already stands in
for the part `SKRenderer` needs (`MTLDevice`, `MTLCommandBuffer`,
`MTLTexture`), so the port extends that rather than starting another. They are
classes there and protocols on Apple, whose signatures say `any MTLTexture`,
which Swift refuses on a class. So they become protocols first, in a change of
its own that leaves the calls 2D games make as they are.

- **In:** what *describes and fills* resources. `MTLVertexFormat`,
  `MTLIndexType`, `MTLPrimitiveType`, the pixel formats ES 3 has, texture
  descriptors and swizzles; `MTLBuffer` as memory; a blit encoder that copies a
  buffer into a texture and makes mipmaps; `MTLEvent`; `MTLLibrary` as a set
  of named shaders.
- **Out:** what *draws or computes*. Render pipelines, render and compute
  encoders and argument buffers don't exist, so code that needs them doesn't
  compile. A game's own full-screen Metal pass goes through the toolkit's post
  effect, which takes a Metal and a GLSL function.

**Order.** `SKRenderer`'s passes wait for the renderer's next turn, which is too
late for a texture the coming frame samples. A command buffer that only copies
is therefore done at `commit()`: the bytes are taken then, the buffer completes
then, on any thread and on the web too, and the GL upload runs before the next
3D pass, in the order committed. With everything on one context an `MTLEvent`
is reached as soon as what signals it is committed.

Textures take `r8`, `rg8`, `rgba8` and `bgra8Unorm`, the last two in sRGB too,
and `r16`, `rg16` and `rgba16Float`, flat and one at a time. Any other fails
to make the texture (`init` throws), as an unsupported format does on Apple.
Their texels are kept in memory, with the smaller levels made there: a context
that is lost takes its textures with it, which a game on Metal never has to
think of.

## Shaders, written twice

A game writes each `CustomMaterial` function in Metal and again in GLSL, **under
the same name**. Its Swift doesn't change:

```swift
let library = device.makeDefaultLibrary()!
let brick = CustomMaterial.SurfaceShader(named: "brick", in: library)
```

On Apple that is the app's compiled Metal library. Off Apple it is every
`.glsl` file in the game's `Shaders` resource folder. An APK, a web pack
and a desktop game's folder have it as `resources/Shaders/`. A function named `brick`
in one of them is the Metal one's twin. A name with no twin throws where Apple's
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
  differ (`float2`, `half3`, `float4x4`, `saturate`, `dfdx`, `dfdy`), so most
  arithmetic pastes across. Not all: GLSL ES never turns an integer into a
  float, so `uv * 2` is `uv * 2.0`.
- **Precision:** what is declared `half` is in 16 bits, as in Metal: a variable,
  a parameter, what a function returns. A phone's GPU works that out up to
  twice as fast, so colours belong in `half` and places in `float`. Built in an
  expression, as in `half3(1.0)`, it has no precision of its own and takes its
  neighbours'. Textures are read in 16 bits, but for `textures_custom`. **Unlike
  in Metal, a plain number doesn't widen a sum:** `x * 43758.5` with a `half` `x`
  stays in 16 bits, where such a number is out of steps, so put `x` in a `float`
  first. A Mac rounds nothing here: look at a phone before trusting it.
- **Samplers:** Metal's are in the shader; GLSL ES has them outside. A line
  `#pragma sampler <slot> <words>` says how the functions after it read a slot,
  in Metal's words and any order: `clamp_to_edge`, `repeat` or
  `mirrored_repeat`; `nearest` or `linear`; `mip_none`, `mip_nearest` or
  `mip_linear`; `max_anisotropy(n)`. What it leaves out is as in a Metal
  `constexpr sampler`: clamped, nearest, no smaller levels. The port binds a GL
  sampler object for it, so two materials can read one texture differently. A
  slot has one sampler in a shader, where Metal allows several.
- **Programs:** each is built from the port's part and, of the file its
  function is in, what that function comes to: the functions it calls and
  whatever lies outside any. The rest is left out, on lines kept empty so that
  a driver's errors name the right one. `#if` and its kin work, a file may
  begin with `#version`, and a macro may do anything but stand for a function's
  name, its braces or a whole function: the port reads the text to find them.
  One that doesn't compile draws magenta, or casts whole, and is named once in
  the log. They are built beside the frames ("The first picture").
- **Lighting:** the function only describes the surface, as on Apple. The port
  adds its own vertex stage, lights and shadow round it and builds one program
  for each function, lighting model and kind of mesh.
- **Checking:** `Reality/Scripts/shaders.sh <folder>...` holds the `.metal` and
  `.glsl` files in a game's folders to each other, and compiles both, the GLSL
  functions in each kind of program the port builds round one. A missing twin,
  one of another kind and one that doesn't compile are named by file and line,
  and the script fails: make it one of the game's checks. It needs a Mac with
  Xcode's Metal toolchain, and its GLSL compiler is ANGLE's, as on Windows; a
  phone's may still find something. It doesn't tell whether two twins look
  alike. In GLSL, a function that takes nothing and returns nothing is one a
  game can name: a helper that is one only by accident goes in `--except`.

### A post effect of the game's

A game that turns Apple's tone mapping off draws `RealityRenderer`'s texture to
the screen itself, with a Metal fragment function. Its GLSL twin takes nothing
and returns nothing, as a surface's does, and is run for each of the screen's
pixels:

```glsl
void grade() {
    float3 color = texture(post_picture, post_uv()).rgb * post_value(0).x;
    post_set_color(pow(saturate(color), float3(1.0 / 2.2)));
}
```

```metal
struct Post { float4 position [[position]]; float2 uv [[user(post_uv)]]; };

fragment float4 grade(Post in [[stage_in]], texture2d<float> picture [[texture(0)]], constant float4 *values [[buffer(0)]]) {
    constexpr sampler smooth(filter::linear);
    float3 color = picture.sample(smooth, in.uv).rgb * values[0].x;
    return float4(pow(saturate(color), 1.0 / 2.2), 1.0);
}
```

```swift
backdrop.postEffect = try RealityPostEffect(named: "grade", in: library, values: [SIMD4(1.2, 0, 0, 0)])
```

- **`post_picture`** holds the numbers Apple's texture does: linear light, in
  Display P3's primaries, half floats where the GPU can draw into them. It is
  read linearly and has a size of its own (`textureSize`), the render scale's.
- **`post_uv()`** is 0, 0 at the top left, as Metal's is.
- **`post_value(0)` to `post_value(3)`** are `values`, which can change every
  frame.
- **What is set goes to the screen as it is,** and the screen takes it for sRGB.
  The function therefore encodes it, and turns P3 into sRGB if it is to.
- One that doesn't compile is named once in the log, and the picture is shown as
  without it.

### A geometry modifier

A geometry modifier moves a mesh's vertices as it is drawn: grass in the wind, a
flag, water. Its twin is written as a surface's is, and a file may hold both
kinds:

```metal
[[visible]] void sway(realitykit::geometry_parameters params) {
    float3 at = params.geometry().model_position();
    params.geometry().set_model_position_offset(float3(sin(params.uniforms().time() + at.x) * at.y * 0.1, 0.0, 0.0));
}
```

```glsl
void sway() {
    float3 at = geometry_model_position();
    geometry_set_model_position_offset(float3(sin(uniforms_time() + at.x) * at.y * 0.1, 0.0, 0.0));
}
```

```swift
let sway = CustomMaterial.GeometryModifier(named: "sway", in: library)
var grass = try CustomMaterial(from: PhysicallyBasedMaterial(), geometryModifier: sway)
let brick = try CustomMaterial(surfaceShader: brickShader, geometryModifier: sway, lightingModel: .lit)
```

- **It can read** the vertex (`geometry_model_position`, `geometry_world_position`,
  `geometry_normal`, `geometry_bitangent`, `geometry_color`, `geometry_uv0` to
  `geometry_uv2`, `geometry_vertex_id`, `geometry_instance_id`), and the uniforms,
  constants and textures a surface shader can, but for `uniforms_world_to_view`,
  with `uniforms_world_to_model` and `uniforms_normal_to_world` besides. One that
  asks for `geometry_instance_id` has each of a mesh's `instances` drawn by
  itself.
- **It can set** an offset (`geometry_set_model_position_offset` or
  `geometry_set_world_position_offset`), the normal, the bitangent, the colour, the uvs and
  `geometry_set_custom_attribute`, which the surface's shader reads as
  `geometry_custom_attribute()`.
- **Set the normal too** if the light is to follow: an offset doesn't change it.
- **Give the model a `boundsMargin`** as large as the furthest offset. What is in
  view, and what casts, is asked of the mesh as it lies.
- **`init(from:geometryModifier:)`** keeps the material's own surface, so that no
  surface shader has to be written. Its textures are then read as "Materials"
  below says.
- **Its textures** need a `#pragma sampler` like a surface's. Each of the two
  functions has its own, even for one slot.

### Copies before iOS 26

`MeshInstancesComponent`, `LowLevelInstanceData` and a Metal shader's
`instance_id` came with iOS 26. All else a crowd is drawn with, iOS 18 and Mac
Catalyst 18 (macOS 15) have. A game whose geometry modifier places each copy by
itself, from the copy's number, draws its crowds through `RepeatedMesh`
(`PlatformReality`) and runs on both, from one app:

```metal
#include "<the runtime>/Reality/Metal/MeshCopies.h"     // In place of <RealityKit/RealityKit.h>.

static void reedAt(realitykit::geometry_parameters params, uint copy) {
    float4 stands = float4(params.textures().custom().read(uint2(copy, 0)));
    params.geometry().set_model_position_offset(stands.xyz);
}
MESH_COPIES(reed)
```

```swift
material = try CustomMaterial(surfaceShader: look, geometryModifier: RepeatedMesh.modifier(named: "reed", in: library), lightingModel: .lit)
let reeds = try RepeatedMesh(lowLevelMesh, capacity: 64, bounds: reach)
let group = try reeds.makeGroup(materials: [material])
root.addChild(group.entity)
try group.show(40)                  // Copies 0 to 39. In any frame, as the crowd changes.
```

- **From iOS 26 on, and off Apple,** it is a `MeshInstancesComponent` of unmoved
  copies whose `instanceCount` changes, and the modifier is `reed`, which asks
  for `instance_id`. In GLSL a game writes `reed` with `geometry_instance_id()`.
- **Before,** a group is one mesh with the copies laid one after another, each
  vertex with its copy's number in `uv7`, and the modifier is `reedMerged`, which
  `MESH_COPIES` makes and `shaders.sh` doesn't ask a twin of. It is one draw a
  part, as with instances, and showing fewer draws less of it.
- **It costs memory:** the vertices and indices times the copies. Full groups of
  one mesh share theirs. One that isn't full has room for 4, 8, 16 and so on, and
  is made anew when it outgrows that, so a mesh of 2,000 vertices of 36 bytes
  takes 5 MB of vertices for 64 copies and 0.3 for the first four.
- **A group whose number changes has two of them,** which take turns, so ask it
  for a number once a frame at most. RealityKit may still be drawing the last
  frame while the next is made ready, and on iOS 18 it crashes if the `parts` of
  a mesh in it change then (`re::encodeDrawCalls` on the render thread). The same
  goes for a `LowLevelMesh` of a game's own: change the parts of one that the
  last frame didn't draw.
- **Nothing else may be asked of a copy:** it has no transform, so a plain
  material draws them all in one place, and `vertex_id` counts on through the
  copies. A mesh may not use `uv7`, nor strips, nor change afterwards.
- **`capacity`** is what the game's own shader has room for. Many small groups
  are as good before iOS 26 as large ones, and 10,000,000 indices the most
  ("Instances").

`Scripts/copies.sh` draws a crowd both ways with Apple's own renderer and holds
one to the other: shadows, a part that is seen through, numbers that changed.
On macOS 27.2 and in the iOS 26.0 simulator they are the same to the last bit.
The time of a frame there, in milliseconds on an M4 Max that had other work,
with every copy moved in every frame (the main thread's, then until the picture
was done):

| Crowd | Instances | Merged | An entity each |
|---|---|---|---|
| 16 meshes of 1,500 triangles, 24 of each | 0.7, 2.3 | 0.9, 2.8 | 3.1, 7.0 |
| 16 of 1,000, 100 of each | 1.0, 4.4 | 1.1, 4.9 | 11.4, 24.4 |
| 60 of 1,000, 10 of each | 1.3, 3.3 | 1.3, 4.1 | 4.5, 10.4 |

**Not seen on iOS 18 itself:** Xcode 27.3 no longer fetches its simulator. A
modifier beside one that calls what the system lacks was drawn right on both
systems above, which is what a metal library with both of them asks of iOS 18.

**Before iOS 18** there is no `RealityRenderer`, `LowLevelMesh`,
`LowLevelTexture`, `OrthographicCameraComponent`, `DynamicLightShadowComponent`,
`ModelSortGroupComponent`, nor a shader's `uv2` to `uv7`. There the port itself
would have to draw, through OpenGL ES or ANGLE, with every shader in GLSL and a
game's own Metal passes done again. Every iPhone that runs iOS 17 runs iOS 18.

## What Apple's renderer does

### Light

Apple's lighting is closed, but its output follows published models closely.
The port scales every light by 1 / 683 (lumens a watt) and computes:

- **Diffuse:** Hammon's diffuse for GGX with Smith (GDC 2017), its
  multiple-scattering part included, which is why a rough surface's
  brightness isn't proportional to its base colour: at roughness 1, a base of
  0.5 gives 0.42 of what 1 does. All but that part is times 1 − F0.
- **Specular:** GGX with *α* = roughness², Smith's height-correlated masking,
  Schlick's Fresnel, and F0 = 0.08 × specular mixed towards the base colour by
  metallic. At a grazing angle all is reflected, but under an F0 of 0.02 only
  as much of it as F0 is of that: a `specular` of 0 reflects nothing at all.
- **Curved surfaces are rougher:** *α*² gains a quarter of how much the normal
  turns across a pixel, squared, up to 0.18 (Tokuyoshi and Kaplanyan's
  filter), which keeps small highlights from flickering. Everything above and
  below then uses that roughness, diffuse too.
- **Turned away from the eye,** as a mirrored model's surfaces are and bumps
  past a silhouette, a surface is lit as if seen from its other side: the view
  is mirrored in it, and the masking is Hammon's shorter form of Smith's.
- **Multiple scattering** between microfacets: Kulla and Conty's term. It
  matters on rough metal, where it is most of the light. Its two factors have
  no formula we found that fits, so they are a table
  (`Sources/RealityGLES/LightTables.swift`), measured by
  `Parity/Probes/light.swift` and `tables.py`. With it the model is within 2%
  at 98% of the pixels of 456 materials and angles.
- **Point lights:** intensity / 4π / dᵉ, times (1 − (d/r)⁴)² for an
  attenuation radius *r*, and nothing beyond it. *e* is the
  `attenuationFalloffExponent`, 2 unless set and never less than 0; *d* is at
  least a centimetre, and an infinite *r* never ends. A radius or an intensity
  of 0 or less gives no light. The entity's scale changes nothing.
- **Spot lights:** intensity / π with the same falloff, whatever their angles,
  times t² for how far a direction is into the cone: t goes from 0 at half the
  outer angle to 1 at half the inner one, by the cosine. An outer angle that
  isn't larger than the inner one, or is 360 or more, gives no light.
- **All of a pixel's light** together, what it emits included, ends at 1,000.

With specular 0 unless it says otherwise (a material's default is 0.5):

| Case | Apple | The model |
|---|---|---|
| 1,000 lux on white, facing, roughness 1 | 0.5190 | 0.5192 |
| The same, roughness 0.5 | 0.4963 | 0.4968 |
| The same, roughness 0 | 0.4893 | 0.4893 |
| Rough white metal, light at 0°, 45° and 75° | | within 2% |
| 10,000 lm at 4 m, radius 10 | 0.0245 | 0.0245 |

There is no ambient light without an environment (below). Directional lights add up:
Apple's more than 32 of them, the port's the first 32. A light shines square to
its own x and y, which under an unevenly scaled parent isn't along its z.

Of point and spot lights Apple's draws any number, and the port the 255
brightest from the eye of those that reach into view. A pixel goes only through
those near it: the CPU lays the picture out in up to 1,024 squares and notes in
a uniform block which lights may reach what each one shows, whatever is drawn
there, so nothing is worked out for each entity. As soon as a scene has one that
is enabled, in view or not and at any intensity, everything lit is drawn with
programs that look for them, so that none has to be built as one comes into view
or on: a lamp to be lit later is better kept at 0 than disabled. A scene without
any keeps the programs it had, to the letter.

### Light from an environment

A picture of what is all round lights a surface twice over: a mirror shows the
picture, blurred by how rough it is, and what is dull takes in all of the half it
faces. `RealityRenderer.lighting` lights everything that is lit; an entity with
an `ImageBasedLightReceiverComponent`, and all under it, is lit by the
`ImageBasedLightComponent` of the entity that names instead.

```swift
renderer.lighting.resource = try EnvironmentResource(equirectangular: image)
renderer.lighting.intensityExponent = 1                 // twice as bright
room.components.set(ImageBasedLightComponent(source: .blend(day, night, 0.3)))
table.components.set(ImageBasedLightReceiverComponent(imageBasedLight: room))
```

- **From an sRGB picture** (`equirectangular:`), its first row straight up and
  its middle towards −z, or from a cube (`cube:options:`), whose half floats may
  go past 1, for a sun in it. A `LowLevelTexture` of the type `.typeCube` is how
  a game fills one. Its numbers are taken for the light's own linear Display P3,
  and changing it afterwards changes nothing: what was made stays.
- **From what a game has filtered itself** (`skybox:specular:diffuse:`): a cube
  whose level says how rough, from its first for 0 to its last for 1, and one of
  the light that falls each way, divided by π. They are read as they are at each
  frame. The skybox shows nowhere, there being none.
- **Its strength** is 2 to the `intensityExponent`. A `.blend` goes past either
  end in a straight line, and what would be less than none is none.
- **It turns with its entity** only with `inheritsRotation`, and never moves with
  it: what is all round is infinitely far.
- **A source that isn't there** (disabled, out of the scene, without the
  component) leaves what it would light to the renderer's. One that is `.none`
  lights nothing.
- **Ambient occlusion** takes away from an environment's light and no other's.
- **How it is worked out:** a mirror looks not where it would reflect but from
  there towards the normal, the more the rougher: (1 − *α*)(√(1 − *α*) + *α*) of
  the way. What is dull takes in light not round its normal but, seen from under
  30° off its edge, a little towards the eye. Both are Lagarde and de Rousiers's
  ("Moving Frostbite to PBR", 2014). What a mirror sees counts F0 × *A* + *B*, as
  in Karis's split sum; the rest is diffuse, by its own two numbers. All four are
  a table by angle and roughness (`LightTables.sky`), measured by
  `Parity/Probes/sky.swift` and `sky.py`.
- **How it is made:** the port draws the blurred copies on the GPU, before the
  first frame that shows one. Apple's has its own ways there and the two differ
  by less than 1% in smooth skies. Round a small sun in the picture, rough metal
  is up to 5% brighter here at a grazing angle. Off Apple there is one `samplingQuality`,
  `compression` does nothing, and a GPU that can't draw into half floats (few
  can't) loses whatever is over 1.
- **Its size:** a quarter of the picture's width, down to a power of two, for each
  of six faces, 8 bytes a texel and a third more for its levels: 1 MB from 512 ×
  256, 67 MB from 4096 × 2048. Only smooth metal shows more than 128 across
  (1 MB), so make large pictures smaller, or give a `specularCubeDimension`.

### Order

- **One kind after another:** first the game's own lit shaders, then plain lit
  materials, unlit ones, lit cut-outs, the game's own unlit shaders and unlit
  cut-outs. It shows where depth doesn't decide: something lit that leaves no
  depth is painted over by any unlit floor behind it.
- **Among one kind** entities draw in their order in the scene, each parent
  before its children, and of two surfaces in one place the later one wins. On
  Apple that is only so in small scenes: with more than some twenty parts of
  several kinds its sort shuffles those of one kind. The port keeps up to 24 in
  order, and of more it moves together what shares a mesh and a material.
  Don't rely on either: move one surface off the other.
- **A renderer's root** that is removed is replaced by the last one. Its
  `removeFromParent()` takes it out of the renderer.
- **What is seen through** comes after everything else, the farthest first, by
  how far the middle of its box is from the camera, even an orthographic one:
  of two wide sheets the one whose middle is off to the side counts as further.
  Of the plain materials only `SimpleMaterial` heeds its colour's alpha, which
  multiplies the colour before it is lit: what the surface reflects doesn't fade.
- **An `OpacityComponent`** makes all under its entity see-through as one thing:
  of what is solid in it only the nearest shows, and through that whatever is
  behind them all. Its highlights fade with it. Opacities multiply down the
  hierarchy, and each entity with one of its own is a thing by itself. It is
  drawn among what is seen through, by the middle of the box around all of it.
  A shader of the game's own that sets an opacity on something opaque, which
  otherwise shows the background through, then shows what is behind it too.
  Its shadow doesn't fade, until an opacity of 0 takes both away. What fades is
  drawn twice, first for its depth.
- **Tone mapping** runs once a pixel's samples are resolved, on what was
  drawn there, and the result goes over the background, which is never tone
  mapped. `UnlitMaterial(applyPostProcessToneMap: false)` draws the *inverse*
  of the curve, so it comes out as its own colour with tone mapping on and
  brighter with it off (white is 2.01).
- **The curve** has no formula we found either: a table of 128 steps, within
  0.33% of Apple's. It is flat above an input of 4.84.

### Materials

- **Plain materials' textures:** roughness, metallic, specular, opacity and
  ambient occlusion are read from the red channel, and occlusion changes
  nothing but an environment's light. A normal map's blue is ignored: the third
  part of the normal follows from the first two. An emissive texture and the
  emissive colour don't add up: the larger counts, channel by channel. The
  texture's first row is at v = 1.
- **How they are read** unless a sampler says so: linear, between levels too,
  repeating, not anisotropic.
- **Alpha** is the colour's × its texture's × the blending's opacity × the
  opacity texture's. An opaque material ignores it, a blended one multiplies
  its base colour by it before lighting, and `SimpleMaterial` blends only if
  its *colour's* alpha is under 1.
- **`opacityThreshold`** makes a material opaque, whatever its blending, and
  leaves out what isn't over it. The rest isn't solid. Of every two by two
  pixels it covers a sixteenth of the sixteen samples for each sixteenth of
  its alpha, or with no antialiasing a quarter of the pixels for each quarter:
  the top left pixel first, then the one across from it, the top right and the
  bottom left. An alpha that jumps from 0 to 1 is sharp, a soft one is
  dithered.
- **Its shadow ignores the threshold:** only where the alpha is exactly 0 is
  there a hole.
- **A shader of the game's own** starts from white with everything else 0 if
  lit, from black if unlit, which shows only what it emits. What the material
  says reaches it only through `material_constants()`. What it sets is clamped
  to 0…1, but for the emissive colour, which has no upper end.
- **Its normal** is in the frame of the mesh's bitangent and normal, scaled to
  length 1. A mesh's own `tangent` is never read: it is the bitangent × the
  normal. A plain material's normal map does read it, so the two differ where
  a mesh's texture is mirrored. From behind only the normal turns round. A bump doesn't change how
  far the shadow's bias moves the surface.
- **What a mesh lacks** isn't zero: a missing normal, tangent, bitangent, `uv0` or `uv1`
  reads the vertex's position, a missing colour or `uv2` reads (0, 0, 0, 1).
- **Its opacity** begins with the tint's alpha × the blending's scale, and the
  shader may set another. An opaque one under 1, by its tint or its shader,
  lets the *background* through, and nothing else that is behind.
- **Its `blending`** answers the tint's alpha for its scale, whatever scale it
  was given. That one still counts, even once the blending is `.opaque`. So
  `material.blending = material.blending` changes the picture.
  `opacityThreshold = nil` does nothing.
- **`CustomMaterial(from:)`** leaves out an emissive colour's intensity, and of
  an `UnlitMaterial` the threshold too, and the blending's scale: the tint's
  alpha stands for it, and so counts twice.
- **What it casts:** a lit one always, even blended, with a hole wherever it
  calls `discard_fragment()`. A threshold is only a number to it. The port
  draws its shadow map again each frame only if such a shader, or what moves the
  vertices, reads the time.
- **Orientation:** a shader's texture has its first row at v = 0, unlike a
  plain material's. `screen_position` counts from the top left.
- **`time()`** is the sum of the `deltaTime`s given, this frame's included.
- **`generateMipmaps`** reads the level above at the middle of each smaller
  texel, between the four round it, in linear light for an sRGB format.
- **`TextureResource.replace(with:)`** ends the decoding of plain bytes in the
  colour slots: what was read as sRGB is read as stored from then on. Give both
  textures an sRGB format.

### Geometry modifiers

- **It runs after a skeleton's pose:** `geometry_model_position` is the posed
  place, and the normal is posed and 1 long. Without a skeleton it reads the
  normal and the bitangent as the mesh has them, whatever their length.
- **`geometry_model_position`** stays without the offset in the modifier. The
  surface's shader reads its places and its view direction with it.
- **What it sets isn't clamped,** and a normal can have any length.
- **`set_world_position_offset`** goes back through `world_to_model`, so a model
  flattened to nothing isn't drawn by one. `world_position_offset` answers in
  the frame of `normal_to_world`: under a scale it isn't what was set.
- **`vertex_id`** counts from each part's first vertex, and in a mesh from a
  `LowLevelMesh` from the buffer's. **`instance_id`** is the copy's number under
  a `MeshInstancesComponent`, and otherwise which of the mesh's `instances` the
  part is of. It is 0 for each of many alike entities.
- **It casts as it moved,** and in the shadow map the light is who looks: the view, the
  projection and the view direction are the light's. That goes for a surface
  shader that leaves holes as well.
- **A material's own surface** (`init(from:geometryModifier:)`) becomes a shader of
  the game's in all but name. It is drawn in their order, casts from each copy
  and casts whole where it is seen through. It reads its textures linear and
  repeating, whatever their samplers say, multiplies no emissive intensity, and
  takes the third part of a normal map as it is. `opacityThreshold` cuts at once
  rather than by samples, and its shadow has the same holes.
- **`init(from:surfaceShader:)`** drops a modifier that the material had.

### Shadows

All measured through `DirectionalLightComponent.Shadow`:

- **The map** is 1,024 texels across, whatever it covers. That lies in the
  middle 1,019 of them; past it there are no shadows, with a hard edge.
- **`.fixed`** covers a square `orthographicScale` wide, centred on the light's
  own place, from `zNear` to `zFar` in front of it. What is nearer or farther
  casts nothing, though ground past `zFar` is still shaded by what is within.
  The light's scale changes nothing.
- **`.automatic`** covers what a perspective camera sees up to
  `maximumDistance`: the map is as wide as the diagonal of the box round that
  part of the view, centred on the box, and moves by whole texels of the
  world. Anything between the box and the light casts, however far off.
- **`.automatic` is for perspective cameras.** An orthographic view is taken for
  one that widens with the distance, by `maximumDistance` / `near`. With a near
  plane close by, the map is hundreds of metres wide and small shadows vanish:
  use `.fixed`, or a far-off near plane.
- **The filter** looks up five by five texels, one apart, each blended between
  four, weighted 0.033, 0.246, 0.442, 0.246 and 0.033 each way. An edge is as
  soft whatever the caster's height. The port takes the same sum in nine
  looks.
- **The bias** moves what is lit off its surface, along its normal, by
  `depthBias` × a texel × 1.06 where it faces the light, and up to 3.54 at a
  slant: 4.60 − 3.54 × max(N·L, 0.3). At 0 a slope is half in its own shadow.
- **What casts:** lit materials that hide what is behind them and write depth,
  whether or not they read it. Unlit ones, what is seen through and a model
  with no material don't. The sides that cast are the ones drawn, unless
  `cullMode` says otherwise for all. `DynamicLightShadowComponent` holds for
  its entity and not for its children.
- **Eight lights** have shadows: directional ones first, then spot lights, each
  in the scene's order. A spot light counts even if it is out of view. The
  others shine through everything. Point lights have none.
- **`DirectionalLight().shadow`** is never nil, but casts none until it is set;
  nor is a `SpotLight`'s.

A spot light's (`SpotLightComponent.Shadow`) has the same filter and the same
bias, by the size of a texel as far off as the surface is:

- **The map** is 512 texels across and covers the outer cone, 2.3% wider. Four
  share a layer here.
- **`zNear` and `zFar`** are a centimetre and the attenuation radius if they are
  `.automatic`. What is nearer or farther casts nothing. A `zNear` of 0 or less
  means no shadows.
- **One that ends before what the camera sees begins** isn't used at all: a light
  whose `zFar` falls short of the camera's view shines through everything.

### Instances

- **Only what is lit by a game's own shader casts from each copy.** Every plain
  material, cut out or not, casts once instead, from where the entity itself
  stands: a forest of `PhysicallyBasedMaterial` trees has one tree's shadow, at
  its entity's place, and none while the box round its copies is outside the
  shadow map, even with the entity in it. The port does the same. Use a
  `CustomMaterial` for copies that cast. Apple's isn't steady here: now and
  then, from one run to the next, plain copies cast torn wedges instead. After
  recording Apple's pictures again, look at `instances` and `instanced-parts`
  before keeping them.
- **A copy stands** at its transform within its entity's, whatever that is:
  turned, stretched, or mirrored, when it shows its insides like any mirrored
  model. A shader's `model_to_world` and the rest are its own.
- **By part:** `MeshInstancesComponent(mesh:modelID:instances:)` gives all the
  parts of one model the same data, and throws if the mesh has more than one
  and it isn't told which. A mesh from a `LowLevelMesh` has one model, `Model`,
  of `Part0`, `Part1` and so on.
- **Parts with none:** the ones before the last part that has some, or ever had,
  aren't drawn, though a plain material still casts from the entity's place.
  The ones after it are drawn and cast once, as if there were no component. An
  empty `MeshInstancesComponent()` therefore changes nothing. What has no
  material is always drawn once.
- **A transform's last row** has to be 0, 0, 0, 1. Apple divides by it, and the
  port doesn't read it.
- **The count** can change up to the capacity; more is ignored. With a count of
  0 the first is still drawn: take the component away to hide them all.
  Transforms begin as zeros, which show nothing.
- **In view or not** is asked of the box round all copies of a part, so far
  copies belong in groups by place. `bounds`, in the entity's space, spares
  working it out when many move, and is believed: what it says is out of view
  isn't drawn. Its middle also says when a seen-through one's turn is; its
  copies are drawn in their order, whichever is nearer.
- **There is a ceiling:** an entity whose instances add up to
  10,000,000 indices or more draws nothing, with no error. It isn't the number
  of instances: 20,000 quads draw, and 167 copies of a 20,000-triangle mesh
  don't, where 166 do. Splitting the mesh into parts doesn't raise it. The
  port draws them, and says in a debug build that Apple wouldn't.

### Meshes from their contents

- **An instance** places a model within the mesh, as a transform of its own:
  the shader's `model_position` is as it was before it. With no instances, or
  none that names a model there is, each model stands once at the middle.
- **A `MeshInstancesComponent`'s copies replace those places.** A model that
  stands in several is then drawn for one, though a plain material still casts
  from each. Parts are counted through every model, used or not.
- **Two alike ids** in a collection: the last one is kept.
- **A part with no indices** is read three vertices at a time, and one with no
  positions isn't drawn.
- **A part with no normals, bitangents or texture coordinates** has its
  positions read for them. Too few normals or joint influences stop the
  program, on Apple.

### Skeletons

- **A vertex goes** where its joints take it, each by its weight: the joint's
  pose in the model, times `inverseBindPoseMatrix`. Weights aren't made to come
  to 1: with a sum of 0.7 it goes 0.7 of the way from the entity's middle. A
  joint there isn't takes its share to the middle too.
- **Normals and tangents** take the same matrices, not their inverses
  transposed, and are then made 1 long: a joint that is stretched unevenly
  leans its light. The tangent is squared up to the normal and the bitangent
  worked out from both, whatever the mesh has.
- **At rest until posed.** An entity whose mesh has skeletons has a
  `SkeletalPosesComponent`, a pose for each, and without such a mesh it takes
  none. All are named `/noSkeleton`, whatever the skeleton is: use
  `poses.default` or an index.
- **By order, not by name:** a pose's first transform is the first joint's,
  whatever `jointNames` says, and the first pose the first skeleton's. Given
  fewer transforms, the other joints stay as they are; given fewer poses, the
  other skeletons go to rest; given no poses, nothing changes. (Setting
  `jointNames` does reorder a pose's transforms by name, and one it didn't have
  gets a transform of zeros.)
- **Another mesh** keeps the pose if its skeletons have as many joints, and
  otherwise begins at rest. An entity that was already drawn then takes no pose
  before it is drawn again, so set it a frame later, or take the component away
  before setting the mesh. The same holds for a pooled entity, whose pose
  outlasts a model of nil.
- **Taking the component away** leaves the last pose on screen, until the
  next one is set or the model changes. Reading `jointTransforms` or `jointNames`
  brings it back, at rest.
- **One part with no skeleton or influences keeps its whole model at rest.** Put
  what isn't to move in a model of its own.
- **A skeleton counts as none** if it has no joints, two joints by one name, or a
  child before its parent. `Skeleton(...)` is nil only for the last of these.
- **What is in view** is asked of the pose, not of the mesh at rest: a joint may
  carry a model far from its entity.
- **Copies take the entity's one pose.** A crowd is a few posed entities with
  many instances each.
- **Up to eight joints a vertex** here; of more, the eight that weigh most take
  the others' share.

### Clips

A game makes a clip from frames of its own: `SampledAnimation<JointTransforms>`
for a character, `SampledAnimation<Transform>` for a whole entity, and
`AnimationResource.generate(with:)`. They move in `RealityRenderer.update`.

- **Say what it moves:** with no `bindTarget` a clip plays, tells its events and
  moves nothing. There are `.transform`, `.jointTransforms` and `.opacity` (of
  `Float`s) here.
- **Its length** is its frames times `frameInterval`, so the last frame is held
  for an interval of its own. A walk that is to repeat smoothly ends on a frame
  like its first, and is trimmed there or has that hitch.
- **The first update after `playAnimation` shows the start.** Time counts from
  the one after. A clip ends on the first update that finds it past its length,
  and leaves the entity as it was in its last frame.
- **Pausing, resuming and `speed`** take hold after one more frame.
- **By name:** `jointNames` picks the joints. Those the skeleton doesn't have are
  passed over, and those the clip doesn't name stay as they are.
- **`transitionDuration`** fades a clip in from where the last one had got to:
  that one ends there and then. Played with the handoff `.replace()`, those
  before it go on beneath until it is there whole.
- **Layers:** a clip ends the others on the entity that move the same thing,
  whatever their layer, unless it is played with a `blendLayerOffset` other than
  0 (or the handoff `.compose`): then it lies over them, by its `blendFactor`.
  `stop(blendOutDuration:)` lets those beneath come back.
- **`FromToByAnimation`** goes from one value to another by an
  `AnimationTimingFunction`. With no `from` it starts at what is beneath it: where
  the entity is, or where a clip in a lower layer has it by then. With only `to`
  and `by`, it starts `by` before `to`.
- **`move(to:relativeTo:duration:)`** sets the entity's own transform to the
  target on the next update, and shows it getting there. So `stop()` jumps to the
  target, as does taking the entity out of its scene; a transform set meanwhile
  moves the target, and only shows on the next update, so of two properties set
  one after the other only the second counts: set `transform` once. In no scene
  a move does nothing at all.
- **Don't fade a move out, nor move an entity while a clip moves it.** After
  `stop(blendOutDuration:)` on a move, or a move begun during a clip that moves
  the same entity, Apple's leaves the entity where it is seen: its transform can
  be set, but doesn't show until the entity is told to move again. The port does
  the same, so that it is found on either side.
- **A `speed` below 0** on a controller plays a clip from its end: at −0.25 s it is
  a quarter of a second before that, and it is over at its start.
- **Two that overlap in an `AnimationGroup`** and move the same thing fade from
  one to the other over the time they share.
- **Taken out of its scene as a clip completes,** an entity plays that clip again
  when it is back, unless it is told to `stopAllAnimations()` as it goes.
- **Taking an entity away tells of its clips' end first,** and of those under it,
  while it is still in its place: put it back from there and nothing happens, as
  it hasn't left yet. Do that a frame later.
- **Disabling an entity,** or taking it out of the scene, starts its clips again
  from 0 when it is back. A paused one is lost when its entity is taken out.
  One paused while its entity is in no scene, `startsPaused` too, plays once it is
  in one: pause it after that. One that fades out goes on doing so while its entity is disabled. Another
  parent changes nothing, and a clone has no clips.
- **No time isn't none:** a `trimDuration` of 0, or `repeat(count: 0)`, plays as
  if it wasn't there, so the latter never ends, though `duration` says 0. Within
  a sequence, a group or a view such a clip does last no time.
- **Name every joint, with all of its parts, in a clip that fades** or is
  blended: see "Not matched".

### Picking

`entity.scene?.raycast(origin:direction:)` tells what a ray meets, by the shapes
in the entities' `CollisionComponent`s, not by what is drawn. An entity without
one is never met: give it shapes of its own, or the box round its model with
`generateCollisionShapes(recursive:)`.

`RealityRenderer` has no call for a place on the screen, on Apple either. For a
tap at `x` and `y`, from -1 to 1 each way and up being positive, under a
perspective camera whose field of view is the vertical one:

```swift
let reach = tan(camera.camera.fieldOfViewInDegrees * .pi / 360)
let direction = SIMD3(x * aspect * reach, y * reach, -1)
let hit = camera.scene?.raycast(origin: .zero, direction: direction, query: .nearest, relativeTo: camera).first
```

Under an orthographic one the ray begins at `SIMD3(x * aspect * scale, y * scale, 0)`,
with its `scale` for half the height, and goes straight ahead.

- **At once:** a ray finds everything where it is now, with no frame in between.
- **Its length** is 100 unless it is given, and counts in lengths of the
  direction: a direction 2 long and a length of 3 reach 6.
- **With `relativeTo`,** the ray, the places and the distances are all in that
  entity's space. The normal is then as long as its scale makes it, not 1. Under
  a disabled entity, or one that is in no scene, nothing is met.
- **From inside** a solid the ray meets it at once: distance 0, and a normal
  straight back along the ray.
- **A static mesh** (`generateStaticMesh`) is met only from the front, and with
  the query `.all` once for each triangle on the way. It alone has a
  `triangleHit`.
- **A mirrored entity is never met,** by a scale below 0 of its own or of what it
  is under, nor is one that is flat along an axis. With a flat `relativeTo`
  nothing is met.
- **A stretched ball or capsule** stays round: it takes the scale along x for all
  of it. So do all other shapes of an entity that has one: give a ball an entity
  of its own if the others are to be stretched.
- **Groups:** a ray meets what is in a group of its `mask`. An entity's own mask
  doesn't count, but an empty one hides it from every ray. Triggers are met.
- **`generateCollisionShapes`** leaves an entity alone that has a
  `CollisionComponent`, even one with no shapes.
- **A hull** (`generateConvex`) has some 255 faces at the most: a round mesh's
  lies up to 3% inside it. Points flat along an axis get a box, a twentieth of
  its shorter side thick each way, and four or more in a slanted plane a solid
  that is barely thick. Of three in a slanted plane, or any number in a slanted
  line, there is none: the call that can throw does, and the other one stops the
  game, as on Apple.
- **Things equally far** come in no order to rely on, and `.any` gives one of
  them.

### Things that surprise

- **Texture slots differ:** `base_color` and `emissive_color` decode sRGB even
  from a `rgba8Unorm` texture. `roughness`, `metallic`, `normal`, `specular`,
  `ambient_occlusion`, `opacity` and `custom` read what is stored, and decode
  only an sRGB format.
- **Back faces:** with culling off, a face seen from behind has its normal
  turned towards the viewer, in `geometry().normal()` and in the lighting.
- **The view direction** is measured from the camera's place even under an
  orthographic camera, so highlights shift with the camera's distance.
- **Depth is reversed** in `screen_position().z`: 1 at the near plane.
- **Mirrored models** aren't turned back: a negative scale shows a model's
  insides, as it does the port's.
- **The camera's scale** changes nothing.
- **With no camera nothing is drawn**, not even the background: the texture stays
  as it was while `activeCamera` is nil, has no camera, is disabled or isn't in
  the renderer's `entities`. Animations go on. When it is nil neither
  `whenScheduled` nor `onComplete` is called, and Apple's renderer doesn't run
  `actionsAfterRender`: a queue that waits for them waits for good.
- **Part of a texture:** with a viewport smaller than the texture, the rest is
  cleared, even over `.outputTexture()`: to an alpha of 0 with tone mapping on
  and of 1 with it off.
- **Colours** are linear Display P3 throughout: an sRGB background, light or
  material colour is decoded and converted. The background isn't multiplied by
  its alpha, and the output's alpha is how much of the pixel was drawn on. The
  output is encoded only if the target's format is an sRGB one: `bgra8Unorm`
  gets linear values.
- **Tone mapping is on by default** (`isToneMappingEnabled`): 1 comes out at
  0.67, and 16 at 1.17. Everything above was measured with it off.

## Parity

`Reality/Scripts/parity.sh` draws each neutral scene in `Reality/Parity` twice
on a Mac from the same Swift source: with Apple's RealityKit, and with the port
through ANGLE, the GLES that Chrome and the Windows build use. It compares the
two as linear, floating-point pictures and fails outside the scene's tolerance.

```bash
Reality/Scripts/parity.sh                      # against the pictures kept here
Reality/Scripts/parity.sh --record             # Apple's drawn again first
Reality/Scripts/on-device.sh <serial> parity   # drawn on Android instead
```

- **Shading:** within 2% of Apple's value, or 0.004 where dark. A scene that
  allows more says why.
- **Edges:** a pixel off by more than that still passes if its value lies
  between those of Apple's pixels around it, for samples fall differently
  within a pixel. In every scene at most 0.1% of the pixels may fail both.
- **Behaviour** (transforms, bounds, animation, picking): exact numbers from
  Apple in host tests, to float precision.

Apple's pictures are kept as small fixtures, so CI checks the port on a
machine whose GPU can't run RealityKit. The probes behind the light and tone
tables are kept beside them, to run again for a new version of the system.

An emulator, a browser and Windows check that each platform draws the same
picture as the Mac's ANGLE. Only a real phone says how fast.

## Speed on phones

Measured by `Reality/Scripts/on-device.sh <serial> bench` on a Galaxy M31
(Mali-G72 MP3, a mid-range phone of 2020): hills that fill the view under one
sun, in milliseconds a frame with four samples. The phone runs its GPU at 1,053 MHz
until it has been busy for a minute or two, and then at 764: **the second
number is what a game gets for long,** worked out here from the two clocks.
Keep the phone awake meanwhile: with its screen off it slows its memory, and
everything takes three times as long.

| Triangles | 1600 × 720 | 2340 × 1080 | 1120 × 503 |
|---|---|---|---|
| 2,000 | 8.3, then 11.4 ms | 17.9 | 4.2, then 5.8 |
| 100,000 | 11.9, then 16.4 | 22.8 | 6.9, then 9.5 |
| 200,000 | 13.9, then 19.2 | 25.5 | 8.4, then 11.6 |
| 400,000 | 17.1, then 23.6 | 29.6 | 10.8, then 14.9 |
| 800,000 | 21.4, then 29.5 | 35.6 | 14.3, then 19.7 |
| 1,600,000 | 34.9, then 48.1 | 58.3 | 23.8, then 32.8 |

- **Pixels cost most:** at 1080p an empty scene already misses 60 frames a
  second. A 3D picture of about 1120 × 500, under an interface at the screen's
  own size, is what this phone holds at 60.
- **Four samples** cost 1 to 3 ms with up to 200,000 triangles, 5 with 400,000
  and 16 with 1.6 million, where they no longer fit in tile memory: past
  500,000 triangles in view they are kept in renderbuffers, for 5 ms more at
  1600 × 720. What `drawsDepthFirst` draws first counts too.
- **A shadow** adds 9 to 13 ms at 1600 × 720: its filter takes nine looks a
  pixel. While nothing in it moves its map isn't drawn again, which saves 1 to
  3 ms.
- **Each draw costs the CPU** 13 to 18 µs, most of it in the driver and
  whatever it draws: at 60 frames a second there is time for some 500 draws, at
  30 for 1,500. Batching is not optional.
- **Choosing a material by instance** in the pixels' shader cost 16% more, so
  only instances of one material go together.

Many models, of four parts and 500 triangles each, at 1600 × 720 on the faster
clock, in milliseconds a frame. *Alike* ones are entities that share a mesh and
its materials, which the port sends together; *instances* are one entity's:

| Models | All different | Alike | Instances | Instances, in shadow |
|---|---|---|---|---|
| 100 | 10.0 | 10.6 | 10.6 | 18.0 |
| 400 | 28.2 | 20.3 | 18.2 | 31.2 |
| 1,000 | 75.7 | 36.1 | 32.6 | 56.3 |
| 2,000 | 119.1 | 62.5 | 55.7 | 96.5 |
| 4,000 | | 111.3 | 95.1 | |

And the CPU's part of it at full speed, measured on a picture too small to keep
the GPU busy (a phone slows its CPU until it is busy for some 70% of the frame,
so its share of a frame the GPU holds up says nothing):

| Models | All different | Alike | Alike, in shadow | Instances | Instances, in shadow |
|---|---|---|---|---|---|
| 100 | 5.3 | 1.6 | 2.9 | 0.3 | 0.5 |
| 400 | 29.8 | 5.3 | 10.3 | 1.0 | 1.2 |
| 1,000 | 79.5 | 13.4 | 22.8 | 2.3 | 2.7 |
| 2,000 | | 27.0 | 47.3 | 4.8 | 5.0 |

- **Small models cost the GPU** some 20 to 25 µs each, in view, and nearly as much in
  a shadow map drawn that frame. 1,000 of these are 500,000 triangles, which
  as hills would take 19 ms rather than 33: many small triangles are dearer
  than few large ones.
- **Entities cost the CPU** about 13 µs a model of four parts even when they are
  alike, and 23 with a shadow; instances 2 to 3. What stands still in hundreds
  belongs in instances.

Behind an `SKView`, whose interface stays at the screen's 1080 × 2340
(`Reality/Demo` before it had reeds: five shapes and 140 posts, shadows all over
the screen):

| Render scale | The 3D picture | A frame | Frames a second |
|---|---|---|---|
| 1 | 1080 × 2340 | 37.3 ms | 27 |
| 0.7 | 756 × 1638 | 20.9 | 48 |
| 0.5 | 540 × 1170 | 16.7 | 60 |

Characters of 30 joints, up to four to a vertex, on a lit floor that fills the
view, every joint moving in every frame (`on-device.sh <serial> characters`),
in milliseconds a frame at 1600 × 720:

| Characters | 1,000 triangles | In shadow | 3,000 triangles | In shadow |
|---|---|---|---|---|
| 1 | 7.9, then 10.9 | 13.0, then 17.9 | 7.9, then 10.9 | 13.1, then 18.1 |
| 25 | 8.9, then 12.3 | 14.6, then 20.1 | 9.8, then 13.5 | 16.2, then 22.3 |
| 50 | 9.9, then 13.6 | 16.3, then 22.5 | 11.7, then 16.1 | 19.4, then 26.7 |
| 100 | 12.0, then 16.5 | 19.7, then 27.2 | 15.7, then 21.6 | 25.8, then 35.6 |
| 200 | 15.3, then 21.1 | 26.8, then 36.9 | 27.6, then 38.0 | 44.1, then 60.8 |
| 400 | 22.9, then 31.6 | 39.7, then 54.7 | 42.4, then 58.4 | 67.3, then 92.8 |

And at 1120 × 503:

| Characters | 1,000 triangles | In shadow | 3,000 triangles | In shadow |
|---|---|---|---|---|
| 1 | 3.9, then 5.4 | 6.6, then 9.1 | 3.9, then 5.4 | 6.6, then 9.1 |
| 25 | 4.7, then 6.5 | 7.9, then 10.9 | 5.5, then 7.6 | 9.2, then 12.7 |
| 50 | 5.3, then 7.3 | 9.2, then 12.7 | 6.8, then 9.4 | 11.7, then 16.1 |
| 100 | 6.8, then 9.4 | 11.8, then 16.3 | 9.9, then 13.6 | 16.1, then 22.2 |
| 200 | 10.4, then 14.3 | 16.3, then 22.5 | 17.2, then 23.7 | 23.5, then 32.4 |
| 400 | 16.7, then 23.0 | 26.3, then 36.2 | 29.6, then 40.8 | 46.0, then 63.4 |

- **On the GPU** a character in view costs 0.04 ms for 1,000 triangles and 0.08
  for 3,000, and some 1.6 times that with a shadow. The floor and its shadow
  are most of the frame until there are a hundred or so.
- **On the CPU** each pose that changes costs some 40 to 50 µs, with what
  sends its entity. Copies of eight poses (`MeshInstancesComponent`) take the
  GPU as long and the CPU next to nothing: 2 ms for 400, where a pose each
  takes 12 to 25.
- **Clips cost next to nothing on top** (`on-device.sh <serial> clips`): 200
  characters take 7.4 ms of the CPU with poses that are ready made, 7.5 playing a
  clip each and 8.1 with two clips blended, against 4.3 standing still.
- **Past 500,000 triangles in view,** here with 200 of 3,000, the frame is drawn
  another way (above) and jumps by some 4 ms.

Point and spot lights beside a sun, on bare ground that fills the view, so that
each pixel is lit once (`on-device.sh <serial> lights`):

| Local lights | 1600 × 720 | 1120 × 503 |
|---|---|---|
| None | 8.3, then 11.4 ms | 4.2, then 5.8 |
| 1 over all of it | 15.1, then 20.8 | 7.8, then 10.8 |
| 2 | 19.2, then 26.5 | 9.9, then 13.6 |
| 4 | 26.2, then 36.1 | 13.5, then 18.6 |
| 8 | 39.5, then 54.4 | 20.3, then 28.0 |
| 16 small ones, three or four over any one place | 26.4, then 36.4 | 13.6, then 18.7 |
| 200 such | 29.6, then 40.8 | 15.4, then 21.2 |

- **It counts how many reach a pixel, not how many there are:** each costs 3.5 ms
  over the whole of a 1600 × 720 picture, much as a sun does, and the first 3 ms
  more. 200 small ones cost what 16 larger ones do. Keep the
  `attenuationRadius` short.
- **Small triangles make lights dearer,** as they do all shading: with 1,000
  models of 500 triangles in view one light over all of them takes 29 ms at
  1600 × 720 where bare ground takes 7.
- **The CPU** takes 1 to 2 ms for 200 of them, whatever is in the scene.
- **A spot light's shadow** took 10 to 16 ms more with those models, more than
  half of it the CPU's, which goes through all that casts.

Tufts of 500 triangles, one entity's copies, on a lit floor, still and swayed by
a geometry modifier (`on-device.sh <serial> modifiers`), in milliseconds a frame
on the faster clock:

| Tufts | 1600 × 720 | Swaying | In shadow | Swaying | 1120 × 503 | Swaying | In shadow | Swaying |
|---|---|---|---|---|---|---|---|---|
| 100 | 9.4 | 9.6 | 15.2 | 16.1 | 5.2 | 5.3 | 8.3 | 9.2 |
| 400 | 14.0 | 14.8 | 22.2 | 25.0 | 9.0 | 9.6 | 14.2 | 16.4 |
| 1,000 | 28.2 | 29.4 | 41.5 | 47.7 | 19.3 | 20.2 | 28.4 | 32.6 |
| 2,000 | 43.3 | 44.2 | 66.3 | 74.5 | 31.7 | 32.8 | 47.5 | 55.0 |

- **Moving vertices costs next to nothing** in view: a millisecond at most in
  these. With a shadow it is 1 to 8 ms more, because the map is drawn
  again each frame, where one of still things is kept.
- **The CPU** does nothing for it, however many sway.

An environment beside a sun (`on-device.sh <serial> environments`):

| | 1600 × 720 | 1120 × 503 |
|---|---|---|
| Bare ground, none | 8.3, then 11.4 ms | 4.2, then 5.8 |
| One environment | 11.7, then 16.1 | 6.0, then 8.3 |
| Between two | 12.4, then 17.1 | 6.3, then 8.7 |

- **It costs what one more sun does,** 3.4 ms over the whole of a 1600 × 720
  picture, whatever is in it: use it in place of the second and third suns that
  stand for the sky. With 1,000 models of 500 triangles in view it was 16 ms, for
  small triangles make it dearer as they do lights.
- **Making one takes a frame or more,** the first time it is drawn: 26 ms from a
  picture of 256 × 128, 45 from 1024 × 512 and 0.3 s from 4096 × 2048, most of
  that spent sending the picture. Show each while the game loads.

### Picking

In milliseconds of the CPU's on the M31, for a ray across a scene of so many
entities (`on-device.sh <serial> picking`):

| Entities | Boxes | Capsules | Hulls of 250 faces |
|---|---|---|---|
| 100 | 0.11 | 0.05 | 0.05 |
| 1,000 | 0.58 | 0.45 | 0.45 |
| 5,000 | 2.3 | 2.3 | 2.3 |

- **A ray goes through every entity,** and most of its time is spent getting past
  those that have nothing to meet. A tap can afford it; hundreds of rays a frame
  through thousands of entities can't.
- **One static mesh** of 20,000 triangles takes 0.004 ms a ray.
- **Making shapes takes longer:** 4 ms for a hull of 500 points on a ball, 9 for
  that of a mesh of 20,000 triangles and 63 for such a static mesh. The `async`
  calls do it off the main actor.

### What it leans on

- Instance transforms go to the GPU as they lie in `LowLevelInstanceData`.
- Skinning happens in the vertex shader, from a texture that holds
  the frame's joints, three rows of a matrix each; nothing is skinned on the
  CPU, which works out each pose only when it changed. Posed entities that share
  a mesh and its materials go in one draw.
- Draws are sorted by the state they need, by mesh, and front to back; those
  that ignore depth keep their place among the rest.
- A shadow map is drawn again only when a caster or its light moved, and a
  scene with no shadows pays nothing for them. Once 200,000 triangles of it, and
  an eighth of the whole, have stood still for a few frames, they are kept in a
  map of their own, and only the rest is drawn over a copy. That takes 4 MB more
  for each light with a shadow.
- Where only depth is wanted, a mesh's places are joined, whatever normals and
  colours keep them apart, and nothing else of it is read (`GLOutline`). That is
  begun once the mesh has stayed as it is for eight frames, and twice as long
  each time it changed after all. It goes through 40,000 indices a frame, and
  then holds a second copy of them and 12 bytes a place.

Where a rich scene's time goes, measured on one of 1.5 million triangles at
1120 × 700, twice as many as it has pixels, with the sun still:

| | The frame |
|---|---|
| Every triangle in one flat colour | 47 ms |
| Lit and shaded by the port | 91 |
| With a surface shader of the game's: five textures, noise and 14 lamps | 199 |
| The same, `drawsDepthFirst` | 151 |

- **Shading costs, not vertices.** A GPU shades at least four pixels for each
  triangle, however small it is, and those behind others too. Triangles much
  smaller than a pixel are shaded many times over for one pixel that shows:
  simpler models from afar save the most, and then a shorter shader, with what
  doesn't move baked into textures.
- **`RealityGLRenderer.drawsDepthFirst`** draws the depth of everything first
  and shades only what shows. It costs 15 to 20 ms here, and saves 48 with the
  long shader; with the port's lighting alone it loses 14. Try it both ways.
  What has holes is left out of it, and a scene in which something solid ignores
  depth or leaves none is drawn as without it.

## Order of work

Each step draws something, and has its parity scenes and its tests:

1. This document. *Built.*
2. Metal's stand-ins as protocols, and copies done at `commit()`. *Built.*
3. The package, the harness and a lit mesh, with the phone benchmark. *Built.*
4. Shadows. *Built.*
5. Textures and custom shaders in pairs. *Built.*
6. Instancing, and alike draws sent together. *Built.*
7. The backdrop under an `SKView`, on Android, the web and Windows. *Built.*
8. A whole scene of over a million triangles, on every platform. *Built:
   `Reality/Demo` with `-Stones 4000`.*
9. Skeletons, clips and blending. *Built.*
10. Point and spot lights, picking, geometry modifiers, light from an
    environment. *Built.*
11. `PlatformReality` and the shader pair checker. *Built.*

## Not matched

- **Local lights:** past 255 that reach into view the faintest are left out, and
  Apple's has no such end. Not there at all is what came with version 27:
  `ProjectiveTexture`, `SurroundingsLight`, `layers`, a spot light's size and its
  shadow's quality.
- **Under a light that turns** little by little, a shadow's edge creeps in uneven
  steps on both sides, but not in the same ones: off by a third of the map's
  texel on Apple, as a rule, and by a fifth here.
- **Environments:** `EnvironmentResource(named:in:)`, its `skybox`, an
  `EnvironmentLightingConfigurationComponent` (which changed nothing on Apple as
  we measured it) and a `VirtualEnvironmentProbeComponent` aren't there. A game
  that shows its sky draws it itself, on a ball round the camera.
- **An `ImageBasedLightReceiverComponent`** holds its light on Apple. Here it
  doesn't, as it is often the entity itself or one above it: keep it in the
  scene, where it has to be to light anything.
- **A plain normal** leans by some 0.003 on Apple, towards −u and −v of the mesh,
  as if from a normal map of bytes whose middle isn't quite 0. A light that
  falls aslant is up to 1% brighter or dimmer by it, and more where it only
  grazes. Here it is straight.
- **Picking:** of 1,500 random scenes with 24 rays each, 19 had one that came out
  otherwise: a triangle given twice is met once on Apple, and a hull's faces that
  are almost in one plane differ by a millimetre or two. In two of them
  Apple's met something it shouldn't have, or missed it. Asked for all, a ray
  through an edge that two triangles share mostly meets both on Apple, and here
  as often one of them. Here no ray gets through
  a mesh between two triangles; on Apple 3% of those aimed at such an edge from
  30 m do, and more from farther off.
- **Thin hulls:** Apple's of points almost in one plane, or a millimetre across,
  often leaves out some of their rim, or can't be made at all. Here they hold
  all their points.
- **An entity scaled to nothing** along all three axes can still be met on Apple.
- **A static mesh of a `LowLevelMesh`** is made on Apple as if each part began at
  the first index and a strip never began again, is empty if its positions have
  four floats, and stops the game if a part's numbers reach past the index
  buffer. Here a part is the triangles it draws, as far as there are indices. An
  index past the vertices is an error here, and on Apple only that triangle is
  lost.
- **`Scene.convexCast`,** `ModelEntity`'s initializers with a `collisionShape`
  and `mass`, and a `LowLevelMesh`'s shapes from positions other than floats
  aren't there.
- **`MeshResource.contents`** can't be read back, nor its contents be replaced.
- **From joints to none:** an entity whose mesh had a skeleton and is given one
  without goes on showing the old mesh on Apple. A second change of mesh to
  other joints keeps the first one's poses there, and draws them wrong. Here
  both show what they should.
- **`jointTransforms` and `jointNames`** answer for the last mesh on Apple until
  the next frame, and a pose set while the model is nil is kept for the next one.
- **A ball flattened to exactly nothing** is black here under a sun and lit by
  half on Apple, and so is a flattened box that is turned. Such a model has no
  normals. An environment lights it on both, not quite alike.
- **Not in a `CustomMaterial`:** clearcoat, `textureCoordinateTransform`, choosing
  the uvs of a plain material and swizzles on its slots, and in its shaders `uv3`
  to `uv7`, the hover state and a surface's `instance_id`. None of it compiles.
- **Bumps finer than a pixel** come out as each GPU rounds them.
- **A model with no material** is striped magenta on Apple, plain magenta
  here.
- **Surfaces in one place,** in a scene of more than 24 parts that are all of
  one kind: the last entity's shows on Apple. The port draws those that share a
  mesh and a material together, where the first of them is, so one of those
  doesn't cover what came between.
- **The shadow of a mirrored light** (a negative scale) differs, and Apple's own
  is odd: it blackens much of the floor.
- **`Shadow.cascades`**, new in the 27 systems, isn't there yet.
- **`MeshDescriptor`'s `.polygons`** isn't there yet.
- **A clip that names only some joints,** or leaves out their scale, rotation or
  translation, draws what it leaves out towards none at all on Apple while it is
  there in part. Here that stays as it is. Added over another (`isAdditive`), it
  doubles what it leaves out on Apple.
- **Additive clips** in a group count twice on Apple. One that takes another's
  place in the same layer differs a little as they fade.
- **Views of views** (`AnimationView`) that each have trims, offsets, repeats or
  fills, a group's clip whose offset is as long as itself, and groups that
  overlap and are blended in part come out otherwise in some cases.
- **Told to fade out while its entity is disabled,** a clip hangs on Apple: it
  never moves nor ends again. Here it fades and ends.
- **Turned round halfway:** a clip whose controller's `speed` is set below 0 and
  back, or that fades then, may tell its start or a loop a frame off, and one
  with an offset may be a frame off itself.
- **An eased clip with both a trim and an offset** is eased a little otherwise.
- **As a clip is heard to have ended,** what other clips move may still be where it
  was a frame before; on Apple all are in this frame's place by then.
- **Moved within the scene and played on as what it was under leaves,** by who
  hears of that, an entity hangs on the new clip's first frame on Apple. Here it
  plays.
- **A root's `parent`** is nil; on Apple it is an anchor of the renderer's.
- **Not there yet, of animation:** `OrbitAnimation`, `BlendTreeAnimation`, clips
  of parameters, `AnimationLibraryComponent` and `store(in:)`,
  playing on another clock (`clock:`) or without moving the entity
  (`separateAnimatedValue:`), the handoff `.stop`, `AnimationGroup.additive`,
  events of components (`componentType:`), and `SceneEvents`.
