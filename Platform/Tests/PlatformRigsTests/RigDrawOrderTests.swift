import Foundation
import Testing
import SpriteKitShim
@testable import PlatformRigs

/// Four squares in a row, untinted, whose `swap` animation keys the draw order.
private enum DrawOrderRig {
    static func json(drawOrder: [[String: Any]]) -> [String: Any] {
        let names = ["a", "b", "c", "d"]
        return [
            "bones": [["name": "root"]],
            "slots": names.map { ["name": $0, "bone": "root", "attachment": $0] },
            "skins": [[
                "name": "default",
                "attachments": Dictionary(uniqueKeysWithValues: names.map { ($0, [$0: ["width": 10, "height": 10]]) }),
            ]],
            "animations": [
                "swap": ["drawOrder": drawOrder],
                "idle": ["bones": ["root": ["rotate": [["time": 0, "value": 0], ["time": 1, "value": 10]]]]],
            ],
            "atlas": Dictionary(uniqueKeysWithValues: names.enumerated().map { ($1, [Double($0 * 10), 0, 10, 10]) }),
        ]
    }

    /// `a` drawn two places later from 0.5, the setup order again from 1.
    static let swap: [[String: Any]] = [
        ["time": 0.5, "offsets": [["slot": "a", "offset": 2]]],
        ["time": 1],
    ]

    static func data(_ drawOrder: [[String: Any]] = swap) -> RigData? {
        RigData(json: json(drawOrder: drawOrder), textureURL: URL(fileURLWithPath: "/dev/null"))
    }
}

@Suite("Draw order keys")
struct RigDrawOrderTests {
    // White RGBA, as Apple has it: `SKTexture(color:size:)` is the shim's alone.
    private let texture = SKTexture(data: Data(repeating: 255, count: 64 * 16 * 4), size: CGSize(width: 64, height: 16))

    @Test("Each key's offsets move their slots, the rest keeping their order (SkeletonJson)")
    func reading() throws {
        let rig = try #require(DrawOrderRig.data())
        let swap = try #require(rig.animations["swap"])
        let timeline = try #require(swap.timelines.first { $0.kind == .drawOrder })
        #expect(timeline.times == [0.5, 1])
        #expect(timeline.drawOrders.count == 2)
        #expect(timeline.drawOrders[0] == [1, 2, 0, 3])
        #expect(timeline.drawOrders[1] == nil)
        #expect(swap.duration == 1)

        // Two moves at once, one of them back.
        let two = try #require(DrawOrderRig.data([["time": 0, "offsets": [["slot": "b", "offset": -1], ["slot": "d", "offset": -2]]]]))
        #expect(two.animations["swap"]?.timelines.first?.drawOrders.first == [1, 3, 0, 2])
    }

    @Test("The pose draws in the key's order from its time, and in the setup order before")
    func posing() throws {
        let pose = RigPose(data: try #require(DrawOrderRig.data()))
        #expect(pose.drawOrder == [0, 1, 2, 3])
        pose.setAnimation(0, "swap", loop: false)
        pose.advance(0.4)
        #expect(pose.drawOrder == [0, 1, 2, 3])
        pose.advance(0.2)
        #expect(pose.drawOrder == [1, 2, 0, 3])
        pose.advance(0.5)
        #expect(pose.drawOrder == [0, 1, 2, 3])
    }

    @Test("An animation that takes over puts the setup order back (mixing out)")
    func mixingOut() throws {
        let pose = RigPose(data: try #require(DrawOrderRig.data()))
        pose.setAnimation(0, "swap", loop: true)
        pose.advance(0.6)
        #expect(pose.drawOrder == [1, 2, 0, 3])
        pose.setAnimation(0, "idle", loop: true)
        pose.advance(0.01)
        #expect(pose.drawOrder == [0, 1, 2, 3])
    }

    @Test("Each slot's parts stand at its place in the draw order")
    func stacking() throws {
        let rig = RigNode(data: try #require(DrawOrderRig.data()), texture: texture, slotZ: 1)
        func z(_ slot: Int) -> CGFloat? { rig.parts[slot].values.first?.zPosition }
        #expect((0..<4).map { z($0) } == [0, 1, 2, 3])
        rig.play("swap", loop: true)
        rig.pose.advance(0.6)
        rig.render()
        #expect((0..<4).map { z($0) } == [2, 0, 1, 3])
    }

    @Test("A skeleton colour tints a rig whose own art never does")
    func skeletonColor() throws {
        let rig = RigNode(data: try #require(DrawOrderRig.data()), texture: texture)
        #expect(!rig.data.tintsColor)
        #expect(rig.meshes.count == 4)
        #expect(rig.meshes.allSatisfy { !$0.tinted })
        rig.pose.skeletonColor = RigData.Color(r: 0.3, g: 0.3, b: 0.3, a: 1)
        rig.render()
        #expect(rig.meshes.count == 4)
        #expect(rig.meshes.allSatisfy { $0.tinted })
        #expect(rig.parts.allSatisfy { $0.count == 1 && $0.values.allSatisfy { $0.parent === rig.content } })
        #expect(rig.content.children.count == 4)
        // White again keeps the tinted parts.
        rig.pose.skeletonColor = .white
        rig.render()
        #expect(rig.meshes.allSatisfy { $0.tinted })
    }

    @Test("A paused rig on screen shows its tinted parts at once")
    func skeletonColorWhilePaused() throws {
        let rig = RigNode(data: try #require(DrawOrderRig.data()), texture: texture)
        let scene = SKScene(size: CGSize(width: 100, height: 100))
        scene.addChild(rig)
        let view = SKView(frame: CGRect(x: 0, y: 0, width: 100, height: 100))
        view.presentScene(scene)
        rig.isPaused = true
        rig.pose.skeletonColor = RigData.Color(r: 0.3, g: 0.3, b: 0.3, a: 1)
        rig.render()
        #expect(rig.meshes.allSatisfy { $0.tinted && !$0.needsPriming })
    }
}
