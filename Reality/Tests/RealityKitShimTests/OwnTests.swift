import Foundation
@testable import RealityParity
@testable import RealityGLES
import Testing
@Suite(.serialized) struct OwnTests {
    @Test func measureOwn() throws {
        listenToMetal()
        let port = try #require(Port()), seconds = Double(ProcessInfo.processInfo.environment["OWN_SECONDS"] ?? "20")!
        for round in 0..<(seconds < 10 ? 1 : 10) {
            for name in round % 3 == 2 ? ["environments-apart"] : ["own-shaders"] {
                var count = 0, usual = [String](repeating: "", count: 3), others = 0
                try port.measureOwn(#require(ParityScene.all.first { $0.name == name }), seconds: seconds, before: { metalSaid = [] }) { frame, off, sum in
                    count += 1
                    let said = metalSaid, words = said.map(\.0).joined(separator: ", ")
                    if off == 0, usual[frame] == "" { usual[frame] = words; print("OWN usual", name, frame, words) }
                    if off == 0, words != usual[frame] { others += 1; if others < 4 { print("OWN other passes but right", name, count, frame, words) } }
                    if off > 0 {
                        print("OWN OFF", name, "picture", count, "frame", frame, "off", off, "sum", sum, words == usual[frame] ? "SAME PASSES" : "OTHER PASSES", words)
                        for (word, stack) in said { print("OWN   ", word, places(stack)) }
                    }
                }
                print("OWN round", round, name, count, "pictures,", others, "right with other passes")
            }
        }
    }
}
