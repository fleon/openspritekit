#if SPRITEKIT_SHIM
// How Metal describes a mesh's memory, as far as `LowLevelMesh` takes it. The
// rest of Metal's names are the 2D shim's; these are only of use in 3D, so
// they live here, where a 2D game doesn't carry them.

public enum MTLIndexType: UInt, Sendable {
    case uint16 = 0
    case uint32 = 1
}

/// `lineStrip` and `point` as well as Apple's triangles: GLES has all five.
public enum MTLPrimitiveType: UInt, Sendable {
    case point = 0
    case line = 1
    case lineStrip = 2
    case triangle = 3
    case triangleStrip = 4
}

public enum MTLVertexStepFunction: UInt, Sendable {
    case constant = 0
    case perVertex = 1
    case perInstance = 2
}

public enum MTLVertexFormat: UInt, Sendable {
    case invalid = 0
    case uchar2 = 1, uchar3, uchar4
    case char2, char3, char4
    case uchar2Normalized, uchar3Normalized, uchar4Normalized
    case char2Normalized, char3Normalized, char4Normalized
    case ushort2, ushort3, ushort4
    case short2, short3, short4
    case ushort2Normalized, ushort3Normalized, ushort4Normalized
    case short2Normalized, short3Normalized, short4Normalized
    case half2, half3, half4
    case float, float2, float3, float4
    case int, int2, int3, int4
    case uint, uint2, uint3, uint4
    case int1010102Normalized
    case uint1010102Normalized
}
#endif
