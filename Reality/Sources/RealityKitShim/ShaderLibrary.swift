#if SPRITEKIT_SHIM
import Foundation
import PlatformServices
import SpriteKitShim

/// The shaders a game wrote in GLSL beside its Metal ones, by name
/// (`Docs/RealityKit.md`, "Shaders, written twice").
public protocol MTLLibrary: AnyObject, Sendable {
    var label: String? { get set }
    var functionNames: [String] { get }
}

public final class MTLCompileOptions {
    public init() {}
}

public struct MTLLibraryError: Error, CustomStringConvertible {
    public let description: String
    package init(_ description: String) { self.description = description }
}

/// The game's `.glsl` files: those in the main bundle's `Shaders` folder.
enum ShaderFiles {
    static func all() throws -> [String] {
        let files = Bundle.main.urls(forResourcesWithExtension: "glsl", subdirectory: "Shaders") ?? []
        return try files.sorted { $0.lastPathComponent < $1.lastPathComponent }.map { file in
            do {
                return try String(contentsOf: file, encoding: .utf8)
            } catch { throw MTLLibraryError("\(file.lastPathComponent) can't be read: \(error)") }
        }
    }
}

extension MTLDevice {
    /// The game's shader files. Nil if it has none, or if one can't be read.
    public func makeDefaultLibrary() -> (any MTLLibrary)? {
        do {
            let files = try ShaderFiles.all()
            return files.isEmpty ? nil : try RuntimeLibrary(files)
        } catch {
            print("Shaders: \(error)")
            return nil
        }
    }

    /// GLSL, not Metal. Whether it compiles shows when it is first drawn
    /// with.
    public func makeLibrary(source: String, options: MTLCompileOptions?) throws -> any MTLLibrary { try RuntimeLibrary([source]) }
}

final class RuntimeLibrary: MTLLibrary, @unchecked Sendable {
    var label: String?
    private let functions: [String: SurfaceFunction]

    init(_ files: [String]) throws {
        functions = try files.reduce(into: [:]) { all, file in
            for function in try SurfaceFunction.all(in: file) {
                guard all.updateValue(function, forKey: function.name) == nil else { throw MTLLibraryError("there are two shaders named \(function.name)") }
            }
        }
    }

    var functionNames: [String] { functions.keys.sorted() }

    func function(named name: String) -> SurfaceFunction? { functions[name] }
}

/// A function in a GLSL file that takes nothing and returns nothing: what a
/// material can be drawn with, or a whole picture.
public final class SurfaceFunction: Hashable, Sendable {
    public let name: String
    /// Where its file names it.
    package let line: Int
    /// Its file, without the functions it never comes to. What is left is on
    /// the lines it was.
    package let source: String
    /// Every word of that, for what the function can ask for.
    package let words: Set<String>
    /// The names its file gives to macros and functions of its own.
    package let ownNames: Set<String>
    package let samplers: [TextureSlot: SamplerSettings]
    // Asked for every draw, and so worked out once.
    /// Whether it may leave holes, in its shadow too.
    package let discards: Bool
    package let setsOpacity: Bool
    /// Whether it may look otherwise a moment later, with nothing changed but
    /// the time or the camera.
    package let readsMoment: Bool

    private init(name: String, line: Int, source: String, words: Set<String>, ownNames: Set<String>, samplers: [TextureSlot: SamplerSettings]) {
        self.name = name
        self.line = line
        self.source = source
        self.words = words
        self.ownNames = ownNames
        self.samplers = samplers
        discards = words.contains("discard_fragment") || words.contains("discard")
        setsOpacity = words.contains("surface_set_opacity")
        readsMoment = !words.isDisjoint(with: [
            "uniforms_time", "uniforms_model_to_view", "uniforms_world_to_view", "uniforms_view_to_projection", "uniforms_projection_to_view", "geometry_view_direction",
        ])
    }

    public static func == (a: SurfaceFunction, b: SurfaceFunction) -> Bool { a === b }
    public func hash(into hasher: inout Hasher) { hasher.combine(ObjectIdentifier(self)) }

    /// One for each name in each source, so that a library made again shares
    /// its programs with the first.
    private static let known = Locked<[String: [SurfaceFunction]]>([:])

    package static func named(_ name: String, in library: any MTLLibrary) -> SurfaceFunction? { (library as? RuntimeLibrary)?.function(named: name) }

    package static func all(in source: String) throws -> [SurfaceFunction] {
        if let functions = known.withLock({ $0[source] }) { return functions }
        // The byte order mark is one that Windows' editors put first.
        var source = source.replacingOccurrences(of: "\r\n", with: "\n")
        if source.first == "\u{FEFF}" { source.removeFirst() }
        let parts = Part.all(in: source)
        // Those an `#if` may leave out are taken from the port only there.
        let ownNames = Set(parts.flatMap { part in part.directives.filter { !$0.isInIf }.compactMap { macro($0.line) } + [part.isInIf ? nil : part.name].compactMap { $0 } })
        let macros = parts.flatMap(\.macros)
        var functions: [SurfaceFunction] = [], met: [String: Bool] = [:], samplers: [TextureSlot: SamplerSettings] = [:]
        for part in parts {
            for directive in part.directives {
                if let (slot, settings) = try sampler(directive.line) { samplers[slot] = settings }
            }
            guard let name = part.name, part.isSurface else { continue }
            if let isBeforeInIf = met.updateValue(part.isInIf, forKey: name) {
                // Which of two is meant is for an `#if` round either to say.
                guard part.isInIf || isBeforeInIf else { throw MTLLibraryError("there are two shaders named \(name)") }
                continue
            }
            // From what any function may use, to all that comes to.
            var words = parts.reduce(into: Set([name])) { if $1.name == nil { $0.formUnion($1.words) } }
            var isIn = parts.map { $0.name == nil }, isGrowing = true
            while isGrowing {
                isGrowing = false
                for (index, other) in parts.enumerated() where !isIn[index] {
                    // One that a macro names can be called anything.
                    guard let called = other.name, words.contains(called) || macros.contains(where: { $0.name == called }) else { continue }
                    isIn[index] = true
                    isGrowing = true
                    words.formUnion(other.words)
                }
                // A macro comes to nothing where it isn't used.
                for (name, comesTo) in macros where words.contains(name) && !words.isSuperset(of: comesTo) {
                    isGrowing = true
                    words.formUnion(comesTo)
                }
            }
            let text = zip(parts, isIn).map { $0.text(of: source, isWhole: $1, besides: ownNames) }.joined()
            functions.append(SurfaceFunction(name: name, line: source[..<(part.named ?? part.range.lowerBound)].count { $0 == "\n" } + 1, source: text, words: words, ownNames: ownNames, samplers: samplers))
        }
        return known.withLock { known in
            if let functions = known[source] { return functions }
            known[source] = functions
            return functions
        }
    }

    /// A piece of a file: one function, or what lies between two.
    private struct Part {
        var range: Range<String.Index>
        /// Nil for what isn't a function.
        var name: String?
        /// Where that stands.
        var named: String.Index?
        /// Whether it takes nothing and returns nothing.
        var isSurface = false
        var words: Set<String> = []
        /// What it defines, and what is in that.
        var macros: [(name: String, words: Set<String>)] = []
        /// The lines before it that begin with #, or in it.
        var directives: [(line: String, range: Range<String.Index>, isInIf: Bool)] = []
        /// Whether an `#if` round it says if it is there.
        var isInIf = false

        init(range: Range<String.Index>) { self.range = range }

        /// Left out, it leaves its line ends and what begins with #, for an
        /// `#endif` has to stay with its `#if`. The port says which GLSL it
        /// is. What an `#if` may leave out takes its name from the port's
        /// macros where it stands, unless it is one of `ownNames`.
        func text(of source: String, isWhole: Bool, besides ownNames: Set<String>) -> String {
            func freeing(_ name: String?, at place: String.Index) -> String {
                guard let name, !ownNames.contains(name) else { return "" }
                return "#undef \(name)\n#line \(source[..<place].count { $0 == "\n" } + 1)\n"
            }
            var text = "", at = range.lowerBound
            if isWhole, isInIf, case let line = freeing(name, at: at), !line.isEmpty { text += "\n" + line }
            func add(upTo end: String.Index) { text += isWhole ? String(source[at..<end]) : source[at..<end].filter { $0 == "\n" } }
            for (line, range, isInIf) in directives {
                add(upTo: range.lowerBound)
                if isInIf { text += freeing(macro(line), at: range.lowerBound) }
                text += line.hasPrefix("#version") ? "" : String(source[range])
                at = range.upperBound
            }
            add(upTo: range.upperBound)
            return text
        }

        static func all(in source: String) -> [Part] {
            var parts: [Part] = [], depth = 0
            // What has been read since the last thing ended.
            var start = source.startIndex, open = Part(range: start..<start), head: [Token.Kind] = []
            func isOpen(_ mark: Character) -> Bool { mark == "{" || mark == "(" || mark == "[" }
            var isBody = false, word: String.Index?
            // Where each `#if` not yet ended found it: the other side begins
            // from there too.
            var branches: [(depth: Int, head: [Token.Kind], isBody: Bool, name: String?, isSurface: Bool)] = []
            // How many are open inside an `#if 0`, itself included: what is in
            // there need not even be GLSL.
            var skipped = 0
            for token in Token.all(in: source) {
                switch token.kind {
                case .word where skipped > 0, .mark where skipped > 0: continue
                case let .word(name):
                    open.words.insert(name)
                    word = token.range.lowerBound
                case let .directive(line):
                    let words = line.split { !Token.isInWord($0) }.map(String.init)
                    if skipped > 0 {
                        if words.first?.hasPrefix("if") == true { skipped += 1 }
                        if words.first == "endif" { skipped -= 1 }
                        if skipped > 1 || (skipped == 1 && words.first != "else" && words.first != "elif") { continue }
                        skipped = 0
                    } else if words == ["if", "0"], line.allSatisfy({ Token.isInWord($0) || $0.isWhitespace || "#()".contains($0) }) {
                        skipped = 1
                    }
                    open.directives.append((line, token.range, !branches.isEmpty))
                    if let name = SurfaceFunction.macro(line) { open.macros.append((name, Set(words))) }
                    switch words.first {
                    case "if", "ifdef", "ifndef":
                        branches.append((depth, head, isBody, open.name, open.isSurface))
                    case "else", "elif":
                        guard let branch = branches.last else { break }
                        (depth, head, isBody, open.name, open.isSurface) = (branch.depth, branch.head, branch.isBody, branch.name, branch.isSurface)
                    case "endif": branches.removeLast(branches.isEmpty ? 0 : 1)
                    default: break
                    }
                    // Lines like it stand for themselves, between functions.
                    if depth == 0, head.isEmpty {
                        open.range = start..<token.range.upperBound
                        parts.append(open)
                        start = token.range.upperBound
                        open = Part(range: start..<start)
                    }
                    continue
                case let .mark(mark):
                    if mark == "{", depth == 0, head.last == .mark(")"), let bracket = head.firstIndex(of: .mark("(")), bracket > 0, case let .word(name) = head[bracket - 1] {
                        isBody = true
                        open.name = name
                        let taken = head[(bracket + 1)...].dropLast()
                        open.isSurface = bracket == 2 && head[0] == .word("void") && (taken.isEmpty || Array(taken) == [.word("void")])
                    }
                    if mark == "(", depth == 0, !isBody { open.named = word }
                    if isOpen(mark) { depth += 1 }
                    if mark == "}" || mark == ")" || mark == "]" { depth = max(0, depth - 1) }
                    if depth == 0, mark == ";" || (mark == "}" && isBody) {
                        open.range = start..<token.range.upperBound
                        open.isInIf = !branches.isEmpty
                        parts.append(open)
                        start = token.range.upperBound
                        open = Part(range: start..<start)
                        head = []
                        isBody = false
                        continue
                    }
                }
                if !isBody { head.append(token.kind) }
            }
            open.name = nil
            open.range = start..<source.endIndex
            return parts + [open]
        }
    }

    /// What a line defines, if it does.
    private static func macro(_ line: String) -> String? {
        let words = line.dropFirst().split(whereSeparator: \.isWhitespace)
        guard words.count > 1, words[0] == "define" else { return nil }
        return String(words[1].prefix(while: Token.isInWord))
    }

    /// `#pragma sampler <slot> <words>`, which holds for the functions after
    /// it, in the words of Metal's own samplers and with their defaults. Nil
    /// for any other line.
    private static func sampler(_ line: String) throws -> (TextureSlot, SamplerSettings)? {
        let words = line.split(whereSeparator: \.isWhitespace).map(String.init)
        guard words.count >= 2, words[0] == "#pragma", words[1] == "sampler" else { return nil }
        guard words.count >= 3, let slot = TextureSlot.allCases.first(where: { $0.name == words[2] }) else {
            throw MTLLibraryError("\"\(line)\" names no texture: base_color, custom and so on")
        }
        var settings = SamplerSettings.unnamed
        for word in words.dropFirst(3) {
            switch word {
            case "clamp_to_edge": (settings.sAddressMode, settings.tAddressMode) = (.clampToEdge, .clampToEdge)
            case "repeat": (settings.sAddressMode, settings.tAddressMode) = (.repeat, .repeat)
            case "mirrored_repeat": (settings.sAddressMode, settings.tAddressMode) = (.mirrorRepeat, .mirrorRepeat)
            case "nearest": (settings.minFilter, settings.magFilter) = (.nearest, .nearest)
            case "linear": (settings.minFilter, settings.magFilter) = (.linear, .linear)
            case "mip_none": settings.mipFilter = .notMipmapped
            case "mip_nearest": settings.mipFilter = .nearest
            case "mip_linear": settings.mipFilter = .linear
            default:
                guard word.hasPrefix("max_anisotropy("), word.hasSuffix(")"), let most = Int(word.dropFirst(15).dropLast()), 1...16 ~= most else {
                    throw MTLLibraryError("\"\(line)\": a sampler has no \(word)")
                }
                settings.maxAnisotropy = most
            }
        }
        return (slot, settings)
    }

    private struct Token {
        enum Kind: Equatable {
            case word(String)
            case mark(Character)
            /// A line that begins with #, and those it goes on over.
            case directive(String)
        }

        var kind: Kind
        var range: Range<String.Index>

        /// Comments left out.
        static func all(in source: String) -> [Token] {
            var tokens: [Token] = [], rest = Substring(source), isLineStart = true
            func take(_ end: String.Index, _ kind: (Substring) -> Kind) {
                tokens.append(Token(kind: kind(rest[..<end]), range: rest.startIndex..<end))
                rest = rest[end...]
            }
            while let first = rest.first {
                if first == "\n" {
                    isLineStart = true
                    rest.removeFirst()
                } else if first.isWhitespace {
                    rest.removeFirst()
                } else if rest.hasPrefix("//") {
                    rest = rest.drop { $0 != "\n" }
                } else if rest.hasPrefix("/*") {
                    rest = rest.range(of: "*/").map { rest[$0.upperBound...] } ?? ""
                } else if first == "#", isLineStart {
                    let (line, end) = directive(rest)
                    take(end) { _ in .directive(line) }
                } else if isInWord(first) {
                    take(rest.firstIndex { !isInWord($0) } ?? rest.endIndex) { .word(String($0)) }
                    isLineStart = false
                } else {
                    take(rest.index(after: rest.startIndex)) { _ in .mark(first) }
                    isLineStart = false
                }
            }
            return tokens
        }

        /// A line that begins with #, without its comments, and where it ends:
        /// not where one it begins goes on, or after a backslash.
        private static func directive(_ rest: Substring) -> (line: String, end: String.Index) {
            var line = "", at = rest.startIndex
            while at < rest.endIndex, rest[at] != "\n" {
                if rest[at...].hasPrefix("//") {
                    at = rest[at...].firstIndex(of: "\n") ?? rest.endIndex
                } else if rest[at...].hasPrefix("/*") {
                    at = rest[at...].range(of: "*/")?.upperBound ?? rest.endIndex
                    line += " "
                } else if rest[at...].hasPrefix("\\\n") {
                    at = rest.index(at, offsetBy: 2)
                    line += " "
                } else {
                    line.append(rest[at])
                    at = rest.index(after: at)
                }
            }
            return (line, at)
        }

        static func isInWord(_ character: Character) -> Bool { character == "_" || character.isLetter || character.isNumber }
    }
}
#endif
