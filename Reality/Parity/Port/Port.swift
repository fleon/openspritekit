import CRealityGL
import Foundation
import RealityGLES
import RealityKitShim
import SpriteKitShim

/// The port's side: draws the scenes, on a Mac through ANGLE.
@MainActor struct Port {
    let renderer = RealityGLRenderer()

    #if os(macOS)
    /// The folder of an ANGLE for a Mac: the caller's, the one
    /// `Reality/Scripts/angle.sh` fetches, or the Android emulator's.
    static var angle: String? {
        if let named = ProcessInfo.processInfo.environment["ANGLE_DIR"] { return named }
        let fetched = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../../Vendor/angle").standardized.path
        let emulator = FileManager.default.homeDirectoryForCurrentUser.path + "/Library/Android/sdk/emulator/lib64/gles_angle"
        return [fetched, emulator].first { FileManager.default.fileExists(atPath: $0 + "/libGLESv2.dylib") }
    }

    /// Nil on a machine with no ANGLE.
    init?() {
        guard let folder = Self.angle else { return nil }
        if let problem = reality_gl_open(folder) {
            print("ANGLE: \(String(cString: problem))")
            return nil
        }
        start()
    }
    #else
    init?() {
        #if os(Android)
        if let problem = reality_gl_open_headless() {
            print("GLES: \(String(cString: problem))")
            return nil
        }
        start()
        #else
        return nil
        #endif
    }
    #endif

    private func start() {
        renderer.register()
        // Another port's context, if there was one, isn't this one.
        renderer.contextWillGo()
        MetalExecution.executor = Device.shared
    }

    /// There is a device while something draws for it.
    private final class Device: MetalCommandExecutor {
        nonisolated(unsafe) static let shared = Device()
        func enqueue(_ commandBuffer: RuntimeCommandBuffer) { commandBuffer.complete() }
    }

    func texture(width: Int, height: Int) throws -> RuntimeTexture {
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba16Float, width: width, height: height, mipmapped: false)
        descriptor.usage = [.renderTarget, .shaderRead]
        guard let texture = MTLCreateSystemDefaultDevice()?.makeTexture(descriptor: descriptor) as? RuntimeTexture else { throw RealityRendererError("no texture") }
        return texture
    }

    /// A scene as Apple's picture has it, or some frames later with no time gone.
    func draw(_ scene: ParityScene, again: Int = 0) throws -> Picture {
        let texture = try texture(width: scene.width, height: scene.height)
        let reality = try RealityRenderer()
        try scene.build(reality)
        var target = RealityRenderer.CameraOutput.Descriptor.singleProjection(colorTexture: texture)
        target.viewports = [scene.viewport]
        try reality.updateAndRender(deltaTime: 1 / 60, cameraOutput: .init(target))
        if let change = scene.change {
            try change(reality)
            try reality.updateAndRender(deltaTime: 1 / 60, cameraOutput: .init(target))
        }
        for _ in 0..<again { try reality.updateAndRender(deltaTime: 0, cameraOutput: .init(target)) }
        return Picture(width: scene.width, height: scene.height, values: try renderer.read(texture))
    }

    /// How many of a scene's pixels a backdrop (`RealityBackdrop`) puts on a
    /// screen in another colour, or another place, than sRGB has for them.
    /// With `isTurned`, through a function of the scene's own that turns the
    /// picture over both ways, halves its light and swaps red and blue.
    func misplaced(_ scene: ParityScene, isTurned: Bool = false) throws -> Int {
        let picture = try draw(scene)
        let reality = try RealityRenderer()
        try scene.build(reality)
        let backdrop = RealityBackdrop(reality, gl: renderer)
        if isTurned {
            let library = try MTLCreateSystemDefaultDevice()?.makeLibrary(source: "void turn() { post_set_color(texture(post_picture, 1.0 - post_uv()).bgr * post_value(3).w); }", options: nil)
            backdrop.postEffect = try library.map { try RealityPostEffect(named: "turn", in: $0, values: [SIMD4(), SIMD4(), SIMD4(), SIMD4(0, 0, 0, 0.5)]) }
        }
        backdrop.render(width: scene.width, height: scene.height, elapsed: 1 / 60)
        // Off the view and back, for which all it draws into is made again.
        backdrop.wasTakenAway()
        backdrop.render(width: scene.width, height: scene.height, elapsed: 1 / 60)

        let shown = screen(backdrop, scene)

        // Linear Display P3 to linear sRGB, a row a channel.
        let toSRGB: [SIMD3<Float>] = [SIMD3(1.22494, -0.22494, 0), SIMD3(-0.0420569, 1.0420569, 0), SIMD3(-0.0196376, -0.0786361, 1.0982735)]
        var count = 0
        for y in 0..<scene.height {
            for x in 0..<scene.width {
                let from = (isTurned ? (scene.height - y) * scene.width - 1 - x : y * scene.width + x) * 4, to = ((scene.height - 1 - y) * scene.width + x) * 4
                let light = SIMD3(picture.values[from], picture.values[from + 1], picture.values[from + 2])
                let isAlike = (0..<3).allSatisfy { channel in
                    if isTurned { return abs(Double(min(max(light[2 - channel] / 2, 0), 1)) * 255 - Double(shown[to + channel])) <= 1 }
                    let value = Double(min(max((light * toSRGB[channel]).sum(), 0), 1))
                    let encoded = value <= 0.0031308 ? value * 12.92 : 1.055 * pow(value, 1 / 2.4) - 0.055
                    return abs(encoded * 255 - Double(shown[to + channel])) <= 1
                }
                if !isAlike { count += 1 }
            }
        }
        return count
    }

    /// One made outside the renderer, as the shell's thread does. 0 if it can't be.
    static func program(vertex: String, fragment: String) -> UInt32 {
        let program = glCreateProgram()
        for (type, source) in [(GL_VERTEX_SHADER, vertex), (GL_FRAGMENT_SHADER, fragment)] {
            let shader = glCreateShader(GLenum(type))
            source.withCString { text in
                var text: UnsafePointer<GLchar>? = text
                glShaderSource(shader, 1, &text, nil)
            }
            glCompileShader(shader)
            glAttachShader(program, shader)
            glDeleteShader(shader)
        }
        glLinkProgram(program)
        return program
    }

    /// What a backdrop puts on a screen of a scene's size, black before.
    private func screen(_ backdrop: RealityBackdrop, _ scene: ParityScene) -> [UInt8] {
        var screen: GLuint = 0, colour: GLuint = 0
        glGenRenderbuffers(1, &colour)
        glBindRenderbuffer(GLenum(GL_RENDERBUFFER), colour)
        glRenderbufferStorage(GLenum(GL_RENDERBUFFER), GLenum(GL_RGBA8), GLsizei(scene.width), GLsizei(scene.height))
        glGenFramebuffers(1, &screen)
        glBindFramebuffer(GLenum(GL_FRAMEBUFFER), screen)
        glFramebufferRenderbuffer(GLenum(GL_FRAMEBUFFER), GLenum(GL_COLOR_ATTACHMENT0), GLenum(GL_RENDERBUFFER), colour)
        glViewport(0, 0, GLsizei(scene.width), GLsizei(scene.height))
        glClearColor(0, 0, 0, 1)
        glClear(GLbitfield(GL_COLOR_BUFFER_BIT))
        backdrop.present()
        var shown = [UInt8](repeating: 0, count: scene.width * scene.height * 4)
        glReadPixels(0, 0, GLsizei(scene.width), GLsizei(scene.height), GLenum(GL_RGBA), GLenum(GL_UNSIGNED_BYTE), &shown)
        glBindFramebuffer(GLenum(GL_FRAMEBUFFER), 0)
        glDeleteFramebuffers(1, &screen)
        glDeleteRenderbuffers(1, &colour)
        return shown
    }

    /// Whether the last picture stays, whole, while the programs of the next are
    /// built beside the frames, and the next is then as one that was waited for:
    /// a scene in a new context, and one more model in it that takes others.
    /// And how many frames went by.
    func buildsBeside(_ scene: ParityScene) throws -> (isRight: Bool, frames: Int) {
        renderer.contextWillGo()
        func add(_ reality: RealityRenderer) throws {
            var glow = surface(color(0.2, 0.6, 0.9), roughness: 0.4)
            glow.blending = .transparent(opacity: 0.5)
            glow.baseColor.texture = .init(try RealityParity.texture(4, 4) { x, y in SIMD4(Float(x) / 3, Float(y) / 3, 1, 1) })
            reality.add(.generateSphere(radius: 0.7), [glow]).components.set(OpacityComponent(opacity: 0.7))
        }
        var frames = 0
        func pictures(isBeside: Bool) throws -> [[UInt8]] {
            let reality = try RealityRenderer(), backdrop = RealityBackdrop(reality, gl: renderer)
            backdrop.buildsBeside = isBeside
            try scene.build(reality)
            func draw() { backdrop.render(width: scene.width, height: scene.height, elapsed: 0) }
            func finish() {
                while backdrop.isHeld, frames < 100_000 {
                    draw()
                    frames += 1
                }
            }
            draw()
            var pictures = isBeside ? [screen(backdrop, scene)] : []
            finish()
            pictures.append(screen(backdrop, scene))
            try add(reality)
            draw()
            if isBeside { pictures.append(screen(backdrop, scene)) }
            finish()
            return pictures + [screen(backdrop, scene)]
        }
        let beside = try pictures(isBeside: true), waited = try pictures(isBeside: false)
        let none = (0..<scene.width * scene.height).flatMap { _ in [0, 0, 0, 255] as [UInt8] }
        // ANGLE's Metal rounds a few pixels of a context's first frame otherwise.
        func isAlike(_ a: [UInt8], _ b: [UInt8]) -> Bool { zip(a, b).allSatisfy { abs(Int($0) - Int($1)) <= 2 } }
        return (zip(beside, [none, waited[0], waited[0], waited[1]]).allSatisfy(isAlike) && !isAlike(waited[0], waited[1]) && !isAlike(waited[0], none), frames)
    }

    /// Draws scenes and hands over each frame.
    func measureOwn(_ scene: ParityScene, seconds: Double, before: () -> Void, _ heard: (_ frame: Int, _ off: Int, _ sum: Int) -> Void) throws {
        renderer.contextWillGo()
        func frames(_ count: Int = 3, split: Int32 = -1, _ each: (Int, [UInt8]) -> Void) throws {
            let reality = try RealityRenderer(), backdrop = RealityBackdrop(reality, gl: renderer)
            backdrop.buildsBeside = false
            try scene.build(reality)
            for i in 0..<count {
                before()
                (reality_gl_drawn, reality_gl_split) = (0, i == 0 ? split : -1)
                backdrop.render(width: scene.width, height: scene.height, elapsed: 0)
                let shown = screen(backdrop, scene)
                reality_gl_split = -1
                each(i, shown)
            }
        }
        var whole: [UInt8] = []
        try frames { _, _ in }
        try frames { whole = $1 }
        func off(_ picture: [UInt8]) -> (Int, Int) {
            var count = 0, sum = 0
            for i in 0..<whole.count where picture[i] != whole[i] { count += 1; sum = (sum &* 31 &+ i &* 7 &+ Int(picture[i])) & 0xFFFFFF }
            return (count, sum)
        }
        let end = Date().addingTimeInterval(seconds)
        while Date() < end { try frames { let o = off($1); heard($0, o.0, o.1) } }
        // Cut on purpose after each draw.
        var said: [String] = []
        let all = Int32(reality_gl_drawn)
        for split in 1...max(1, all) { try frames(1, split: split) { let o = off($1); said.append("\(split):\(o.0)#\(o.1)") } }
        print("OWN cut", scene.name, said.joined(separator: " "))
    }

    /// Pixels off by more than 2, and squares of 2 and of 3 all of whose are.
    static func blocks(_ a: [UInt8], _ b: [UInt8], _ width: Int) -> String {
        let off = (0..<a.count / 4).map { p in (p * 4..<p * 4 + 4).contains { abs(Int(a[$0]) - Int(b[$0])) > 2 } }, height = off.count / width
        func squares(_ side: Int) -> Int {
            var count = 0
            for y in 0...height - side { for x in 0...width - side where (0..<side * side).allSatisfy({ off[(y + $0 / side) * width + x + $0 % side] }) { count += 1 } }
            return count
        }
        return "\(squares(1))/\(squares(2))/\(squares(3))"
    }

    /// Which wrong frames there are, a new context every few scenes.
    func wrongFrames(_ scene: ParityScene, seconds: Double) throws {
        var whole: [UInt8]?, kinds: [String: Int] = [:], frames = 0
        let end = Date().addingTimeInterval(seconds)
        while Date() < end {
            renderer.contextWillGo()
            for _ in 0..<6 {
                let reality = try RealityRenderer(), backdrop = RealityBackdrop(reality, gl: renderer)
                backdrop.buildsBeside = false
                try scene.build(reality)
                for _ in 0..<2 {
                    backdrop.render(width: scene.width, height: scene.height, elapsed: 0)
                    let shown = screen(backdrop, scene)
                    frames += 1
                    guard let whole else { whole = shown; continue }
                    guard shown != whole else { continue }
                    let values = zip(shown, whole), off = values.reduce(0) { $0 + ($1.0 != $1.1 ? 1 : 0) }, most = values.map { abs(Int($0) - Int($1)) }.max() ?? 0
                    kinds["\(off) most \(most) " + Self.blocks(whole, shown, scene.width), default: 0] += 1
                }
            }
        }
        print("OWN wrong", scene.name, frames, "frames;", kinds.sorted { $0.value > $1.value }.map { "×\($0.value) \($0.key)" }.joined(separator: "; "))
    }

    /// How many pixels are off when a draw is left out, for each.
    func leaveOut(_ scene: ParityScene) throws {
        func picture(_ skip: Int32) throws -> [UInt8] {
            let reality = try RealityRenderer(), backdrop = RealityBackdrop(reality, gl: renderer)
            backdrop.buildsBeside = false
            try scene.build(reality)
            (reality_gl_drawn, reality_gl_skip) = (0, skip)
            backdrop.render(width: scene.width, height: scene.height, elapsed: 0)
            reality_gl_skip = -1
            return screen(backdrop, scene)
        }
        renderer.contextWillGo()
        _ = try picture(-1)
        let whole = try picture(-1), all = Int32(reality_gl_drawn)
        var said: [String] = []
        for skip in 1..<all {
            let other = try picture(skip)
            said.append(Self.blocks(whole, other, scene.width))
        }
        print("OWN leave", scene.name, "of", whole.count / 4, said.joined(separator: " "))
    }

    /// What more and more triangles in an empty corner, drawn last, do to the rest.
    func fillUp(_ scene: ParityScene, _ counts: [Int], tag: String) throws {
        func picture(_ count: Int) throws -> [[UInt8]] {
            let reality = try RealityRenderer(), backdrop = RealityBackdrop(reality, gl: renderer)
            backdrop.buildsBeside = false
            try scene.build(reality)
            let ball = MeshResource.generateSphere(radius: 0.05)
            let copies = try LowLevelInstanceData(instanceCount: count)
            copies.withMutableTransforms { for i in 0..<count { $0[i] = Transform(translation: V3(Float(i % 16) * 0.05 - 0.4, 0, 0)).matrix } }
            reality.add(ball, [UnlitMaterial(color: .white)], at: V3(0, scene.name == "own-shaders" ? -1.72 : -1.95, 0)).components.set(try MeshInstancesComponent(mesh: ball, instances: copies))
            return (0..<3).map { _ in
                backdrop.render(width: scene.width, height: scene.height, elapsed: 0)
                return screen(backdrop, scene)
            }
        }
        renderer.contextWillGo()
        _ = try picture(16)
        let whole = try picture(16)[2]
        for count in counts {
            let words = try picture(count).map { picture in
                var off = 0, sum = 0, corner = 0, top = 0
                for i in 0..<whole.count where picture[i] != whole[i] {
                    let x = i / 4 % scene.width, y = i / 4 / scene.width
                    if y < 14, x > 100, x < 220 { corner += 1; continue }
                    off += 1; top = max(top, abs(Int(picture[i]) - Int(whole[i]))); sum = (sum &* 31 &+ i &* 7 &+ Int(picture[i])) & 0xFFFFFF
                }
                return "\(off)#\(sum) most \(top) corner \(corner)"
            }
            print("OWN fill", tag, scene.name, count, words.joined(separator: "; "))
        }
    }

    /// Whether the last picture stays while the next has all but the effect it
    /// goes through.
    func staysForEffect(_ scene: ParityScene) throws -> Bool {
        renderer.contextWillGo()
        let reality = try RealityRenderer(), backdrop = RealityBackdrop(reality, gl: renderer)
        backdrop.buildsBeside = true
        try scene.build(reality)
        func draw() { backdrop.render(width: scene.width, height: scene.height, elapsed: 0) }
        func finish() {
            draw()
            for _ in 0..<100_000 where backdrop.isHeld { draw() }
        }
        finish()
        let before = screen(backdrop, scene)
        let library = try MTLCreateSystemDefaultDevice()?.makeLibrary(source: "void redden() { post_set_color(vec3(texture(post_picture, post_uv()).r, 0.0, 0.0)); }", options: nil)
        backdrop.postEffect = try library.map { try RealityPostEffect(named: "redden", in: $0) }
        reality.cameraSettings.colorBackground = .color(gray(1))
        draw()
        let isHeld = backdrop.isHeld, meanwhile = screen(backdrop, scene)
        finish()
        return isHeld && meanwhile == before && screen(backdrop, scene) != before
    }

    /// How many pixels change when eight million triangles are drawn out of
    /// sight, in `hidden` balls between what has edges and what is behind
    /// them.
    func strained(hidden: Int = 1000) throws -> Int {
        func picture(hidden: Int) throws -> Picture {
            try draw(ParityScene(name: "strained", width: 512, height: 384) { renderer in
                renderer.cameraSettings.colorBackground = .color(gray(0))
                renderer.orthographic(from: V3(0, 0, 10), height: 4)
                renderer.sun(from: V3(1, 2, 4), lux: 1000)
                for i in 0..<24 {
                    let bar = renderer.add(.generateBox(width: 0.1, height: 3.4, depth: 0.1), [surface(color(0.1, 0.1, 0.1), roughness: 1)], at: V3(Float(i) * 0.2 - 2.3, 0, 2))
                    bar.orientation = Transform(roll: 0.15).rotation
                }
                if hidden > 0 {
                    let ball = MeshResource.generateSphere(radius: 1.2)
                    let places = try LowLevelInstanceData(instanceCount: hidden)
                    places.withMutableTransforms { for i in 0..<hidden { $0[i] = Transform(translation: V3(Float(i % 16) * 0.1 - 0.75, 0, 0)).matrix } }
                    renderer.add(ball, [surface(color(0.9, 0.1, 0.1), roughness: 1)], at: V3(0, 0, -4)).components.set(try MeshInstancesComponent(mesh: ball, instances: places))
                }
                renderer.add(.generatePlane(width: 8, height: 6), [UnlitMaterial(color: .white)], at: V3(0, 0, -1))
            })
        }
        let light = try picture(hidden: 0).values, heavy = try picture(hidden: hidden).values
        return stride(from: 0, to: light.count, by: 4).count { i in (0..<3).contains { abs(light[i + $0] - heavy[i + $0]) > 0.01 } }
    }

    /// How many pixels differ between a shadow map kept from frame to frame,
    /// as things in it stand still, move, come and go, and one drawn whole,
    /// at the worst of the frames. Meshes made at other times are drawn in
    /// another order, which rounds an outline otherwise. And in how many of
    /// the frames something was kept.
    func keptShadowsDiffer() throws -> (pixels: Int, frames: Int) {
        let width = 256, height = 192
        /// The scene as it is in a frame, and the way there from the last.
        func build(_ reality: RealityRenderer, at frame: Int?) throws -> (Int) throws -> Void {
            reality.cameraSettings.colorBackground = .color(gray(0))
            reality.orthographic(from: V3(0, 12, 8), height: 9)
            reality.sun(from: V3(3, 6, 2), lux: 1000, shadow: .init(shadowProjection: .fixed(zNear: 0.1, zFar: 30, orthographicScale: 14), depthBias: 1))
            reality.sun(from: V3(-3, 6, 1), lux: 700, shadow: .init(shadowProjection: .fixed(zNear: 0.1, zFar: 30, orthographicScale: 14), depthBias: 1))
            let second = reality.entities[reality.entities.count - 1]
            for x in [Float(-2), 2] {
                let spot = SpotLight()
                spot.light = SpotLightComponent(intensity: 20000, innerAngleInDegrees: 60, outerAngleInDegrees: 100, attenuationRadius: 20)
                spot.look(at: V3(x, 0, 0), from: V3(x * 1.4, 6, 1), relativeTo: nil)
                spot.shadow = .init()
                reality.entities.append(spot)
            }
            reality.add(.generatePlane(width: 14, depth: 12), [surface(color(1, 1, 1), roughness: 1)])
            let ball = MeshResource.generateSphere(radius: 0.4), box = MeshResource.generateBox(size: 0.5), clay = surface(color(0.8, 0.5, 0.3), roughness: 0.8)
            // Each a run of alike ones, so that some of a run move.
            var balls: [ModelEntity] = [], boxes: [ModelEntity] = []
            for i in 0..<32 { balls.append(reality.add(ball, [clay], at: V3(Float(i % 8) * 1.2 - 4, 0.5, Float(i / 8) * 1.6 - 3))) }
            for i in 0..<6 { boxes.append(reality.add(box, [clay], at: V3(Float(i) * 1.6 - 3.2, 1.5, -2.2))) }
            let copies = try LowLevelInstanceData(instanceCount: 3)
            // Only a shader of the game's draws copies.
            let library = try MTLCreateSystemDefaultDevice()?.makeLibrary(source: "void copy() { surface_set_base_color(vec3(0.5)); }", options: nil)
            let own = try library.map { try CustomMaterial(surfaceShader: .init(named: "copy", in: $0), lightingModel: .lit) }
            reality.add(box, [own ?? clay], at: V3(0, 2, 2)).components.set(try MeshInstancesComponent(mesh: box, instances: copies))
            let reed = Reed(joints: 3, height: 1.4, sides: 8, rings: 8), hung = try reed.mesh()
            let reeds = (0..<4).map { reality.add(hung, [clay], at: V3(Float($0) * 1.6 - 2.4, 0, 3)) }
            reeds[3].jointTransforms = reed.bend(0.3)
            let isLate = frame != nil
            func step(_ frame: Int) {
                // One moves all along, one stops, one sets off, one goes and
                // comes back, and one is there late. So is a light, for a
                // while, and copies move for a few frames. Of what has joints
                // one bends all along, one stops, and two stand.
                second.isEnabled = (14..<34).contains(frame)
                if frame == 0 || (8...13).contains(frame) || isLate {
                    copies.withMutableTransforms { places in
                        for i in 0..<3 { places[i] = Transform(translation: V3(Float(i) * 1.5 - 1.5, 0, Float(max(8, min(frame, 13))) * 0.05)).matrix }
                    }
                }
                boxes[0].position.z = Float(frame) * 0.05
                reeds[0].jointTransforms = reed.bend(Float(frame) * 0.02)
                reeds[1].jointTransforms = reed.bend(Float(min(frame, 12)) * 0.03)
                boxes[1].position.z = Float(min(frame, 12)) * 0.1
                balls[7].position.y = 0.5 + Float(max(0, frame - 16)) * 0.1
                balls[9].isEnabled = !(20..<30).contains(frame)
                boxes[5].isEnabled = frame > 24
            }
            if let frame { step(frame) }
            return step
        }
        func picture(_ reality: RealityRenderer, _ texture: RuntimeTexture) throws -> [Float] {
            try reality.updateAndRender(deltaTime: 0, cameraOutput: .init(.singleProjection(colorTexture: texture)))
            return try renderer.read(texture)
        }
        let texture = try texture(width: width, height: height), other = try self.texture(width: width, height: height)
        let reality = try RealityRenderer(), step = try build(reality, at: nil)
        var kept: [[Float]] = [], worst = 0, frames = 0
        for frame in 0..<40 {
            try step(frame)
            kept.append(try picture(reality, texture))
            frames += renderer.keepsShadows ? 1 : 0
        }
        for frame in 0..<40 {
            let whole = try RealityRenderer()
            _ = try build(whole, at: frame)
            let picture = try picture(whole, other)
            worst = max(worst, stride(from: 0, to: picture.count, by: 4).count { at in (at..<at + 4).contains { abs(picture[$0] - kept[frame][$0]) > 0.001 } })
        }
        return (worst, frames)
    }

    /// How many pixels of a scene differ when what hides what is found first,
    /// beyond what a slope read at an outline may (`dFdx`, whose neighbours a
    /// GPU may shade or not).
    func depthFirstDiffers(_ scene: ParityScene) throws -> Int {
        let whole = try draw(scene).values
        renderer.drawsDepthFirst = true
        defer { renderer.drawsDepthFirst = false }
        // A mesh is drawn by its outline alone once it has stayed as it is.
        let first = try draw(scene, again: 10).values
        return stride(from: 0, to: whole.count, by: 4).count { at in (at..<at + 4).contains { abs(Float(whole[$0]) - Float(first[$0])) > 0.03 } }
    }

    /// How many buffers and textures stay behind once a scene and its backdrop
    /// have gone.
    func leftBehind(_ scene: ParityScene) throws -> Int {
        func held() -> Int { (1..<GLuint(4096)).count { glIsBuffer($0) != 0 } + (1..<GLuint(4096)).count { glIsTexture($0) != 0 } }
        func show() throws {
            let reality = try RealityRenderer()
            try scene.build(reality)
            let backdrop = RealityBackdrop(reality, gl: renderer)
            backdrop.render(width: scene.width, height: scene.height, elapsed: 1 / 60)
            backdrop.wasTakenAway()
        }
        // What every scene shares is made with the first.
        try show()
        renderer.sweep()
        let before = held()
        try show()
        renderer.sweep()
        return held() - before
    }

    /// Whether a scene drawn before the context went, with no backdrop there
    /// to hear of it, is drawn alike in the next.
    func outlivesContext(_ scene: ParityScene) throws -> Bool {
        let texture = try texture(width: scene.width, height: scene.height), reality = try RealityRenderer()
        try scene.build(reality)
        // Two frames from when the last context went. The one context there is:
        // its names are taken, so any used again from before would be another's.
        // The first is held to the first and the second to the second, for a
        // program's first draw is sent off by itself (`send_first_draw`), which
        // rounds a few pixels of its frame.
        func frames() throws -> [[Float]] {
            SKView.backdropDevice?.contextWillGo()
            return try (0 ..< 2).map { _ in
                try reality.updateAndRender(deltaTime: 0, cameraOutput: .init(.singleProjection(colorTexture: texture)))
                return try renderer.read(texture)
            }
        }
        let before = try frames()
        return try frames() == before
    }
}
