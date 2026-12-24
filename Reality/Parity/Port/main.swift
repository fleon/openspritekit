// The port's half of the parity run, and its benchmark:
//
//   RealityParity compare <Apple's pictures> <where sheets go> [<drawn elsewhere>]
//   RealityParity draw <folder>          draws the scenes, to compare later
//   RealityParity bench [width height [models]]
//   RealityParity characters [width height]
//   RealityParity clips [width height]
//   RealityParity lights [width height]
//   RealityParity modifiers [width height]
//   RealityParity environments [width height]
//   RealityParity picking
//   RealityParity shaders <folder>...    checks a game's (`Scripts/shaders.sh`)
//
// `compare` needs a Mac; the others run on an Android device too, from its
// shell (`Scripts/on-device.sh`).
import Foundation

@MainActor func run() throws -> Bool {
    let arguments = Array(CommandLine.arguments.dropFirst())
    let mode = arguments.first ?? "", folders = arguments.dropFirst().map { URL(fileURLWithPath: $0) }
    #if os(macOS)
    if mode == "compare", folders.count >= 2 { return try compare(folders[0], sheets: folders[1], drawn: folders.count > 2 ? folders[2] : nil) }
    #endif
    if mode == "shaders", !folders.isEmpty { return try ShaderCheck.run(Array(arguments.dropFirst())) }
    guard ["draw", "bench", "characters", "clips", "lights", "modifiers", "environments", "picking"].contains(mode) else { print("usage: RealityParity compare | draw | bench | characters | clips | lights | modifiers | environments | picking"); return false }
    if mode == "picking" {
        try Benchmark.runPicking()
        return true
    }
    guard let port = Port() else { print("nothing to draw with"); return false }
    let width = arguments.count > 2 ? Int(arguments[1]) ?? 1600 : 1600, height = arguments.count > 2 ? Int(arguments[2]) ?? 720 : 720
    if mode == "characters" {
        try Benchmark.runCharacters(port, width: width, height: height)
    } else if mode == "clips" {
        try Benchmark.runClips(port, width: width, height: height)
    } else if mode == "lights" {
        try Benchmark.runLights(port, width: width, height: height)
    } else if mode == "environments" {
        try Benchmark.runEnvironments(port, width: width, height: height)
    } else if mode == "modifiers" {
        try Benchmark.runModifiers(port, width: width, height: height)
    } else if mode == "bench" {
        try Benchmark.run(port, width: width, height: height, models: arguments.count > 3 ? Int(arguments[3]) : nil)
    } else if let folder = folders.first {
        for scene in ParityScene.all { try port.draw(scene).write(to: folder.appendingPathComponent("\(scene.name).picture")) }
        print("drew \(ParityScene.all.count) scenes on \(port.renderer.gpu)")
        let isShown = try isPresented(port)
        let isClean = try isKeptClean(port)
        return try isUnstrained(port) && isClean && isShown
    }
    return true
}

/// Whether a picture reaches the screen as it was drawn.
@MainActor func isPresented(_ port: Port) throws -> Bool {
    let misplaced = try port.misplaced(.shapes) + port.misplaced(.toned)
    print("\(misplaced == 0 ? "alike    " : "DIFFERENT") on the screen, behind an SKView: \(misplaced) pixels off")
    let turned = try port.misplaced(.shapes, isTurned: true)
    print("\(turned == 0 ? "alike    " : "DIFFERENT") on the screen, through a function of the game's: \(turned) pixels off")
    let beside = try port.buildsBeside(.shapes)
    print("\(beside.isRight ? "alike    " : "DIFFERENT") on the screen, with programs built beside \(beside.frames) frames")
    return misplaced == 0 && turned == 0 && beside.isRight
}

/// Whether what a scene made goes with it, and is made again in a new context.
@MainActor func isKeptClean(_ port: Port) throws -> Bool {
    let left = try port.leftBehind(.instances) + port.leftBehind(.posed) + port.leftBehind(.spotShadows), outlives = try port.outlivesContext(.instances) && port.outlivesContext(.posed) && port.outlivesContext(.spotShadows)
    print("\(left == 0 ? "alike    " : "DIFFERENT") once a scene has gone: \(left) buffers and textures left")
    print("\(outlives ? "alike    " : "DIFFERENT") in the next context")
    return left == 0 && outlives
}

/// Whether edges stay smooth in a pass too heavy for a tiled GPU's memory, and
/// a shadow map drawn in part is as one drawn whole.
@MainActor func isUnstrained(_ port: Port) throws -> Bool {
    let changed = try port.strained()
    print("\(changed == 0 ? "alike    " : "DIFFERENT") with eight million triangles out of sight: \(changed) pixels off")
    let differ = try port.keptShadowsDiffer()
    print("\(differ.pixels == 0 && differ.frames > 20 ? "alike    " : "DIFFERENT") with the shadows of what stands still kept in \(differ.frames) frames: \(differ.pixels) pixels off")
    let deep = try ParityScene.all.map { try (name: $0.name, differ: port.depthFirstDiffers($0)) }.max { $0.differ < $1.differ }
    print("\(deep?.differ == 0 ? "alike    " : "DIFFERENT") with depth drawn first: \(deep?.differ ?? 0) pixels off in \(deep?.name ?? "")")
    return changed == 0 && differ.pixels == 0 && differ.frames > 20 && deep?.differ == 0
}

#if os(macOS)
@MainActor func compare(_ pictures: URL, sheets: URL, drawn: URL?) throws -> Bool {
    var port: Port?
    if drawn == nil {
        port = Port()
        guard let port else { print("no ANGLE: Reality/Scripts/angle.sh fetches one"); return false }
        print("on \(port.renderer.gpu)")
    }
    var isAlike = true
    for scene in ParityScene.all {
        let apple = try Picture(contentsOf: pictures.appendingPathComponent("\(scene.name).picture"))
        guard let mine = try drawn.map({ try Picture(contentsOf: $0.appendingPathComponent("\(scene.name).picture")) }) ?? port?.draw(scene) else { continue }
        let result = Comparison(apple: apple, port: mine, tolerance: scene.tolerance)
        let isFine = result.outliers <= scene.outliers
        isAlike = isAlike && isFine
        func percent(_ v: Float) -> String { String(format: "%.2f%%", v * 100) }
        print("\(isFine ? "alike    " : "DIFFERENT") \(scene.name): \(String(format: "%.2f", result.outliers))% of pixels off by over \(percent(scene.tolerance)); half within \(percent(result.median)), 99 in 100 within \(percent(result.most))")
        if result.outliers > 0 { print("          worst at \(result.worst.x),\(result.worst.y): Apple \(result.worst.apple), port \(result.worst.port)") }
        if let sheet = Picture.sheet(apple: apple, port: mine) { writePNG(sheet, to: sheets.appendingPathComponent("\(scene.name).png")) }
    }
    if let port {
        isAlike = try isPresented(port) && isAlike
        isAlike = try isKeptClean(port) && isAlike
        isAlike = try isUnstrained(port) && isAlike
    }
    return isAlike
}
#endif

let isDone = try MainActor.assumeIsolated { try run() }
exit(isDone ? 0 : 1)
