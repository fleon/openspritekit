import Foundation

/// `source` with RealityKit's shader headers written out in it: they come with
/// the SDK, and a library built as it runs doesn't find them. `parity.sh` says
/// where the SDK is.
func withRealityKit(_ source: String) -> String {
    let sdk = ProcessInfo.processInfo.environment["SDKROOT"] ?? ""
    let headers = URL(fileURLWithPath: sdk + "/System/Library/Frameworks/RealityKit.framework/Headers")
    var isIn: Set<String> = []
    func written(_ text: String) -> String {
        text.split(separator: "\n", omittingEmptySubsequences: false).map { line in
            let words = line.split(whereSeparator: \.isWhitespace).joined()
            guard words.hasPrefix("#include<RealityKit/") || words.hasPrefix("#import<RealityKit/"), words.hasSuffix(">") else { return String(line) }
            let name = String(words.split(separator: "/")[1].dropLast())
            guard isIn.insert(name).inserted else { return "" }
            guard let header = try? String(contentsOf: headers.appendingPathComponent(name), encoding: .utf8) else { fatalError("no \(name) in \(headers.path)") }
            return written(header)
        }.joined(separator: "\n")
    }
    return written(source)
}
