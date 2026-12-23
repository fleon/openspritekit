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
            for (offset, entity) in Array(sequence).enumerated() {
                entity.removeFromParent()
                entity.rendererCount += 1
                renderer.roots.insert(entity, at: index + offset)
            }
        }

        public mutating func append<S>(contentsOf sequence: S) where S: Sequence, S.Element: Entity { insert(contentsOf: sequence, beforeIndex: endIndex) }

        public mutating func remove(_ child: Entity) {
            if let index = renderer.roots.firstIndex(where: { $0 === child }) { remove(at: index) }
        }

        public mutating func remove(at index: Int) { renderer.roots.remove(at: index).rendererCount -= 1 }

        public mutating func removeAll() {
            for index in indices.reversed() { remove(at: index) }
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
            guard descriptor.colorTextures[0] is RuntimeTexture else { throw RealityRendererError("the texture isn't one of the runtime's") }
            colorTextures = descriptor.colorTextures
            viewports = descriptor.viewports
        }
    }

    fileprivate var roots: [Entity] = []
    /// The camera last drawn from, which goes on being used while there is
    /// no other, as Apple's does.
    private var lastCamera: Entity?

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

    @MainActor public init() throws {}

    @MainActor public func update(_ deltaTime: TimeInterval) throws {}

    @preconcurrency @MainActor public func updateAndRender(
        deltaTime: TimeInterval, cameraOutput: CameraOutput,
        whenScheduled: (@Sendable (RealityRenderer) -> Void)? = nil,
        onComplete: (@Sendable (RealityRenderer) -> Void)? = nil
    ) throws {
        guard let executor = RealityExecution.executor else { throw RealityRendererError("nothing draws in 3D: no executor is registered") }
        try update(deltaTime)
        guard let texture = cameraOutput.colorTextures[0] as? RuntimeTexture else { return }
        try executor.draw(makeFrame(width: texture.width, height: texture.height, viewport: cameraOutput.viewports[0]), into: texture)
        whenScheduled?(self)
        onComplete?(self)
    }

    /// The frame as it stands, for an output of this many pixels.
    @MainActor public func makeFrame(width: Int, height: Int, viewport: CameraOutput.RelativeViewport = .init(originX: 0, originY: 0, width: 1, height: 1)) -> RealityFrame {
        if let activeCamera, activeCamera.hasCamera { lastCamera = activeCamera }
        // A camera has to be somewhere in the renderer's own hierarchy.
        let camera = lastCamera.flatMap { camera in roots.contains { $0 === camera.root } ? camera : nil }
        return RealityFrame(roots: roots, camera: camera, settings: cameraSettings, width: width, height: height, viewport: viewport)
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
