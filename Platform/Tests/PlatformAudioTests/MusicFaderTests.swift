#if !SPRITEKIT_SHIM
import AVFoundation
import PlatformServices
import Testing
@testable import PlatformAudio

@MainActor
struct MusicFaderTests {
    private let engine = AVAudioEngine()
    private let ended = Locked<[String]>([])

    private func node(at volume: Float) -> AVAudioPlayerNode {
        let node = AVAudioPlayerNode()
        engine.attach(node)
        node.volume = volume
        return node
    }

    /// The main thread is held for all of it, as by a screen being built.
    @Test func aBusyMainThreadHoldsNoFadeUp() {
        let fader = MusicFader(), comes = node(at: 0), goes = node(at: 0.4)
        fader.fade(comes, to: 0.4, over: 0.1) { [ended] in ended.withLock { $0.append("came") } }
        fader.fade(goes, to: 0, over: 0.1) { [ended] in ended.withLock { $0.append("went") } }
        #expect(comes.volume < 0.4)
        #expect(goes.volume > 0)
        for _ in 0..<100 where ended.withLock({ $0.count }) < 2 { usleep(20_000) }
        #expect(comes.volume == 0.4)
        #expect(goes.volume == 0)
        #expect(ended.withLock { $0.sorted() } == ["came", "went"])
    }

    @Test func aFadeOfNoLengthIsOverAtOnce() {
        let fader = MusicFader(), node = node(at: 0)
        fader.fade(node, to: 0.7, over: 0) { [ended] in ended.withLock { $0.append("came") } }
        #expect(node.volume == 0.7)
        #expect(ended.withLock { $0 } == ["came"])
    }

    /// One in place of another goes on from where that was; one called off stays there.
    @Test func onlyTheLastFadeOfANodeEnds() {
        let fader = MusicFader(), turned = node(at: 0), left = node(at: 0.5)
        fader.fade(turned, to: 1, over: 60) { [ended] in ended.withLock { $0.append("first") } }
        fader.fade(turned, to: 0, over: 0.05) { [ended] in ended.withLock { $0.append("second") } }
        fader.fade(left, to: 0, over: 60) { [ended] in ended.withLock { $0.append("left") } }
        fader.cancel(left)
        let volume = left.volume
        for _ in 0..<100 where ended.withLock({ $0.isEmpty }) { usleep(20_000) }
        #expect(turned.volume == 0)
        #expect(left.volume == volume)
        #expect(ended.withLock { $0 } == ["second"])
    }
}
#endif
