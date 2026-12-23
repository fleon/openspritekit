import Foundation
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
}
