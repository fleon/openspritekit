#if !SPRITEKIT_SHIM
import Metal
import SpriteKitShim

/// The game's own way from what `RealityRenderer` drew to the screen, such as
/// its own tone mapping, where Apple's is turned off: a Metal fragment function
/// that is run for each of the screen's pixels (`Docs/RealityKit.md`, "A post
/// effect of the game's").
@available(iOS 18.0, tvOS 26.0, macCatalyst 18.0, *)
public struct RealityPostEffect {
    /// What the function has as `values[0]` to `values[3]`. More are ignored.
    public var values: [SIMD4<Float>]
    let pipeline: any MTLRenderPipelineState

    public init(named name: String, in library: any MTLLibrary, values: [SIMD4<Float>] = []) throws {
        guard let function = library.makeFunction(name: name) else { throw RealityBackdropError("there is no shader named \(name)") }
        pipeline = try Painter.shared.get().pipeline(function)
        self.values = values
    }

    static let valueCount = 4
}

/// What puts pictures on the screen.
struct Painter {
    static let shared = Result { try Painter() }
    static let format = MTLPixelFormat.bgra8Unorm

    let device: any MTLDevice
    let queue: any MTLCommandQueue
    let plain: any MTLRenderPipelineState
    private let vertex: any MTLFunction

    private init() throws {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else { throw RealityBackdropError("no Metal device") }
        let library = try device.makeLibrary(source: Self.source, options: nil)
        guard let vertex = library.makeFunction(name: "port_cover"), let fragment = library.makeFunction(name: "port_present") else { throw RealityBackdropError("no shaders") }
        self.device = device
        self.queue = queue
        self.vertex = vertex
        plain = try Self.pipeline(vertex, fragment, device)
    }

    func pipeline(_ fragment: any MTLFunction) throws -> any MTLRenderPipelineState { try Self.pipeline(vertex, fragment, device) }

    private static func pipeline(_ vertex: any MTLFunction, _ fragment: any MTLFunction, _ device: any MTLDevice) throws -> any MTLRenderPipelineState {
        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.vertexFunction = vertex
        descriptor.fragmentFunction = fragment
        descriptor.colorAttachments[0].pixelFormat = format
        return try device.makeRenderPipelineState(descriptor: descriptor)
    }

    /// One triangle over all of it. The plain way out is what the port's
    /// `Shaders.present` does: from linear Display P3 to sRGB.
    private static let source = """
    #include <metal_stdlib>
    using namespace metal;
    struct Cover { float4 position [[position]]; float2 uv [[user(post_uv)]]; };
    vertex Cover port_cover(uint index [[vertex_id]]) {
        float2 corner = float2((index & 1) << 2, (index & 2) << 1);
        return { float4(corner - 1.0, 0.0, 1.0), float2(corner.x, 2.0 - corner.y) * 0.5 };
    }
    fragment float4 port_present(Cover in [[stage_in]], texture2d<float> picture [[texture(0)]]) {
        constexpr sampler smooth(filter::linear);
        float3 p3 = picture.sample(smooth, in.uv).rgb;
        float3 color = saturate(float3x3(float3(1.224940, -0.0420569, -0.0196376), float3(-0.224940, 1.0420569, -0.0786361), float3(0.0, 0.0, 1.0982735)) * p3);
        return float4(select(1.055 * pow(color, 1.0 / 2.4) - 0.055, color * 12.92, color <= 0.0031308), 1.0);
    }
    """
}
#endif
