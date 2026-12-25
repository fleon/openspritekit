import Foundation
@testable import RealityParity
import Testing

/// Needs a Mac with an ANGLE (`Port.angle`) and Metal's compiler, which Xcode
/// has apart.
@Suite(.enabled(if: Port.angle != nil && ShaderCheck.hasCompiler)) final class ShaderCheckTests {
    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent("shader check \(UUID().uuidString)")

    init() throws { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
    deinit { try? FileManager.default.removeItem(at: folder) }

    private func write(_ name: String, _ text: String) throws -> String {
        let file = folder.appendingPathComponent(name)
        try text.write(to: file, atomically: true, encoding: .utf8)
        return file.path
    }

    private func short(_ line: String) -> String { line.replacingOccurrences(of: folder.path + "/", with: "") }

    private let metal = """
    #include <metal_stdlib>
    #include <RealityKit/RealityKit.h>
    using namespace metal;
    // [[visible]] void gone(realitykit::surface_parameters params) {}
    [[visible]]
    void brick(realitykit::surface_parameters params) { params.surface().set_roughness(1); }
    void glass [[visible]] (const realitykit::surface_parameters params) {}
    fragment float4 grade() { return 1; }
    float helper(float x) { return x; }

    """

    private func functions(_ text: String) throws -> [String] {
        try ShaderCheck.metal(at: write("a.metal", text)).map { "\($0.name) \($0.kind) \(short($0.place))" }
    }

    @Test func findsWhatMetalHas() throws {
        let found = ["brick surface a.metal:6", "glass surface a.metal:7", "grade post a.metal:8"]
        #expect(try functions(metal) == found)
        #expect(try functions(metal.replacingOccurrences(of: "\n", with: "\r\n")) == found)
    }

    @Test func findsWhatOnlyTheCompilerCan() throws {
        _ = try write("shared.h", "[[visible]] void shared(realitykit::surface_parameters params) {}\n")
        let found = try functions("""
        #include <metal_stdlib>
        #include <RealityKit/RealityKit.h>
        namespace rk = realitykit;
        #define SURFACE(name) [[visible]] void name(rk::surface_parameters params)
        SURFACE(made) { params.surface().set_roughness(1); }
        #if 0
        SURFACE(left) {}
        #else
        [[stitchable]] void taken(rk::surface_parameters params) {}
        #endif
        namespace game { [[visible]] void inside(rk::surface_parameters params) {} }
        [[visible]] void wave(rk::geometry_parameters params) {}
        [[visible]] float number(float x) { return x; }
        [[fragment]] metal::float4 grade() { return 1; }
        vertex metal::float4 corner() { return 1; }
        #include "shared.h"
        """).sorted()
        #expect(found == ["game::inside surface a.metal:11", "grade post a.metal:14", "made surface a.metal:5", "shared surface shared.h:1", "taken surface a.metal:9", "wave geometry a.metal:12"])
    }

    /// The one for older systems has no twin, and needs none.
    @Test func copiesHaveOneTwin() throws {
        _ = try #require(Port())
        let header = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../Metal/MeshCopies.h").standardizedFileURL.path
        let metal = try write("copies.metal", """
        #include "\(header)"
        static void swayAt(realitykit::geometry_parameters params, uint copy) { params.geometry().set_model_position_offset(float3(copy)); }
        MESH_COPIES(sway)
        """)
        #expect(ShaderCheck.problems(metal: [metal], glsl: [.init(name: "a.glsl", text: "void sway() { geometry_set_model_position_offset(float3(float(geometry_instance_id()))); }")]) == [])
    }

    @Test func namesFilesAsTheyAre() throws {
        let file = try write("caf\u{E9} \"one\".metal", metal)
        #expect(try ShaderCheck.metal(at: file).map(\.place) == [6, 7, 8].map { "\(file):\($0)" })
    }

    @Test func holdsTwinsToEachOther() throws {
        _ = try #require(Port())
        func problems(_ glsl: String, metal other: String = "", excepted: Set<String> = []) throws -> [String] {
            ShaderCheck.problems(metal: [try write("a.metal", metal + other)], glsl: [.init(name: "a.glsl", text: glsl)], excepted: excepted).map(short)
        }
        let brick = "void brick() { surface_set_roughness(1.0); }\n", glass = "void glass() { surface_set_opacity(0.5); }\n", grade = "void grade() { post_set_color(texture(post_picture, post_uv()).rgb); }\n"
        #expect(try problems(brick + glass + grade) == [])
        #expect(try problems(brick + grade) == ["a.metal:7: the surface shader glass has no twin in GLSL"])
        #expect(try problems(brick + grade, excepted: ["glass"]) == [])
        #expect(try problems(brick + glass + grade + "// more()\nvoid\nmore() {}\n") == ["a.glsl:6: more has no twin in Metal"])
        #expect(try problems(brick + glass + "void grade() {}\n") == ["a.metal:8: grade is a post effect in Metal and a surface shader in a.glsl"])
        let wave = "[[visible]] void wave(realitykit::geometry_parameters params) {}"
        #expect(try problems(brick + glass + grade, metal: wave) == ["a.metal:10: the geometry modifier wave has no twin in GLSL"])
        #expect(try problems(brick + glass + grade + "void wave() { geometry_set_model_position_offset(float3(0.0, sin(uniforms_time()), 0.0)); }\n", metal: wave) == [])
        #expect(try problems(brick + glass + grade + "void wave() { geometry_set_uv0(texture(textures_custom, geometry_uv0()).xy); }\n", metal: wave) == [])
        #expect(try problems(brick + glass + grade + "void wave() { surface_set_opacity(1.0); }\n", metal: wave) == ["a.metal:10: wave is a geometry modifier in Metal and a surface shader in a.glsl"])
        // What tells neither can be both.
        #expect(try problems(brick + glass + grade + "void wave() { uniforms_time(); }\n", metal: wave) == [])
        let torn = try problems(brick + glass + grade + "void wave() {\n    geometry_set_normal(nothing);\n}\n", metal: wave)
        #expect(!torn.isEmpty && torn.allSatisfy { $0.hasPrefix("a.glsl:5: ") && $0.hasSuffix("(in wave)") }, "\(torn)")
        // A name of the game's own isn't the port's.
        #expect(try problems("float post_sharpness() { return 1.0; }\nvoid brick() { surface_set_roughness(post_sharpness()); }\n" + glass + grade) == [])
        // Nor does a macro make one of all that is in its file.
        #expect(try problems("#define OUT(c) post_set_color(c)\n" + brick + glass + "void grade() { OUT(texture(post_picture, post_uv()).rgb); }\n") == [])
        #expect(try problems("#ifndef OUT\n#define OUT(c) post_set_color(c)\n#endif\n" + brick + glass + "void grade() { OUT(texture(post_picture, post_uv()).rgb); }\n#undef OUT\n") == [])
        // One a macro names is there, whatever it comes to be called.
        #expect(try problems("#define MAKE(n) float n(float x)\nMAKE(hash) { return fract(x * 7.0); }\nvoid brick() { surface_set_roughness(hash(2.0)); }\n" + glass + grade) == [])
        // By the file's own line.
        let broken = try problems(brick + "void glass() {\n    surface_set_opacity(nothing);\n}\n" + grade)
        #expect(!broken.isEmpty && broken.allSatisfy { $0.hasPrefix("a.glsl:3: ") && $0.hasSuffix("(in glass)") }, "\(broken)")
        let lost = try problems(brick + glass + grade.replacingOccurrences(of: "post_picture", with: "post_pictures"))
        #expect(!lost.isEmpty && lost.allSatisfy { $0.hasPrefix("a.glsl:3: ") && $0.hasSuffix("(in grade)") }, "\(lost)")
        #expect(try problems(brick + glass + grade, metal: "float bad() { return nothing; }") == ["a.metal:10: use of undeclared identifier 'nothing'"])
    }

    @Test func looksInFolders() throws {
        // The demo's own, which the guide points at.
        let demo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../Demo/Shaders").standardized.path
        #expect(try ShaderCheck.run([demo]))
        // The same files are the same files, and a folder can be called anything.
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("odd.metal"), withIntermediateDirectories: true)
        #expect(try ShaderCheck.run([demo, demo + "/../Shaders", folder.path]))
        #expect(try !ShaderCheck.run([demo, folder.path + "/none"]))
    }
}
