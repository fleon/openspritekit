#ifndef CWASINETWORKING_H
#define CWASINETWORKING_H

// What `WASINetworking` asks of the page (`Web/Host/src/network.ts`): wasm
// imports from the module `spritekit`, on WebAssembly only. Strings and
// bodies are UTF-8 or raw bytes with their lengths.

#ifdef __wasi__
#define SKA_NET_IMPORT(name) __attribute__((import_module("spritekit"), import_name(#name)))

/// Starts a fetch for request `id`; the page answers with
/// `ska_web_fetch_done` once it settles. `headers` is a JSON object of
/// strings. `idle` is how long it may wait for the response or its next
/// bytes, and `deadline` how long the whole transfer may take, both in
/// milliseconds (0 for no limit), as Apple's request and resource timeouts.
/// `cache` is how the browser's cache is used: 0 its default, 1 not at all,
/// 2 whatever it has, 3 only what it has.
SKA_NET_IMPORT(fetch_start) void ska_web_fetch_start(
    int id, const char *url, int url_length, const char *method, int method_length,
    const char *headers, int headers_length, const unsigned char *body, int body_length,
    int idle, int deadline, int cache);

/// Aborts request `id`, which then settles as cancelled.
SKA_NET_IMPORT(fetch_cancel) void ska_web_fetch_cancel(int id);
#endif

#endif /* CWASINETWORKING_H */
