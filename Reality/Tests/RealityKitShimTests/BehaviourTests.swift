@testable import RealityParity
import Testing

/// Transforms, facing, conversions and bounds, against Apple's numbers for
/// the same calls.
struct BehaviourTests {
    @Test func matchesApple() throws {
        let apple = try AppleNumbers.load("behaviour.json", as: [String: [Float]].self)
        let port = try Behaviour.measure()
        #expect(apple.keys.sorted() == port.keys.sorted())
        for (name, numbers) in apple {
            let mine = port[name] ?? []
            #expect(AppleNumbers.difference(numbers, mine) < 1e-4, "\(name): Apple \(numbers), port \(mine)")
        }
    }
}
