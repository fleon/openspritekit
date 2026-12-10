#if os(WASI)
// libdispatch's surface, which the Swift SDK for WASI leaves out.
@_exported import WASIDispatch
#endif
