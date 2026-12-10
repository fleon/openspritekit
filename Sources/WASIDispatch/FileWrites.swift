#if os(WASI)
import Foundation

extension Data.WritingOptions {
    /// WASI has no temporary files, so Foundation there marks `.atomic`
    /// unavailable and a game's `write(to:options: .atomic)` wouldn't
    /// compile. This takes its place (shadowing Foundation's, as this module
    /// imports it): a plain write, which is whole on the page's one thread,
    /// where nothing else writes meanwhile.
    public static var atomic: Data.WritingOptions { [] }
}
#endif
