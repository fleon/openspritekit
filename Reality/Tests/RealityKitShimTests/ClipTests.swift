@testable import RealityParity
import Testing

struct ClipTests {
    /// Runs in which Apple's does what the port leaves alone
    /// (`Docs/RealityKit.md`, "Not matched").
    private static let odd: Set<String> = ["grouped 8", "viewed 1"]

    /// Clips stepped through, against Apple's numbers for the same steps.
    @Test func matchApple() throws {
        let apple = try AppleNumbers.load("clips.json", as: [String: [Float]].self)
        let port = try Clips.measure()
        #expect(apple.keys.sorted() == port.keys.sorted())
        for (name, numbers) in apple.sorted(by: { $0.key < $1.key }) {
            let mine = port[name] ?? [], isAlike = numbers.count == mine.count && zip(numbers, mine).allSatisfy { abs($0 - $1) <= 4e-3 * max(1, abs($0)) }
            #expect(isAlike != Self.odd.contains(name), "\(name): \(Self.firstOff(numbers, mine))")
        }
    }

    /// The first step that differs. Each ends in -200.
    private static func firstOff(_ apple: [Float], _ port: [Float]) -> String {
        for (step, (a, b)) in zip(apple.split(separator: -200), port.split(separator: -200)).enumerated() where a.count != b.count || zip(a, b).contains(where: { abs($0 - $1) > 4e-3 * max(1, abs($0)) }) {
            return "step \(step), Apple \(Array(a)), port \(Array(b))"
        }
        return "\(apple.count) numbers, \(port.count) of the port's"
    }
}
