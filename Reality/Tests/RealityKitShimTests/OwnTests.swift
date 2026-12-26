import Foundation
@testable import RealityParity
@testable import RealityGLES
import Testing
@Suite(.serialized) struct OwnTests {
    @Test func measureOwn() throws {
        listenToMetal()
        let port = try #require(Port()), seconds = Double(ProcessInfo.processInfo.environment["OWN_SECONDS"] ?? "20")!
        for name in ["own-shaders", "environments-apart"] {
            for tag in ["a", "b"] { try port.fillUp(#require(ParityScene.all.first { $0.name == name }), [16, 32, 64, 128, 256, 512, 1000, 2000, 16], tag: tag) }
        }
        for round in 0..<(seconds < 10 ? 1 : 8) {
            for name in round % 3 == 2 ? ["environments-apart"] : ["own-shaders"] {
                var count = 0, usual = [String](repeating: "", count: 3), others = 0, right: [Int: [(String, UInt64)]] = [:], kinds: [String: Int] = [:]
                try port.measureOwn(#require(ParityScene.all.first { $0.name == name }), seconds: seconds, before: { (metalSaid, encoderSaid) = ([], []) }) { frame, off, sum in
                    count += 1
                    // What differs from the frame before with the same number that was right.
                    let told = encoderSaid
                    if let last = right[frame] {
                        let where_ = zip(told, last).enumerated().filter { $1.0.0 != $1.1.0 || $1.0.1 != $1.1.1 }.map { "\($0):\($1.0.0)" }
                        let words = "\(told.count) told, \(told.count == last.count ? "as many" : "not as many"), \(where_.count) otherwise: \(where_.prefix(12).joined(separator: " "))"
                        if off > 0 { print("OWN OFF TOLD", name, count, frame, words) } else { kinds["\(frame) " + words, default: 0] += 1 }
                    }
                    if off == 0 { right[frame] = told }
                    let said = metalSaid, words = said.map(\.0).joined(separator: ", ")
                    if off == 0, usual[frame] == "" { usual[frame] = words; print("OWN usual", name, frame, words) }
                    if off == 0, words != usual[frame] { others += 1; if others < 4 { print("OWN other passes but right", name, count, frame, words) } }
                    if off > 0 {
                        print("OWN OFF", name, "picture", count, "frame", frame, "off", off, "sum", sum, words == usual[frame] ? "SAME PASSES" : "OTHER PASSES", words)
                        for (word, stack) in said { print("OWN   ", word, places(stack)) }
                    }
                }
                for (words, times) in kinds.sorted(by: { $0.value > $1.value }).prefix(8) { print("OWN right told", name, "×\(times)", words) }
                print("OWN round", round, name, count, "pictures,", others, "right with other passes")
            }
        }
    }
}
