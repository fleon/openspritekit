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
    init(_ description: String) { self.description = description }
}

/// Where the game's `.glsl` files are.
public enum ShaderFiles {
    /// Answers with the text of each. The shell installs it where the files
    /// aren't on disk (inside an APK, on the web); without it they are looked
    /// for in the main bundle's `Shaders` folder.
    public nonisolated(unsafe) static var provider: (() -> [String])?

    static func all() -> [String] {
        if let provider { return provider() }
        guard let folder = Bundle.main.resourceURL?.appendingPathComponent("Shaders"),
              let names = try? FileManager.default.contentsOfDirectory(atPath: folder.path) else { return [] }
        return names.sorted().filter { $0.hasSuffix(".glsl") }.compactMap { try? String(contentsOf: folder.appendingPathComponent($0), encoding: .utf8) }
    }
}

extension MTLDevice {
    /// The game's shader files. Nil if it has none, or if one can't be read.
    public func makeDefaultLibrary() -> (any MTLLibrary)? {
        let files = ShaderFiles.all()
        guard !files.isEmpty else { return nil }
        do {
            return try RuntimeLibrary(files)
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
/// material can be drawn with.
public final class SurfaceFunction: Hashable, Sendable {
    public let name: String
    /// Its file, without the functions it never comes to. What is left is on
    /// the lines it was.
    package let source: String
    /// Every word of that, for what the function can ask for.
    package let words: Set<String>
    package let samplers: [TextureSlot: SamplerSettings]

    private init(name: String, source: String, words: Set<String>, samplers: [TextureSlot: SamplerSettings]) {
        self.name = name
        self.source = source
        self.words = words
        self.samplers = samplers
    }

    public static func == (a: SurfaceFunction, b: SurfaceFunction) -> Bool { a === b }
    public func hash(into hasher: inout Hasher) { hasher.combine(ObjectIdentifier(self)) }

    /// Whether it may leave holes, in its shadow too.
    package var discards: Bool { words.contains("discard_fragment") || words.contains("discard") }

    /// One for each name in each source, so that a library made again shares
    /// its programs with the first.
    private static let known = Locked<[String: [SurfaceFunction]]>([:])

    static func all(in source: String) throws -> [SurfaceFunction] {
        if let functions = known.withLock({ $0[source] }) { return functions }
        let source = source.replacingOccurrences(of: "\r\n", with: "\n")
        let parts = Part.all(in: source)
        var functions: [SurfaceFunction] = [], samplers: [TextureSlot: SamplerSettings] = [:]
        for part in parts {
            for line in part.directives {
                if let (slot, settings) = try sampler(line) { samplers[slot] = settings }
            }
            guard let name = part.name, part.isSurface else { continue }
            // From what any function may use, to all that comes to.
            var words = parts.reduce(into: Set([name])) { if $1.name == nil { $0.formUnion($1.words) } }
            var isIn = parts.map { $0.name == nil }, isGrowing = true
            while isGrowing {
                isGrowing = false
                for (index, other) in parts.enumerated() where !isIn[index] {
                    guard let called = other.name, words.contains(called) else { continue }
                    isIn[index] = true
                    isGrowing = true
                    words.formUnion(other.words)
                }
            }
            let text = zip(parts, isIn).map { part, isIn in isIn ? String(source[part.range]) : String(source[part.range].filter { $0 == "\n" }) }.joined()
            functions.append(SurfaceFunction(name: name, source: text, words: words, samplers: samplers))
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
        /// Whether it takes nothing and returns nothing.
        var isSurface = false
        var words: Set<String> = []
        /// The lines before it that begin with #, or in it.
        var directives: [String] = []

        static func all(in source: String) -> [Part] {
            var parts: [Part] = [], depth = 0
            // What has been read since the last thing ended.
            var start = source.startIndex, open = Part(range: start..<start), head: [Token.Kind] = []
            func isOpen(_ mark: Character) -> Bool { mark == "{" || mark == "(" || mark == "[" }
            var isBody = false
            for token in Token.all(in: source) {
                switch token.kind {
                case let .word(word): open.words.insert(word)
                case let .directive(line):
                    open.directives.append(line)
                    open.words.formUnion(line.split { !Token.isInWord($0) }.map(String.init))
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
                    if isOpen(mark) { depth += 1 }
                    if mark == "}" || mark == ")" || mark == "]" { depth = max(0, depth - 1) }
                    if depth == 0, mark == ";" || (mark == "}" && isBody) {
                        open.range = start..<token.range.upperBound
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
                    var end = rest.firstIndex(of: "\n") ?? rest.endIndex
                    while end < rest.endIndex, rest[..<end].last == "\\" { end = rest[rest.index(after: end)...].firstIndex(of: "\n") ?? rest.endIndex }
                    take(end) { line in .directive(line.range(of: "//").map { String(line[..<$0.lowerBound]) } ?? String(line)) }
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

        static func isInWord(_ character: Character) -> Bool { character == "_" || character.isLetter || character.isNumber }
    }
}
#endif
