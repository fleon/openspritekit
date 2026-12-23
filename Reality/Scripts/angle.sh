#!/bin/bash
#
# Fetches an ANGLE for a Mac (GLES 3 over Metal) into Vendor/angle, where the
# port's picture tests and parity.sh look for one: two libraries out of the
# Android emulator's download, checked against its hash. A Mac with the
# emulator installed needs none of this.
#
#   Reality/Scripts/angle.sh

set -euo pipefail
BUILD=16970787
SHA256=9824ef77c4319fe123e6446d9a8b88e49c51eea458ef85986f7fc309499ee3ac

angle="$(cd "$(dirname "$0")/../.." && pwd)/Vendor/angle"
if [ "$(cat "$angle/build" 2>/dev/null)" = "$BUILD" ]; then exit 0; fi
scratch="$(mktemp -d)"
trap 'rm -rf "$scratch"' EXIT
curl -fL --retry 3 -o "$scratch/emulator.zip" "https://dl.google.com/android/repository/emulator-darwin_aarch64-$BUILD.zip"
echo "$SHA256  $scratch/emulator.zip" | shasum -a 256 -c -
mkdir -p "$angle"
unzip -qjo "$scratch/emulator.zip" emulator/lib64/gles_angle/libEGL.dylib emulator/lib64/gles_angle/libGLESv2.dylib -d "$angle"
echo "$BUILD" > "$angle/build"
echo "ANGLE $BUILD in $angle"
