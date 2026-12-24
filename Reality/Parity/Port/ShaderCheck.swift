import Foundation
import RealityGLES
import RealityKitShim

/// Holds a game's Metal and GLSL shaders to each other, and compiles both (`Scripts/shaders.sh`): each function a material or a post effect names
/// needs a twin of the same name and kind in the other language.
struct ShaderCheck {
    struct File {
        var name: String
        var text: String
    }

    enum Kind: String {
        case surface = "surface shader"
        case post = "post effect"
        case geometry = "geometry modifier"
    }

    struct Metal: Equatable {
        var name: String
        var kind: Kind
        /// "file:line", for an editor to go to.
        var place: String
    }

    /// Every function in a Metal file that RealityKit or a post effect can be
    /// given, by the name `makeFunction` finds it by. The compiler is who says:
    /// macros, `#if`s, headers and namespaces are its own to read. Throws what
    /// it finds wrong.
    static func metal(at path: String) throws -> [Metal] {
        let code = try compiled(path).split(separator: "\n")
        // !64 = distinct !DISubprogram(name: "brick", scope: !12, file: !12, line: 7, ...
        let nodes = Dictionary(code.compactMap { line -> (Substring, Substring)? in
            guard line.hasPrefix("!"), let equals = line.range(of: " = ") else { return nil }
            return (line[..<equals.lowerBound], line[equals.upperBound...])
        }) { first, _ in first }
        // define void @brick(%"struct..."* %0) local_unnamed_addr #0 !dbg !64 {
        var places: [String: String] = [:]
        for line in code where line.hasPrefix("define ") {
            guard let name = name(in: line), let at = after("!dbg ", in: line).flatMap({ nodes[$0] }), let number = after("line: ", in: at) else { continue }
            let file = after("file: ", in: at).flatMap { nodes[$0] }.flatMap { file -> String? in
                guard let name = after("filename: ", in: file).map(unescaped) else { return nil }
                // An absolute one has it empty.
                let folder = after("directory: ", in: file).map(unescaped) ?? ""
                return folder.isEmpty || name.hasPrefix("/") ? name : URL(fileURLWithPath: folder).appendingPathComponent(name).standardizedFileURL.path
            }
            places[name] = "\(file ?? path):\(number)"
        }
        // !air.visible = !{!26, !30}
        // !26 = !{void (%"struct.realitykit::surface::surface_data_t"*)* @brick, !27, !28}
        func all(_ stage: String, _ kind: (Substring) -> Kind?) -> [Metal] {
            (nodes["!air.\(stage)"]?.dropFirst(2).dropLast().components(separatedBy: ", ") ?? []).compactMap { id in
                guard let node = nodes[id[...]], let kind = kind(node), let name = name(in: node) else { return nil }
                return Metal(name: name, kind: kind, place: places[name] ?? path)
            }
        }
        return all("visible") { $0.contains(#"(%"struct.realitykit::surface::"#) ? .surface : $0.contains(#"(%"struct.realitykit::geometry_modifier::"#) ? .geometry : nil }
            + all("fragment") { _ in .post }
    }

    private static func name(in line: Substring) -> String? { after("@", in: line).map(unescaped) }

    /// "\CC" is a byte of the text there.
    private static func unescaped(_ text: Substring) -> String {
        var bytes: [UInt8] = [], rest = Array(text.utf8)[...]
        while let byte = rest.popFirst() {
            if byte == UInt8(ascii: "\\"), let value = UInt8(String(decoding: rest.prefix(2), as: UTF8.self), radix: 16) {
                bytes.append(value)
                rest = rest.dropFirst(2)
            } else { bytes.append(byte) }
        }
        return String(decoding: bytes, as: UTF8.self)
    }

    /// The word, or what is in quotes, that comes after something.
    private static func after(_ mark: String, in line: Substring) -> Substring? {
        guard let start = line.range(of: mark)?.upperBound else { return nil }
        let rest = line[start...]
        return rest.first == "\"" ? rest.dropFirst().prefix { $0 != "\"" } : rest.prefix { !" ,(){}".contains($0) }
    }

    /// Xcode's, which is downloaded apart from it.
    static let hasCompiler: Bool = {
        let tool = Process()
        tool.executableURL = URL(fileURLWithPath: "/usr/bin/xcrun")
        tool.arguments = ["-sdk", "macosx", "metal", "--version"]
        tool.standardOutput = FileHandle.nullDevice
        tool.standardError = FileHandle.nullDevice
        return (try? tool.run()).map { tool.waitUntilExit() } != nil && tool.terminationStatus == 0
    }()

    struct CompilerError: Error { var lines: [String] }

    /// As the compiler's own, readable code, with the lines it came from.
    private static func compiled(_ path: String) throws -> String {
        let out = FileManager.default.temporaryDirectory.appendingPathComponent("shaders-\(UUID().uuidString).ll"), tool = Process(), said = Pipe()
        defer { try? FileManager.default.removeItem(at: out) }
        tool.executableURL = URL(fileURLWithPath: "/usr/bin/xcrun")
        tool.arguments = ["-sdk", "macosx", "metal", "-gline-tables-only", "-w", "-S", "-emit-llvm", path, "-o", out.path]
        tool.standardError = said
        try tool.run()
        let text = String(decoding: said.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        tool.waitUntilExit()
        guard tool.terminationStatus == 0 else {
            let lines = text.split(separator: "\n").filter { $0.contains("error: ") }.map { $0.replacingOccurrences(of: #":\d+: (?:fatal )?error: "#, with: ": ", options: .regularExpression) }
            throw CompilerError(lines: lines.isEmpty ? ["\(path): \(text)"] : lines)
        }
        return try String(contentsOf: out, encoding: .utf8)
    }

    /// What is wrong, a line each. `excepted` are names only one side is to
    /// have.
    @MainActor static func problems(metal: [String], glsl: [File], excepted: Set<String> = []) -> [String] {
        var problems: [String] = [], twins: [String: (function: SurfaceFunction, file: File)] = [:]
        for file in glsl {
            do {
                for function in try SurfaceFunction.all(in: file.text) {
                    if let other = twins.updateValue((function, file), forKey: function.name) { problems.append("\(file.name): there is a \(function.name) in \(other.file.name) too") }
                }
            } catch { problems.append("\(file.name): \(error)") }
        }
        var named: [String: Metal] = [:], functions: [Metal] = []
        for path in metal {
            do {
                functions += try Self.metal(at: path)
            } catch let error as CompilerError { problems += error.lines } catch { problems.append("\(path): \(error)") }
        }
        // A twin can't be missed in what can't be read.
        let isReadable = problems.isEmpty
        for function in functions {
            if let other = named.updateValue(function, forKey: function.name) { problems.append("\(function.place): there is a \(function.name) at \(other.place) too") }
            guard !excepted.contains(function.name) else { continue }
            guard function.kind != .geometry else {
                problems.append("\(function.place): \(function.name) is a geometry modifier, which there are none of off Apple")
                continue
            }
            guard let twin = twins[function.name] else {
                guard isReadable else { continue }
                problems.append("\(function.place): the \(function.kind.rawValue) \(function.name) has no twin in GLSL")
                continue
            }
            let kind = twin.function.isPostEffect ? Kind.post : .surface
            if kind != function.kind { problems.append("\(function.place): \(function.name) is a \(function.kind.rawValue) in Metal and a \(kind.rawValue) in \(twin.file.name)") }
        }
        for (name, twin) in twins.sorted(by: { $0.key < $1.key }) {
            if isReadable, named[name] == nil, !excepted.contains(name) { problems.append("\(twin.file.name):\(twin.function.line): \(name) has no twin in Metal") }
            if let problem = twin.function.problem() { problems += said(problem, name, twin.file) }
        }
        return problems
    }

    /// A compiler's lines, by the file's own.
    private static func said(_ problem: String, _ function: String, _ file: File) -> [String] {
        let lines = problem.split(separator: "\n").compactMap { line -> String? in
            guard let start = line.range(of: "ERROR: 0:") else { return nil }
            let rest = line[start.upperBound...], number = rest.prefix { $0.isNumber }
            return number.isEmpty ? nil : "\(file.name):\(number): \(rest.dropFirst(number.count + 1).trimmingCharacters(in: .whitespaces)) (in \(function))"
        }
        return lines.isEmpty ? ["\(file.name): \(function): \(problem)"] : lines
    }

    /// Everything under some folders. False if anything is wrong.
    @MainActor static func run(_ arguments: [String]) throws -> Bool {
        var folders: [URL] = [], excepted: Set<String> = [], rest = arguments[...]
        while let next = rest.popFirst() {
            if next == "--except" {
                excepted.formUnion(rest.popFirst()?.split(separator: ",").map(String.init) ?? [])
            } else {
                folders.append(URL(fileURLWithPath: next))
            }
        }
        var paths: Set<String> = []
        for folder in folders {
            var isFolder: ObjCBool = false
            guard FileManager.default.fileExists(atPath: folder.path, isDirectory: &isFolder), isFolder.boolValue, let found = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.isRegularFileKey]) else {
                print("error: no folder at \(folder.path)")
                return false
            }
            for case let file as URL in found where try file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true { paths.insert(file.standardizedFileURL.path) }
        }
        func files(_ type: String) -> [String] { paths.filter { $0.hasSuffix(".\(type)") }.sorted() }
        let metal = files("metal"), glsl = try files("glsl").map { File(name: $0, text: try String(contentsOfFile: $0, encoding: .utf8)) }
        guard !metal.isEmpty || !glsl.isEmpty else {
            print("no .metal or .glsl files in \(folders.map(\.path).joined(separator: ", "))")
            return false
        }
        guard hasCompiler else {
            print("error: no Metal compiler: xcodebuild -downloadComponent MetalToolchain fetches one")
            return false
        }
        guard Port() != nil else {
            print("no ANGLE to compile with: Reality/Scripts/angle.sh fetches one")
            return false
        }
        let problems = problems(metal: metal, glsl: glsl, excepted: excepted)
        for problem in problems { print("error: \(problem)") }
        if problems.isEmpty { print("the shaders agree (.metal files: \(metal.count), .glsl files: \(glsl.count)), and compile") }
        return problems.isEmpty
    }
}
