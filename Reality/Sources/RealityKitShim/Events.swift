#if SPRITEKIT_SHIM
import SpriteKitShim

/// Something a renderer tells those that asked.
public protocol Event: Sendable {}

/// What an event can come from.
public protocol EventSource {}

extension Entity: EventSource {}

/// Handlers are called for as long as this is held on to.
public struct EventSubscription {
    fileprivate let token: Token
    public func cancel() {
        // What goes with it may cancel it again.
        let old = token.handler
        token.handler = nil
        withExtendedLifetime(old) {}
    }

    final class Token {
        let type: any Event.Type
        weak var source: Entity?
        /// Still known once the source is no more, for the end of its clips.
        let sourceID: ObjectIdentifier?
        /// Nil once cancelled, with all it held on to.
        fileprivate(set) var handler: ((any Event) -> Void)?

        init(_ type: any Event.Type, _ source: Entity?, _ handler: @escaping (any Event) -> Void) {
            self.type = type
            self.source = source
            sourceID = source.map(ObjectIdentifier.init)
            self.handler = handler
        }
    }
}

/// Who has asked a renderer for what.
struct EventSubscribers {
    private struct Weak { weak var token: EventSubscription.Token? }
    private var all: [Weak] = []

    mutating func add(_ token: EventSubscription.Token) -> EventSubscription {
        all.removeAll { $0.token == nil }
        all.append(Weak(token: token))
        return EventSubscription(token: token)
    }

    func tell<E: Event>(_ event: E, of source: Entity?, _ id: ObjectIdentifier) {
        for each in all {
            guard let token = each.token, let handler = token.handler, token.type == E.self, token.sourceID == nil || token.sourceID == id && token.source === source else { continue }
            handler(event)
        }
    }
}

extension RealityRenderer {
    /// `handler` is called with each such event, or each from one entity,
    /// until what this returns is cancelled or let go.
    @MainActor public func subscribe<E: Event>(to event: E.Type, on sourceObject: (any EventSource)? = nil, _ handler: @escaping (E) -> Void) -> EventSubscription {
        subscribers.add(.init(event, sourceObject as? Entity) { if let event = $0 as? E { handler(event) } })
    }

    @MainActor func tell<E: Event>(_ event: E, of source: Entity) { subscribers.tell(event, of: source, ObjectIdentifier(source)) }
    /// Of one that is no more.
    @MainActor func tell<E: Event>(_ event: E, ofGone id: ObjectIdentifier) { subscribers.tell(event, of: nil, id) }
}

public enum AnimationEvents {
    public struct PlaybackStarted: Event {
        public let playbackController: AnimationPlaybackController
    }

    /// It got to its end. One that repeats does so once, after the last time.
    public struct PlaybackCompleted: Event {
        public let playbackController: AnimationPlaybackController
    }

    /// It has begun again.
    public struct PlaybackLooped: Event {
        public let playbackController: AnimationPlaybackController
    }

    /// It is over: it got to its end, was stopped, or gave way to another.
    public struct PlaybackTerminated: Event {
        public let playbackController: AnimationPlaybackController
    }
}
#endif
