// Stands in for libdispatch's module on the web, where the Swift SDK for
// WebAssembly has none: a game's `import Dispatch` reaches the runtime's
// cooperative queues (`WASIDispatch`). Here rather than in `Modules/`, since
// only the web builds this package: a module of this name anywhere else
// would take the system Dispatch's place.
@_exported import WASIDispatch
