import Foundation
import RealityGLES
import RealityKitShim

/// Holds a game's Metal and GLSL shaders to each other, and compiles the GLSL
/// ones (`Scripts/shaders.sh`): each function a material or a post effect names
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

    /// Every function in Metal that RealityKit or a post effect can be given.
    static func metal(in file: File) -> [Metal] {
        let text = withoutComments(file.text)
        func all(_ pattern: String, _ kind: (Substring?) -> Kind?) -> [Metal] {
            guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
            return regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { match in
                guard let name = Range(match.range(at: 1), in: text), let kind = kind(Range(match.range(at: 2), in: text).map { text[$0] }) else { return nil }
                return Metal(name: String(text[name]), kind: kind, place: "\(file.name):\(text[..<name.lowerBound].count { $0 == "\n" } + 1)")
            }
        }
        // `[[visible]] void name(realitykit::surface_parameters`, whichever way
        // round the first two are, and `fragment float4 name(`.
        let attribute = #"\[\[\s*visible\s*\]\]"#, taken = #"(\w+)\s*\(\s*(?:realitykit\s*::\s*)?(\w+)"#
        return all("(?:\(attribute)\\s*void|void\\s*\(attribute))\\s+\(taken)") { $0 == "surface_parameters" ? .surface : $0 == "geometry_parameters" ? .geometry : nil }
            + all(#"\bfragment\s+\w+\s+(\w+)\s*(\()"#) { _ in .post }
    }

    /// As many lines, and nothing said in any of them.
    private static func withoutComments(_ text: String) -> String {
        guard let regex = try? NSRegularExpression(pattern: #"//[^\n]*|/\*[\s\S]*?\*/"#) else { return text }
        var text = text
        for match in regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).reversed() {
            guard let range = Range(match.range, in: text) else { continue }
            text.replaceSubrange(range, with: " " + text[range].filter { $0 == "\n" })
        }
        return text
    }

    /// What is wrong, a line each. `excepted` are names only one side is to
    /// have.
    @MainActor static func problems(metal: [File], glsl: [File], excepted: Set<String> = []) -> [String] {
        var problems: [String] = [], twins: [String: (function: SurfaceFunction, file: File)] = [:]
        for file in glsl {
            do {
                for function in try SurfaceFunction.all(in: file.text) {
                    if let other = twins.updateValue((function, file), forKey: function.name) { problems.append("\(file.name): there is a \(function.name) in \(other.file.name) too") }
                }
            } catch { problems.append("\(file.name): \(error)") }
        }
        var named: [String: Metal] = [:]
        for function in metal.flatMap(Self.metal(in:)) {
            if let other = named.updateValue(function, forKey: function.name) { problems.append("\(function.place): there is a \(function.name) at \(other.place) too") }
            guard !excepted.contains(function.name) else { continue }
            guard function.kind != .geometry else {
                problems.append("\(function.place): \(function.name) is a geometry modifier, which there are none of off Apple")
                continue
            }
            guard let twin = twins[function.name] else {
                problems.append("\(function.place): the \(function.kind.rawValue) \(function.name) has no twin in GLSL")
                continue
            }
            let kind = twin.function.isPostEffect ? Kind.post : .surface
            if kind != function.kind { problems.append("\(function.place): \(function.name) is a \(function.kind.rawValue) in Metal and a \(kind.rawValue) in \(twin.file.name)") }
        }
        for (name, twin) in twins.sorted(by: { $0.key < $1.key }) {
            if named[name] == nil, !excepted.contains(name) { problems.append("\(twin.file.name): \(name) has no twin in Metal") }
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
        let paths = folders.flatMap { folder in
            (FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil)?.compactMap { $0 as? URL } ?? []).sorted { $0.path < $1.path }
        }
        func files(_ type: String) throws -> [File] { try paths.filter { $0.pathExtension == type }.map { File(name: $0.path, text: try String(contentsOf: $0, encoding: .utf8)) } }
        let metal = try files("metal"), glsl = try files("glsl")
        guard !metal.isEmpty || !glsl.isEmpty else {
            print("no .metal or .glsl files in \(folders.map(\.path).joined(separator: ", "))")
            return false
        }
        guard Port() != nil else {
            print("no ANGLE to compile with: Reality/Scripts/angle.sh fetches one")
            return false
        }
        let problems = problems(metal: metal, glsl: glsl, excepted: excepted)
        for problem in problems { print("error: \(problem)") }
        if problems.isEmpty { print("the shaders agree (.metal files: \(metal.count), .glsl files: \(glsl.count)), and every GLSL one compiles") }
        return problems.isEmpty
    }
}
