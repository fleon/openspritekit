@testable import RealityParity
import Testing
@Test func leaveOut() throws {
    let port = try #require(Port())
    for name in ["shapes", "environments-apart", "moved-by-sun", "faded", "own-shaders", "instances", "bright-cube"] { try port.leaveOut(#require(ParityScene.all.first { $0.name == name })) }
}
@Test func wrongFrames() throws {
    let port = try #require(Port())
    for round in 0..<6 {
        for name in ["own-shaders", "own-shaders", "environments-apart", "shapes", "moved-by-sun", "faded"] { try port.wrongFrames(#require(ParityScene.all.first { $0.name == name }), seconds: 20) }
    }
}
