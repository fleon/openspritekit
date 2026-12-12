# shellcheck shell=bash
# Pinned versions of the two C libraries the text stack is built on.
#
# Both are fetched as release tarballs and checked against these hashes
# before anything is unpacked. Nothing binary is committed to the repo.

FREETYPE_VERSION=2.15.0
FREETYPE_URL="https://download.savannah.gnu.org/releases/freetype/freetype-${FREETYPE_VERSION}.tar.xz"
FREETYPE_SHA256=93cd47eb719c325107f2d3cf087d06299e944c3b48a40b55537302304dea1dd5

HARFBUZZ_VERSION=15.1.0
HARFBUZZ_URL="https://github.com/harfbuzz/harfbuzz/releases/download/${HARFBUZZ_VERSION}/harfbuzz-${HARFBUZZ_VERSION}.tar.xz"
HARFBUZZ_SHA256=0fc7c565443a5f4be7da65ac5ee5bd737d9b158dc908708b7689a0a5796b0c8d

# The Android API level the Swift SDK targets.
ANDROID_API=23

# The Swift SDK for WebAssembly the web shell builds with (`swift sdk list`),
# matched to the toolchain: its WASI sysroot builds the wasm libraries.
WASM_SWIFT_SDK=swift-6.4.2-RELEASE_wasm
# And the one with threads, which the runtime builds from swift.org's sources
# (Web/Scripts/threads-sdk.sh) and publishes as a release of its repository:
# the web shell's threaded build (`Web/Scripts/build.sh --threads`).
WASM_THREADS_SWIFT_SDK=6.4.2-RELEASE_wasm-threads
WASM_THREADS_SDK_URL="https://github.com/fleon/openspritekit/releases/download/6.4.2-wasm-threads/6.4.2-RELEASE_wasm-threads.artifactbundle.zip"
WASM_THREADS_SDK_SHA256=32478ff2cdad73550c22019a781ef1439b9e5b33786cdfb5e1870023c8d08b34

# What only the web shell's wasm build needs; every other platform has its
# own (Android's NDK and system zlib, vcpkg's on Windows).
#
# zlib, for the art's PNGs.
ZLIB_VERSION=1.4
ZLIB_URL="https://github.com/madler/zlib/releases/download/v${ZLIB_VERSION}/zlib-${ZLIB_VERSION}.tar.gz"
ZLIB_SHA256=02dd159783677a749c04adbdd02b55b8a2bcc7e054f51b76b549199a916ad584

# Khronos's GLES 3 and KHR headers, at pinned registry commits: the renderer's
# GL calls are the browser's WebGL 2 (Web/README.md).
GLES_REGISTRY="https://raw.githubusercontent.com/KhronosGroup/OpenGL-Registry/6af574a14089ccfee87efe230ebcdd8742859813/api"
EGL_REGISTRY="https://raw.githubusercontent.com/KhronosGroup/EGL-Registry/aa39a34729e6d20b0b982e279c351976a5c91075/api"
GL3_H_SHA256=a0e4880142bd059bd4d7446f257920b5020b8bbb0a86eb0149cbd1ea2fcf8cb0
GL3PLATFORM_H_SHA256=a9e060dae5a2b11c5a889b679692b7089a10a7e03ebfbb6cf28217f6e322fb08
KHRPLATFORM_H_SHA256=7b1e01aaa7ad8f6fc34b5c7bdf79ebf5189bb09e2c4d2e79fc5d350623d11e83
