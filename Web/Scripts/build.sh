#!/bin/bash
#
# Builds a game for the web: its module (WebAssembly, through the Swift SDK
# for WebAssembly), the page that loads it (`Web/Host`), and the pack of its
# files, into one folder any static server can serve.
#
#   Web/Scripts/build.sh [--release] [--threads] [--package-path <dir>]
#                        [--product <name>] [--files <dir>] [--out <dir>]
#                        [--define <NAME>]...
#
# Defaults build this repository's demo (`WebDemo`, with the test fonts)
# into Web/out/. A game passes its own package (one with a product that
# calls `Web.start`), its product and its files' folder (laid out as its
# APK's assets are), and `--define` sets a compilation condition the game's
# sources test (`#if NAME`), for every target the build compiles.
# `--threads` builds the module a second time with threads (the threads SDK,
# `WASM_THREADS_SWIFT_SDK`), which the page runs where it's cross-origin
# isolated (Web/README.md, "Threads"). The folder written holds:
#
#   index.html          the page (Host/page/index.html), to keep or replace
#   openspritekit.js    the loader and host: boot() (Host/src/index.ts)
#   openspritekit-worker.js  the game's workers (Host/src/game.ts)
#   game.wasm           the module
#   game-threads.wasm   the module with threads (`--threads`)
#   files.pack          the game's files
#   game.json           what the loader fetches, with the sizes it shows
#
# Needs the Swift SDK for WebAssembly named in Vendor/versions.sh
# (`swift sdk list`), Node and npm, CMake and Ninja (for Vendor/build.sh).
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
WEB="$(cd "$HERE/.." && pwd)"
RUNTIME="$(cd "$WEB/.." && pwd)"
# shellcheck source=../../Vendor/versions.sh
source "$RUNTIME/Vendor/versions.sh"

configuration=debug
threads=0
package="$WEB"
product=WebDemo
files=""
out="$WEB/out"
defines=()
while [ $# -gt 0 ]; do
    case "$1" in
        --release) configuration=release ;;
        --threads) threads=1 ;;
        --define) defines+=("-D$2"); shift ;;
        --package-path) package="$(cd "$2" && pwd)"; shift ;;
        --product) product="$2"; shift ;;
        --files) files="$(cd "$2" && pwd)"; shift ;;
        --out) mkdir -p "$2"; out="$(cd "$2" && pwd)"; shift ;;
        *) echo "usage: build.sh [--release] [--threads] [--package-path <dir>] [--product <name>] [--files <dir>] [--out <dir>] [--define <NAME>]..." >&2; exit 2 ;;
    esac
    shift
done

toolset="$(mktemp)"
trap 'rm -f "$toolset"' EXIT
mkdir -p "$out"

# Builds the module for one WASI target into the folder as `$2`.
build_module() { # wasip1 | wasip1-threads, the file name
    local variant="$1" name="$2" sdk="$WASM_SWIFT_SDK" vendor_target=wasm
    if [ "$variant" = wasip1-threads ]; then sdk="$WASM_THREADS_SWIFT_SDK"; vendor_target=wasm-threads; fi
    local vendor="$RUNTIME/Vendor/out/wasm32-$variant"
    if [ ! -f "$vendor/lib/pkgconfig/spritekit-web.pc" ]; then
        echo "==> the wasm libraries (Vendor/build.sh $vendor_target)"
        "$RUNTIME/Vendor/build.sh" "$vendor_target"
    fi

    echo "==> $product ($configuration, $variant)"
    # What only the WebAssembly side takes, as a toolset: flags given as
    # -Xcc or -Xlinker would reach the host build of a package's macros
    # too. Generated, since the vendor folder's path is this checkout's.
    local link=(
        # The game's own conditions (`--define`).
        ${defines[@]+"${defines[@]}"}
        # FreeType's headers reach setjmp, which wasm spells with exceptions.
        "-Xcc" "-mexception-handling" "-Xcc" "-I$vendor/include" "-L$vendor/lib"
        # A reactor: the page calls main, then a frame at a time.
        "-Xclang-linker" "-mexec-model=reactor" "-Xlinker" "--export=__main_argc_argv"
    )
    local cflags=(-mexception-handling "-I$vendor/include")
    if [ "$variant" = wasip1-threads ]; then
        # Memory the host makes and shares between the threads' instances
        # (`Web/Host/src/threads.ts`), up to 2 GB (a browser reserves a shared
        # memory's most up front, and a phone has room for this much), and
        # the entry each thread starts at.
        link+=(
            "-Xcc" "-pthread"
            "-Xlinker" "--import-memory" "-Xlinker" "--export-memory" "-Xlinker" "--shared-memory"
            "-Xlinker" "--max-memory=2147483648"
            "-Xlinker" "--export=wasi_thread_start"
        )
        cflags+=(-pthread)
    fi
    # A release keeps no debug info or names: 7 MB less for the player to fetch.
    if [ "$configuration" = release ]; then link+=("-Xlinker" "--strip-all"); fi
    cat > "$toolset" <<JSON
{
  "schemaVersion": "1.0",
  "swiftCompiler": { "extraCLIOptions": $(json "${link[@]}") },
  "cCompiler": { "extraCLIOptions": $(json "${cflags[@]}") }
}
JSON
    local flags=(
        --package-path "$package"
        --product "$product"
        --swift-sdk "$sdk"
        --toolset "$toolset"
        -c "$configuration"
    )
    PKG_CONFIG_PATH="$vendor/lib/pkgconfig" swift build "${flags[@]}"
    local bin
    bin="$(PKG_CONFIG_PATH="$vendor/lib/pkgconfig" swift build "${flags[@]}" --show-bin-path)"
    # Every import the module has, the host answers.
    node "$HERE/check-imports.mjs" "$bin/$product.wasm"
    cp "$bin/$product.wasm" "$out/$name"
}
json() { local item first=1; printf '['; for item in "$@"; do [ $first = 1 ] || printf ', '; first=0; printf '"%s"' "$item"; done; printf ']'; }

build_module wasip1 game.wasm
if [ "$threads" = 1 ]; then
    build_module wasip1-threads game-threads.wasm
else
    rm -f "$out/game-threads.wasm"
fi

echo "==> the page"
(
    cd "$WEB/Host"
    [ -d node_modules ] || npm ci --no-audit --no-fund
    npm run --silent build
)
cp "$WEB/Host/dist/openspritekit.js" "$WEB/Host/dist/openspritekit.js.map" \
    "$WEB/Host/dist/openspritekit-worker.js" "$WEB/Host/dist/openspritekit-worker.js.map" "$out/"
# A game's own page stays once it has one; the demo's is always this one.
if [ ! -f "$out/index.html" ] || [ "$product" = WebDemo ]; then cp "$WEB/Host/dist/index.html" "$out/index.html"; fi

echo "==> the files"
if [ -z "$files" ]; then
    # The demo's: the test font, as the desktop's CI stages it, and the
    # desktop's test tone as a soundtrack (`-Music tone`).
    files="$(mktemp -d)"
    trap 'rm -f "$toolset"; rm -rf "$files"' EXIT
    mkdir -p "$files/fonts" "$files/audio/Music"
    cp "$RUNTIME/Text/Tests/Fixtures/Fonts/Montserrat.ttf" "$files/fonts/"
    cp "$RUNTIME/Desktop/Fixtures/tone.m4a" "$files/audio/Music/"
fi
node "$HERE/pack.mjs" "$files" "$out/files.pack"

size() { wc -c < "$1" | tr -d ' '; }
threads_entry=""
if [ -f "$out/game-threads.wasm" ]; then
    threads_entry="
  \"threads\": { \"path\": \"game-threads.wasm\", \"size\": $(size "$out/game-threads.wasm") },"
fi
cat > "$out/game.json" <<JSON
{
  "name": "$product",
  "key": "$(echo "$product" | tr '[:upper:]' '[:lower:]')",
  "wasm": { "path": "game.wasm", "size": $(size "$out/game.wasm") },$threads_entry
  "files": { "path": "files.pack", "size": $(size "$out/files.pack") }
}
JSON
echo "built into $out ($(( $(size "$out/game.wasm") / 1048576 )) MB module)"
