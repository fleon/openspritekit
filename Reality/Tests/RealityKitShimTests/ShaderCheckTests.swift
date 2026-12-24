import Foundation
@testable import RealityParity
import Testing

/// Needs a Mac with an ANGLE (`Port.angle`).
@Suite(.enabled(if: Port.angle != nil)) struct ShaderCheckTests {
    private func file(_ name: String, _ text: String) -> ShaderCheck.File { .init(name: name, text: text) }

    private let metal = """
    // [[visible]] void gone(realitykit::surface_parameters params) {}
    [[visible]]
    void brick(realitykit::surface_parameters params) { params.surface().set_roughness(1); }
    void [[visible]] glass(surface_parameters params) {}
    fragment float4 grade(Post in [[stage_in]]) { return 1; }
    float helper(float x) { return x; }

    """

    @Test func findsWhatMetalHas() {
        #expect(ShaderCheck.metal(in: file("a.metal", metal)) == [
            .init(name: "brick", kind: .surface, place: "a.metal:3"), .init(name: "glass", kind: .surface, place: "a.metal:4"), .init(name: "grade", kind: .post, place: "a.metal:5"),
        ])
    }

    @Test func holdsTwinsToEachOther() throws {
        _ = try #require(Port())
        func problems(_ glsl: String, metal other: String = "", excepted: Set<String> = []) -> [String] {
            ShaderCheck.problems(metal: [file("a.metal", metal + other)], glsl: [file("a.glsl", glsl)], excepted: excepted)
        }
        let brick = "void brick() { surface_set_roughness(1.0); }\n", glass = "void glass() { surface_set_opacity(0.5); }\n", grade = "void grade() { post_set_color(texture(post_picture, post_uv()).rgb); }\n"
        #expect(problems(brick + glass + grade) == [])
        #expect(problems(brick + grade) == ["a.metal:4: the surface shader glass has no twin in GLSL"])
        #expect(problems(brick + grade, excepted: ["glass"]) == [])
        #expect(problems(brick + glass + grade + "void more() {}\n") == ["a.glsl: more has no twin in Metal"])
        #expect(problems(brick + glass + "void grade() {}\n") == ["a.metal:5: grade is a post effect in Metal and a surface shader in a.glsl"])
        #expect(problems(brick + glass + grade, metal: "[[visible]] void wave(realitykit::geometry_parameters params) {}") == ["a.metal:7: wave is a geometry modifier, which there are none of off Apple"])
        // By the file's own line.
        let broken = problems(brick + "void glass() {\n    surface_set_opacity(nothing);\n}\n" + grade)
        #expect(!broken.isEmpty && broken.allSatisfy { $0.hasPrefix("a.glsl:3: ") && $0.hasSuffix("(in glass)") }, "\(broken)")
        let lost = problems(brick + glass + grade.replacingOccurrences(of: "post_picture", with: "post_pictures"))
        #expect(!lost.isEmpty && lost.allSatisfy { $0.hasPrefix("a.glsl:3: ") && $0.hasSuffix("(in grade)") }, "\(lost)")
    }

    /// The demo's own, which the guide points at.
    @Test func theDemosAgree() throws {
        #expect(try ShaderCheck.run([URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../Demo/Shaders").standardized.path]))
    }
}
