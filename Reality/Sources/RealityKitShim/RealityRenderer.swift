#if SPRITEKIT_SHIM
import Foundation
import SpriteKitShim

public enum AntialiasingMode: Hashable, Sendable {
    case none
    case multisample4X
}

/// Draws entities into a texture.
public class RealityRenderer {
    /// The renderer's roots. A view of the renderer: changing it changes the
    /// renderer.
    @MainActor public struct EntityCollection: @MainActor RealityKitShim.EntityCollection {
        let renderer: RealityRenderer

        public var startIndex: Int { 0 }
        public var endIndex: Int { renderer.roots.count }
        public var count: Int { renderer.roots.count }
        public func index(after i: Int) -> Int { i + 1 }
        public subscript(index: Int) -> Entity { renderer.roots[index] }

        public mutating func insert<S>(contentsOf sequence: S, beforeIndex index: Int) where S: Sequence, S.Element: Entity {
            var index = index
            for entity in Array(sequence) {
                // One that is here already keeps its place.
                if entity.renderer === renderer { continue }
                entity.betweenScenes(to: renderer) {
                    entity.leaveHierarchy()
                    entity.renderer = renderer
                    renderer.roots.insert(entity, at: Swift.min(index, renderer.roots.count))
                }
                index += 1
            }
        }

        public mutating func append<S>(contentsOf sequence: S) where S: Sequence, S.Element: Entity { insert(contentsOf: sequence, beforeIndex: endIndex) }

        public mutating func remove(_ child: Entity) {
            if let index = renderer.roots.firstIndex(where: { $0 === child }) { remove(at: index) }
        }

        /// The last one takes its place, as on Apple.
        public mutating func remove(at index: Int) {
            let root = renderer.roots[index]
            root.betweenScenes(to: nil) { renderer.take(root) }
        }

        public mutating func removeAll() {
            // The first, and the others from the last on, as Apple's.
            let all = renderer.roots, gone = AnimationPlayer.isAnyPlaying ? AnimationPlayer.leave(all.prefix(1) + all.dropFirst().reversed(), renderer) : []
            // With those that whoever heard of it has added.
            for entity in renderer.roots { entity.renderer = nil }
            renderer.roots = []
            AnimationPlayer.finish(gone, in: renderer)
        }

        public mutating func replaceAll<S>(_ children: S) where S: Sequence, S.Element: Entity {
            let children = Array(children)
            removeAll()
            append(contentsOf: children)
        }
    }

    public struct CameraSettings {
        public struct ColorBackground {
            enum Value {
                case color(SIMD4<Float>)
                case outputTexture
            }

            let value: Value

            public static func color(_ color: CGColor) -> ColorBackground { ColorBackground(value: .color(SIMD4(linear: color))) }
            /// Leaves what the texture holds, and draws over it.
            public static func outputTexture() -> ColorBackground { ColorBackground(value: .outputTexture) }
        }

        public var isToneMappingEnabled = true
        /// Clear, unless set.
        public var colorBackground = ColorBackground(value: .color(SIMD4()))
        public var antialiasing = AntialiasingMode.multisample4X
    }

    public struct CameraOutput {
        /// Where in the texture to draw, as fractions of it, from its top
        /// left.
        public struct RelativeViewport {
            public var originX: Double
            public var originY: Double
            public var width: Double
            public var height: Double

            public init(originX: Double, originY: Double, width: Double, height: Double) {
                self.originX = originX
                self.originY = originY
                self.width = width
                self.height = height
            }
        }

        public struct Descriptor {
            public var colorTextures: [any MTLTexture]
            public var viewports: [RelativeViewport]

            public static func singleProjection(colorTexture: any MTLTexture) -> Descriptor {
                Descriptor(colorTextures: [colorTexture], viewports: [RelativeViewport(originX: 0, originY: 0, width: 1, height: 1)])
            }
        }

        public let colorTextures: [any MTLTexture]
        public let viewports: [RelativeViewport]

        public init(_ descriptor: Descriptor) throws {
            guard descriptor.colorTextures.count == 1, descriptor.viewports.count == 1 else {
                throw RealityRendererError("off Apple a camera output is one texture and one viewport")
            }
            guard let texture = descriptor.colorTextures[0] as? RuntimeTexture else { throw RealityRendererError("the texture isn't one of the runtime's") }
            guard texture.pixelBuffer == nil else { throw RealityRendererError("nothing is drawn into a pixel buffer's texture") }
            colorTextures = descriptor.colorTextures
            viewports = descriptor.viewports
        }
    }

    fileprivate(set) var roots: [Entity] = []

    @MainActor fileprivate func takeRoot(at index: Int) {
        roots.swapAt(index, roots.count - 1)
        roots.removeLast().renderer = nil
    }

    @MainActor func take(_ root: Entity) {
        if let index = roots.firstIndex(where: { $0 === root }) { takeRoot(at: index) }
    }

    @MainActor public var entities: EntityCollection {
        get { EntityCollection(renderer: self) }
        set {
            guard newValue.renderer !== self else { return }
            var mine = EntityCollection(renderer: self)
            mine.replaceAll(Array(newValue))
        }
    }

    public var activeCamera: Entity?
    public var cameraSettings = CameraSettings()

    /// What is all round, by which everything lit is lit that no
    /// `ImageBasedLightComponent` lights.
    public struct ImageBasedLight {
        public var resource: EnvironmentResource?
        /// How many times over it is doubled.
        public var intensityExponent: Float = 0
    }

    @MainActor public var lighting = ImageBasedLight()

    @MainActor public init() throws {}

    /// All the time it was told has gone by.
    private var time: TimeInterval = 0

    var subscribers = EventSubscribers()

    @MainActor private(set) lazy var scene = Scene(self)

    /// Moves everything that is animated on.
    @MainActor public func update(_ deltaTime: TimeInterval) throws {
        time += deltaTime
        AnimationPlayer.update(self, by: deltaTime)
    }

    /// What a queue waits for, or tells others, round a frame. Off Apple there
    /// is one queue, where all that came before is done.
    public struct MetalEventAction {
        public let event: any MTLEvent
        public let value: UInt64

        public static func wait(for event: any MTLEvent, value: UInt64) -> MetalEventAction { MetalEventAction(event: event, value: value) }
        public static func signal(_ event: any MTLEvent, value: UInt64) -> MetalEventAction { MetalEventAction(event: event, value: value) }
    }

    @preconcurrency @MainActor public func updateAndRender(
        deltaTime: TimeInterval, cameraOutput: CameraOutput,
        whenScheduled: (@Sendable (RealityRenderer) -> Void)? = nil,
        onComplete: (@Sendable (RealityRenderer) -> Void)? = nil,
        actionsBeforeRender: [MetalEventAction] = [], actionsAfterRender: [MetalEventAction] = []
    ) throws {
        guard let executor = RealityExecution.executor else { throw RealityRendererError("nothing draws in 3D: no executor is registered") }
        try update(deltaTime)
        // As Apple's, which then tells nobody either.
        guard activeCamera != nil else { return }
        // With no camera in it the texture is left as it is.
        if let texture = cameraOutput.colorTextures[0] as? RuntimeTexture,
           let frame = makeFrame(width: texture.width, height: texture.height, viewport: cameraOutput.viewports[0]) {
            try executor.draw(frame, into: texture)
        }
        whenScheduled?(self)
        onComplete?(self)
    }

    private var hadShadowLights = false

    /// The frame as it stands, for an output of this many pixels. Nil with
    /// nothing to see it by.
    @MainActor public func makeFrame(width: Int, height: Int, viewport: CameraOutput.RelativeViewport = .init(originX: 0, originY: 0, width: 1, height: 1)) -> RealityFrame? {
        // A camera has to be somewhere in the renderer's own hierarchy.
        guard let camera = activeCamera, camera.hasCamera, camera.root.renderer === self, camera.isEnabledInHierarchy else { return nil }
        let frame = RealityFrame(roots: roots, camera: camera, settings: cameraSettings, lighting: lighting, width: width, height: height, viewport: viewport, time: Float(time), expectsShadows: hadShadowLights)
        hadShadowLights = frame.hasShadowLights
        return frame
    }
}

public struct RealityRendererError: Error, CustomStringConvertible {
    public let description: String
    public init(_ description: String) { self.description = description }
}

/// Who draws the frames: the GLES renderer, which registers itself.
@MainActor public protocol RealityExecutor: AnyObject {
    func draw(_ frame: RealityFrame, into texture: RuntimeTexture) throws
}

public enum RealityExecution {
    @MainActor public static weak var executor: (any RealityExecutor)?
}

extension Entity {
    var root: Entity {
        var root = self
        while let parent = root.parentEntity { root = parent }
        return root
    }

    var hasCamera: Bool {
        components.has(OrthographicCameraComponent.self) || components.has(PerspectiveCameraComponent.self)
    }
}
#endif
