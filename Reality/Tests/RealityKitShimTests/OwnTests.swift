import Foundation
@testable import RealityParity
@testable import RealityGLES
import Testing
@Suite(.serialized) struct OwnTests {
    @Test func measureOwn() throws {
        try FileManager.default.createDirectory(atPath: "/tmp/own", withIntermediateDirectories: true)
        let port = try #require(Port())
        for between: Int32 in [0, 1, 2, 0] {
            for name in ["own-shaders", "environments-apart"] {
                let start = Date()
                print("OWN", try port.measureOwn(#require(ParityScene.all.first { $0.name == name }), between: between, seconds: Double(ProcessInfo.processInfo.environment["OWN_SECONDS"] ?? "45")!), "in", Int(Date().timeIntervalSince(start)))
            }
        }
    }
}
