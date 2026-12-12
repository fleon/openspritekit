#!/bin/bash
# Builds the Swift SDK for WebAssembly with threads (`wasm32-unknown-wasip1-
# threads`) from swift.org's sources at the toolchain's release tag, as the
# web shell's threaded build needs (`Web/README.md`, "Threads").
#
# swift.org builds this variant with every release but ships only the one
# without threads, so the runtime builds its own, here and in CI
# (`.github/workflows/wasm-threads-sdk.yml`), which publishes the bundle and
# its checksum. Two changes from swift.org's build, both to the threads
# variant alone:
#
# - Swift concurrency is the multithreaded runtime with a hooked global
#   executor (`SWIFT_STDLIB_SINGLE_THREADED_CONCURRENCY` off), not the
#   single-threaded one: a background thread enqueues work for the main
#   actor, which the single-threaded runtime does without a lock. The web
#   shell installs the hooks (`Shell/Sources/CAndroidShell/web.c`).
# - The bundle holds that variant only.
#
# Linux only (the build-script's WebAssembly path is exercised there), with
# Swift $SWIFT_VERSION's toolchain on the PATH, cmake, ninja and python3:
#
#     Web/Scripts/threads-sdk.sh <work dir> <out dir>
#
# The work dir keeps the sources and the build between runs; the out dir
# gets `<name>.artifactbundle.zip` and its `.sha256`.

set -euo pipefail

work="$(mkdir -p "${1:?work dir}" && cd "$1" && pwd)"
out="$(mkdir -p "${2:?out dir}" && cd "$2" && pwd)"
version="${SWIFT_VERSION:-6.4.2}"
tag="swift-${version}-RELEASE"
scheme="release/${version}"
name="${tag#swift-}_wasm-threads"

unset CPLUS_INCLUDE_PATH C_INCLUDE_PATH OBJC_INCLUDE_PATH OBJCPLUS_INCLUDE_PATH CPATH

# The toolchain's own bin, not a manager's proxies (swiftly's): the build
# finds the compiler's libraries beside it.
swift_bin="$(swift -print-target-info | python3 -c 'import json, sys; print(json.load(sys.stdin)["paths"]["runtimeResourcePath"])')"
swift_bin="$(cd "$swift_bin/../../bin" && pwd)"
[ -x "$swift_bin/swift-frontend" ] || { echo "no swift-frontend in $swift_bin" >&2; exit 1; }
swift --version | grep -q "Swift version ${version} " || {
    echo "the toolchain on the PATH isn't Swift ${version}" >&2
    exit 1
}

# The sources: swift at its tag, then every repository the build reads at the
# ref the release's scheme names (swift.org's own repositories at the same
# tag; the pinned ones, wasi-libc and the rest, at their pins).
cd "$work"
if [ ! -d swift/.git ]; then
    git clone -q --depth 1 --branch "$tag" https://github.com/swiftlang/swift.git swift
fi
python3 - "$work" "$tag" "$scheme" <<'PY'
import json, os, subprocess, sys
work, tag, scheme = sys.argv[1:]
config = json.load(open(os.path.join(work, "swift/utils/update_checkout/update-checkout-config.json")))
refs = config["branch-schemes"][scheme]["repos"]
# Every repository the scheme names (WasmKit, which the build-script builds
# first, reaches for several by path), but the ones only the toolchain's own
# tools, its docs and its installers build.
unneeded = {
    "swift", "cmake", "ninja", "icu", "curl", "boringssl", "mimalloc", "brotli",
    "llbuild", "swiftpm", "swift-build", "swift-driver", "sourcekit-lsp", "indexstore-db",
    "swift-docc", "swift-docc-render-artifact", "swift-docc-symbolkit", "swift-markdown",
    "swift-format", "swift-integration-tests", "swift-stress-tester",
    "swift-xcode-playground-support", "swift-installer-scripts", "swift-lmdb",
    "swift-toolchain-sqlite", "swift-llvm-bindings",
}
needed = [repo for repo in refs if repo not in unneeded and repo in config["repos"]]
for repo in needed:
    if os.path.isdir(os.path.join(work, repo, ".git")):
        continue
    ref = refs[repo]
    if ref.startswith("release/") or ref.startswith("swift/release/"):
        ref = tag
    remote = config["repos"][repo]["remote"]["id"]
    print(f"{repo}: {remote} at {ref}", flush=True)
    subprocess.run(["git", "clone", "-q", "--depth", "1", "--branch", ref,
                    f"https://github.com/{remote}.git", os.path.join(work, repo)], check=True)
PY

# Multithreaded concurrency for the threads variant (see the top).
stdlib_py=swift/utils/swift_build_support/swift_build_support/products/wasistdlib.py
if ! grep -q "openspritekit: multithreaded concurrency" "$stdlib_py"; then
    python3 - "$stdlib_py" <<'PY'
import sys
path = sys.argv[1]
text = open(path).read()
anchor = "        self.cmake_options.define('SWIFT_ENABLE_WASI_THREADS:BOOL', 'TRUE')\n"
assert text.count(anchor) == 1, "WASIThreadsStdlib's options moved: update threads-sdk.sh"
text = text.replace(anchor, anchor +
    "        # openspritekit: multithreaded concurrency, with a hooked global executor.\n"
    "        self.cmake_options.define('SWIFT_STDLIB_SINGLE_THREADED_CONCURRENCY:BOOL', 'FALSE')\n"
    "        self.cmake_options.define('SWIFT_CONCURRENCY_GLOBAL_EXECUTOR:STRING', 'hooked')\n")
open(path, "w").write(text)
PY
fi

# wasm-ld and the LLVM tools the build-script wants for WebAssembly objects.
llvm_tools="$work/build/llvm-tools"
if [ ! -x "$llvm_tools/bin/wasm-ld" ]; then
    mkdir -p "$llvm_tools"
    (
        cd "$llvm_tools"
        cmake -G Ninja \
            -DCMAKE_BUILD_TYPE=Release \
            -DCMAKE_C_COMPILER="$swift_bin/clang" \
            -DCMAKE_CXX_COMPILER="$swift_bin/clang++" \
            -DLLVM_TARGETS_TO_BUILD=WebAssembly \
            -DLLVM_ENABLE_PROJECTS=lld \
            -DLLVM_TOOLCHAIN_TOOLS="wasm-ld;llvm-ar;llvm-ranlib;llvm-nm;FileCheck;split-file;not" \
            "$work/llvm-project/llvm"
        ninja lld llvm-ar llvm-ranlib llvm-nm FileCheck split-file not
    )
fi

# The standard library, Foundation, XCTest and swift-testing for both WASI
# variants (the build-script builds them together), with the toolchain's
# compiler.
PATH="$llvm_tools/bin:$swift_bin:$PATH" swift/utils/build-script \
    --build-subdir=WebAssembly \
    --release \
    --skip-build-llvm \
    --skip-build-swift \
    --skip-build-cmark \
    --skip-build-benchmarks \
    --skip-early-swift-driver \
    --wasmkit \
    --build-wasi-stdlib \
    --skip-test-wasi-stdlib \
    --native-swift-tools-path="$swift_bin" \
    --native-clang-tools-path="$swift_bin" \
    --native-llvm-tools-path="$llvm_tools/bin" \
    --build-runtime-with-host-compiler \
    --extra-cmake-options="\
        -DSWIFT_STDLIB_TRACING=NO \
        -DSWIFT_STDLIB_HAS_ASL=NO \
        -DSWIFT_RUNTIME_CRASH_REPORTER_CLIENT=NO \
        -DSWIFT_STDLIB_INSTALL_PARENT_MODULE_FOR_SHIMS=NO" \
    --llvm-cmake-options="\
        -DCROSS_TOOLCHAIN_FLAGS_LLVM_NATIVE='-DCMAKE_C_COMPILER=clang;-DCMAKE_CXX_COMPILER=clang++'"

# The bundle, from the threads variant's toolchain and sysroot.
build="$work/build/WebAssembly"
swift build -c release --package-path swift-sdk-generator --product swift-sdk-generator
rm -rf swift-sdk-generator/Bundles
swift-sdk-generator/.build/release/swift-sdk-generator make-wasm-sdk \
    --target-swift-package-path "$build/wasiswiftsdk-linux-$(uname -m)/Toolchains/wasm32-unknown-wasip1-threads" \
    --wasi-sysroot "$build/wasi-sysroot/wasm32-wasip1-threads/sysroot" \
    --target wasm32-unknown-wasip1-threads \
    --swift-version "$tag" \
    --sdk-name "$name"

bundle="$(find swift-sdk-generator/Bundles -maxdepth 1 -name '*.artifactbundle' | head -1)"
[ -n "$bundle" ] || { echo "the generator wrote no bundle" >&2; exit 1; }
rm -f "$out/$name.artifactbundle.zip"
(
    cd "$(dirname "$bundle")"
    # Fixed times and order, so the same sources give the same zip.
    find "$(basename "$bundle")" -exec touch -h -d '2000-01-01T00:00:00Z' {} +
    find "$(basename "$bundle")" -print | LC_ALL=C sort | zip -qX -@ "$out/$name.artifactbundle.zip"
)
(cd "$out" && sha256sum "$name.artifactbundle.zip" | tee "$name.artifactbundle.zip.sha256")
cat "$bundle/info.json"
