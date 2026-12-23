import Foundation
import RealityKitShim
@testable import RealityParity
import Testing

/// Every parity scene drawn through ANGLE, against Apple's picture of it.
/// Needs a Mac with an ANGLE (`Port.angle`).
@Suite(.serialized, .enabled(if: Port.angle != nil)) struct PictureTests {
    @Test func scenesLookAlike() throws {
        let port = try #require(Port())
        for scene in ParityScene.all {
            let apple = try Picture(contentsOf: AppleNumbers.folder.appendingPathComponent("\(scene.name).picture"))
            let result = Comparison(apple: apple, port: try port.draw(scene), tolerance: scene.tolerance)
            #expect(result.outliers <= scene.outliers, "\(scene.name): \(result)")
        }
    }

    /// A game's shader that doesn't compile stands out, and takes nothing else
    /// with it.
    @Test func aBrokenShaderIsMagenta() throws {
        let port = try #require(Port())
        let library = try #require(MTLCreateSystemDefaultDevice()).makeLibrary(source: "void broken() { surface_set_base_color(1); }", options: nil)
        let scene = ParityScene(name: "broken", width: 64, height: 32) { renderer in
            renderer.cameraSettings.isToneMappingEnabled = false
            renderer.cameraSettings.colorBackground = .color(gray(0))
            renderer.orthographic(from: V3(0, 5, 0.01), height: 2)
            renderer.sun(from: V3(0, 5, 1), lux: 1000, shadow: .init(shadowProjection: .fixed(zNear: 0.1, zFar: 30, orthographicScale: 6), depthBias: 1))
            renderer.add(.generatePlane(width: 1.5, depth: 1.5), [try CustomMaterial(surfaceShader: .init(named: "broken", in: library), lightingModel: .lit)], at: V3(-1, 0, 0))
            renderer.add(.generatePlane(width: 1.5, depth: 1.5), [UnlitMaterial(color: .white)], at: V3(1, 0, 0))
        }
        let picture = try port.draw(scene)
        func pixel(_ x: Int) -> [Float] { Array(picture.values[(16 * 64 + x) * 4..<(16 * 64 + x) * 4 + 4]) }
        #expect(pixel(16) == [1, 0, 1, 1])
        #expect(pixel(48).allSatisfy { abs($0 - 1) < 0.01 })
    }
}
