import Foundation

extension Data.WritingOptions {
    /// `.atomic` (through a temporary file, then a rename) where the platform
    /// has temporary files; WASI has none, and a plain write is whole there
    /// anyway: the page's one thread writes nothing else meanwhile.
    public static var atomicIfAvailable: Data.WritingOptions {
        #if os(WASI)
        []
        #else
        .atomic
        #endif
    }
}
