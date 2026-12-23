// On Apple's platforms the port is RealityKit itself, so code that builds on
// both sides imports this module alone. Elsewhere it stands on the 2D shim's
// Metal, simd and colour types.
#if SPRITEKIT_SHIM
@_exported import SpriteKitShim
#else
@_exported import RealityKit
#endif
