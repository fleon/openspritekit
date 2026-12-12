#!/usr/bin/env bash
#
# Builds FreeType and HarfBuzz for the host and for both Android ABIs.
#
#   ./build.sh              everything (host, arm64-v8a, x86_64)
#   ./build.sh host         just the Mac, which is what `swift test` needs
#   ./build.sh android      just the two device ABIs
#   ./build.sh arm64-v8a    one device ABI (or x86_64): what the scripts
#                           build on demand when a checkout has none
#   ./build.sh windows      Windows, for the desktop shell: from Git Bash in a
#                           Visual Studio developer environment (MSVC)
#   ./build.sh wasm         WebAssembly (wasm32-wasip1), for the web shell:
#                           the Swift toolchain's clang against the Swift SDK
#                           for WebAssembly's WASI sysroot (versions.sh)
#   ./build.sh wasm-threads WebAssembly with threads (wasm32-wasip1-threads),
#                           against the threads SDK's sysroot
#
# Nothing binary is committed: this fetches the pinned tarballs in
# versions.sh, checks their hashes and builds static libraries into
# out/<target>/. Both out/ and src/ are gitignored.
#
# FreeType is built first and without HarfBuzz (its optional HarfBuzz
# dependency only improves autohinting and would make the two circular),
# then HarfBuzz is built against it so hb-ft.h can share one FT_Face
# between shaping and rasterising — the metrics then agree by construction.
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$HERE/versions.sh"

SRC="$HERE/src"
OUT="$HERE/out"
mkdir -p "$SRC" "$OUT"

NDK="${ANDROID_NDK_HOME:-$HOME/Library/Android/android-ndk-r30}"

# shasum where there is one (the Mac), else coreutils' (Git Bash on Windows).
sha256() {
    if command -v shasum >/dev/null; then shasum -a 256 "$1"; else sha256sum "$1"; fi
}

fetch() { # url sha256 file
    local url="$1" want="$2" file="$SRC/$3"
    if [ -f "$file" ]; then
        local have
        have="$(sha256 "$file" | cut -d' ' -f1)"
        [ "$have" = "$want" ] && return 0
        echo "  $3 hash mismatch, refetching" >&2
        rm -f "$file"
    fi
    echo "  fetching $3"
    curl -fsSL -o "$file" "$url"
    local have
    have="$(sha256 "$file" | cut -d' ' -f1)"
    if [ "$have" != "$want" ]; then
        echo "error: $3 sha256 $have, expected $want" >&2
        rm -f "$file"
        exit 1
    fi
}

unpack() { # tarball dirname
    local dir="$SRC/$2"
    [ -d "$dir" ] && return 0
    echo "  unpacking $2"
    tar -xf "$SRC/$1" -C "$SRC"
}

# FreeType with every optional codec off: games ship plain TrueType, and
# each of these would be another thing to cross-compile. Variable-font
# support needs none of them.
FT_FLAGS=(
    -DFT_DISABLE_ZLIB=ON
    -DFT_DISABLE_BZIP2=ON
    -DFT_DISABLE_PNG=ON
    -DFT_DISABLE_BROTLI=ON
    -DFT_DISABLE_HARFBUZZ=ON
    # FreeType 2.15 picks up Apple's HVF library when it finds the SDK, and
    # then needs -lhvf to link. Android has no such thing, so it is off
    # everywhere and the host build stays the same build the device gets.
    -DFT_DISABLE_HVF=ON
)

# HarfBuzz with FreeType, and nothing else. CoreText is forced off so the Mac
# build takes exactly the code path Android does — otherwise a host test could
# pass through a shaper the device never runs.
HB_FLAGS=(
    -DHB_HAVE_FREETYPE=ON
    -DHB_HAVE_CORETEXT=OFF
    -DHB_HAVE_GLIB=OFF
    -DHB_HAVE_ICU=OFF
    -DHB_HAVE_GOBJECT=OFF
    -DHB_HAVE_GRAPHITE2=OFF
    -DHB_BUILD_SUBSET=OFF
    -DHB_BUILD_UTILS=OFF
    -DHB_BUILD_TESTS=OFF
    # Its rasteriser (colour glyphs) would take a host's libpng where it
    # finds one; Android has none, and strikes' PNGs are decoded by the
    # platform's decoder, so neither build has it.
    -DCMAKE_DISABLE_FIND_PACKAGE_PNG=ON
)

write_pc() { # prefix
    local prefix="$1"
    mkdir -p "$prefix/lib/pkgconfig"
    # One .pc for the single system-library target, so SwiftPM never has to
    # resolve a Requires: chain. Only -I, -L and -l, which is all SwiftPM's
    # pkg-config allowlist accepts.
    # The prefix is found from the file, not written out: a checkout that's
    # moved or renamed (or a CI cache restored into another folder) keeps
    # finding its headers, and on Windows SwiftPM's pkg-config parser would
    # take a drive letter's colon for a field's.
    cat > "$prefix/lib/pkgconfig/spritekit-text.pc" <<EOF
prefix=\${pcfiledir}/../..
Name: spritekit-text
Description: FreeType $FREETYPE_VERSION and HarfBuzz $HARFBUZZ_VERSION, pinned by Vendor/versions.sh
Version: ${FREETYPE_VERSION}+${HARFBUZZ_VERSION}
Cflags: -I\${prefix}/include -I\${prefix}/include/freetype2 -I\${prefix}/include/harfbuzz
Libs: -L\${prefix}/lib -lharfbuzz -lfreetype
EOF
}

# A static library's file name: lib<name>.a, or <name>.lib from MSVC.
static_lib() {
    if [ "${MSVC_BUILD:-0}" = 1 ]; then echo "$1.lib"; else echo "lib$1.a"; fi
}

build_one() { # label  <extra cmake args...>
    local label="$1"; shift
    local prefix="$OUT/$label"
    # WebAssembly has no position-independent static code to speak of: PIC
    # there means dynamic linking, which the web shell doesn't do.
    local pic=ON
    case "$label" in wasm32-*) pic=OFF ;; esac
    # MSVC's tools and SwiftPM's pkg-config want Windows paths.
    if [ "$label" = windows ]; then
        MSVC_BUILD=1
        prefix="$(cygpath -m "$prefix")"
    fi
    echo "== $label"
    rm -rf "$prefix"
    mkdir -p "$prefix"

    local ftbuild="$SRC/build-freetype-$label"
    rm -rf "$ftbuild"; mkdir -p "$ftbuild"
    cmake -G Ninja -S "$SRC/freetype-$FREETYPE_VERSION" -B "$ftbuild" \
        -DCMAKE_BUILD_TYPE=Release \
        -DCMAKE_INSTALL_PREFIX="$prefix" \
        -DCMAKE_INSTALL_LIBDIR=lib \
        -DBUILD_SHARED_LIBS=OFF \
        -DCMAKE_POSITION_INDEPENDENT_CODE=$pic \
        "${FT_FLAGS[@]}" "$@" > "$ftbuild/configure.log" 2>&1 \
        || { cat "$ftbuild/configure.log"; exit 1; }
    cmake --build "$ftbuild" --target install > "$ftbuild/build.log" 2>&1 \
        || { tail -40 "$ftbuild/build.log"; exit 1; }
    echo "  freetype $FREETYPE_VERSION"

    local hbbuild="$SRC/build-harfbuzz-$label"
    rm -rf "$hbbuild"; mkdir -p "$hbbuild"
    cmake -G Ninja -S "$SRC/harfbuzz-$HARFBUZZ_VERSION" -B "$hbbuild" \
        -DCMAKE_BUILD_TYPE=Release \
        -DCMAKE_INSTALL_PREFIX="$prefix" \
        -DCMAKE_INSTALL_LIBDIR=lib \
        -DBUILD_SHARED_LIBS=OFF \
        -DCMAKE_POSITION_INDEPENDENT_CODE=$pic \
        -DCMAKE_PREFIX_PATH="$prefix" \
        -DFREETYPE_LIBRARY="$prefix/lib/$(static_lib freetype)" \
        -DFREETYPE_INCLUDE_DIRS="$prefix/include/freetype2" \
        "${HB_FLAGS[@]}" "$@" > "$hbbuild/configure.log" 2>&1 \
        || { cat "$hbbuild/configure.log"; exit 1; }
    cmake --build "$hbbuild" --target install > "$hbbuild/build.log" 2>&1 \
        || { tail -40 "$hbbuild/build.log"; exit 1; }
    echo "  harfbuzz $HARFBUZZ_VERSION"

    write_pc "$prefix"
    for lib in "$prefix"/lib/*.a "$prefix"/lib/*.lib; do if [ -e "$lib" ]; then echo "  ${lib##*/}"; fi; done
}

build_android() { # abi  triple
    local abi="$1" triple="$2"
    [ -d "$NDK" ] || { echo "error: NDK not at $NDK (set ANDROID_NDK_HOME)" >&2; exit 1; }
    build_one "$triple" \
        -DCMAKE_TOOLCHAIN_FILE="$NDK/build/cmake/android.toolchain.cmake" \
        -DANDROID_ABI="$abi" \
        -DANDROID_PLATFORM="android-$ANDROID_API"
}

# The Swift toolchain's clang, and the WASI sysroot of the Swift SDK for
# WebAssembly that builds the web shell (`WASM_SWIFT_SDK`, versions.sh).
# Without threads, HarfBuzz has no locks; with them (`wasm-threads`, the
# threads SDK's sysroot, `WASM_THREADS_SWIFT_SDK`) every object is built for
# shared memory (atomics and bulk memory, which `-pthread` turns on), as
# the link needs, and HarfBuzz keeps its locks. Nothing linked while
# configuring (there is no runtime to run a test program in), and no mmap.
# FreeType's rasteriser recovers with setjmp, which wasm spells with the
# exception-handling proposal every current browser has; the web shell
# links `libsetjmp`.
build_wasm() { # wasip1 | wasip1-threads
    local variant="$1" sdk="$WASM_SWIFT_SDK" threads=OFF usr sysroot
    if [ "$variant" = wasip1-threads ]; then sdk="$WASM_THREADS_SWIFT_SDK"; threads=ON; fi
    local label="wasm32-$variant"
    usr="$(swift -print-target-info | sed -n 's/.*"runtimeResourcePath": "\(.*\)\/lib\/swift".*/\1/p' | head -1)"
    sysroot="$(swift sdk configure --show-configuration "$sdk" "wasm32-unknown-$variant" | sed -n 's/^sdkRootPath: //p')"
    [ -x "$usr/bin/clang" ] || { echo "error: no clang beside swift at $usr/bin" >&2; exit 1; }
    [ -d "$sysroot" ] || { echo "error: the Swift SDK $sdk isn't installed (swift sdk install, Web/README.md)" >&2; exit 1; }
    local flags="--target=wasm32-unknown-$variant --sysroot=$sysroot -DHB_NO_MMAP -fno-exceptions -mllvm -wasm-enable-sjlj"
    if [ "$threads" = ON ]; then flags="$flags -pthread"; else flags="$flags -DHB_NO_MT"; fi
    local prefix="$OUT/$label"
    build_one "$label" \
        -DCMAKE_SYSTEM_NAME=Generic \
        -DCMAKE_SYSTEM_PROCESSOR=wasm32 \
        -DCMAKE_C_COMPILER="$usr/bin/clang" \
        -DCMAKE_CXX_COMPILER="$usr/bin/clang++" \
        -DCMAKE_AR="$usr/bin/llvm-ar" \
        -DCMAKE_RANLIB="$usr/bin/llvm-ranlib" \
        -DCMAKE_C_FLAGS="$flags" \
        -DCMAKE_CXX_FLAGS="$flags" \
        -DCMAKE_TRY_COMPILE_TARGET_TYPE=STATIC_LIBRARY \
        -DHB_HAVE_PTHREAD=$threads

    # zlib, its library sources compiled straight into an archive.
    fetch "$ZLIB_URL" "$ZLIB_SHA256" "zlib-$ZLIB_VERSION.tar.gz"
    unpack "zlib-$ZLIB_VERSION.tar.gz" "zlib-$ZLIB_VERSION"
    local zbuild="$SRC/build-zlib-$label"
    rm -rf "$zbuild"; mkdir -p "$zbuild"
    local zsrc="$SRC/zlib-$ZLIB_VERSION" objects=() name
    for name in adler32 compress crc32 deflate gzclose gzlib gzread gzwrite infback inffast inflate inftrees trees uncompr zutil; do
        # shellcheck disable=SC2086
        "$usr/bin/clang" $flags -O2 -DHAVE_UNISTD_H -c "$zsrc/$name.c" -o "$zbuild/$name.o"
        objects+=("$zbuild/$name.o")
    done
    "$usr/bin/llvm-ar" rcs "$prefix/lib/libz.a" "${objects[@]}"
    cp "$zsrc/zlib.h" "$zsrc/zconf.h" "$prefix/include/"
    echo "  zlib $ZLIB_VERSION"

    # The GLES 3 headers.
    mkdir -p "$prefix/include/GLES3" "$prefix/include/KHR"
    fetch "$GLES_REGISTRY/GLES3/gl3.h" "$GL3_H_SHA256" gl3.h
    fetch "$GLES_REGISTRY/GLES3/gl3platform.h" "$GL3PLATFORM_H_SHA256" gl3platform.h
    fetch "$EGL_REGISTRY/KHR/khrplatform.h" "$KHRPLATFORM_H_SHA256" khrplatform.h
    cp "$SRC/gl3.h" "$SRC/gl3platform.h" "$prefix/include/GLES3/"
    cp "$SRC/khrplatform.h" "$prefix/include/KHR/"
    # Every GL call the page's WebGL 2 (`Web/Host/src/webgl.ts`): each
    # function declared again as a wasm import from `webgl`, by its own
    # name. Swift takes an import only with both attributes, so a pragma
    # around gl3.h won't do. Khronos's prototypes are a line each.
    {
        echo "/* Generated by Vendor/build.sh from gl3.h: the GL calls as the page's imports. */"
        echo "#include <GLES3/gl3.h>"
        sed -nE 's/^GL_APICALL (.*)GL_APIENTRY (gl[A-Za-z0-9_]+) (.*)$/__attribute__((import_module("webgl"), import_name("\2"))) GL_APICALL \1GL_APIENTRY \2 \3/p' "$SRC/gl3.h"
    } > "$prefix/include/GLES3/gl3_webgl.h"
    echo "  GLES 3 headers, $(grep -c import_name "$prefix/include/GLES3/gl3_webgl.h") calls as imports"

    # SDL3's headers, at the tag the Android build pins (Scripts/config.sh):
    # the renderer names a few of SDL's types and calls, which the web shell
    # answers itself (`Shell/Sources/CAndroidShell/web.c`). No SDL is built.
    local sdl_tag
    sdl_tag="$(sed -n 's/^SDL_TAG="\(.*\)"$/\1/p' "$HERE/../Scripts/config.sh")"
    local sdl="$SRC/SDL-$sdl_tag"
    if [ ! -d "$sdl/include/SDL3" ]; then
        rm -rf "$sdl"
        git -c advice.detachedHead=false clone --quiet --depth 1 --branch "$sdl_tag" https://github.com/libsdl-org/SDL "$sdl"
    fi
    rm -rf "$prefix/include/SDL3"
    cp -R "$sdl/include/SDL3" "$prefix/include/SDL3"
    echo "  SDL3 headers ($sdl_tag)"

    # The shell's own .pc, beside the text stack's: the headers above and zlib.
    cat > "$prefix/lib/pkgconfig/spritekit-web.pc" <<PC
prefix=\${pcfiledir}/../..
Name: spritekit-web
Description: zlib $ZLIB_VERSION, the GLES 3 headers and SDL3's, for the web shell
Version: $ZLIB_VERSION
Cflags: -I\${prefix}/include
Libs: -L\${prefix}/lib -lz
PC
}

# Matched to what SwiftPM links test bundles against, so the archives do not
# come back as "built for a newer macOS than being linked".
HOST_FLAGS=(-DCMAKE_OSX_DEPLOYMENT_TARGET=14.0)

what="${1:-all}"

echo "FreeType $FREETYPE_VERSION, HarfBuzz $HARFBUZZ_VERSION"
fetch "$FREETYPE_URL" "$FREETYPE_SHA256" "freetype-$FREETYPE_VERSION.tar.xz"
fetch "$HARFBUZZ_URL" "$HARFBUZZ_SHA256" "harfbuzz-$HARFBUZZ_VERSION.tar.xz"
unpack "freetype-$FREETYPE_VERSION.tar.xz" "freetype-$FREETYPE_VERSION"
unpack "harfbuzz-$HARFBUZZ_VERSION.tar.xz" "harfbuzz-$HARFBUZZ_VERSION"

case "$what" in
    host)    build_one host "${HOST_FLAGS[@]}" ;;
    android) build_android arm64-v8a aarch64-linux-android
             build_android x86_64    x86_64-linux-android ;;
    arm64-v8a) build_android arm64-v8a aarch64-linux-android ;;
    x86_64)    build_android x86_64    x86_64-linux-android ;;
    all)     build_one host "${HOST_FLAGS[@]}"
             build_android arm64-v8a aarch64-linux-android
             build_android x86_64    x86_64-linux-android ;;
    windows) build_one windows ;;
    wasm)    build_wasm wasip1 ;;
    wasm-threads) build_wasm wasip1-threads ;;
    *) echo "usage: build.sh [host|android|arm64-v8a|x86_64|windows|wasm|wasm-threads|all]" >&2; exit 2 ;;
esac

echo
echo "built into $OUT"
