#if os(WASI)
// libdispatch's surface and FoundationNetworking's, which the Swift SDK for
// WASI leaves out.
@_exported import WASIDispatch
@_exported import WASINetworking
#endif
