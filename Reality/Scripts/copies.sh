#!/bin/bash
#
# Holds the copies Apple's systems before iOS 26 are given (`RepeatedMesh`,
# Docs/RealityKit.md, "Copies before iOS 26") to the system's own instancing,
# byte for byte, and times both.
#
#   Reality/Scripts/copies.sh                      # on this Mac
#   Reality/Scripts/copies.sh <simulator's UDID>   # in a booted iOS Simulator
#
# A simulator older than iOS 26 has no instancing: its picture is held to this
# Mac's, and may be off by a little where the systems draw apart. The pictures
# go to the folder printed at the end, or OUT.

set -euo pipefail
reality="$(cd "$(dirname "$0")/.." && pwd)"
out="${OUT:-$(mktemp -d)}"
mkdir -p "$out"

# Outside the package, where `RealityKit` is Apple's.
sed -e 's/^import RealityKitShim/import RealityKit/' -e 's/^import SpriteKitShim/import simd/' "$reality/Sources/PlatformReality/RepeatedMesh.swift" > "$out/RepeatedMesh.swift"
build() { # <sdk> <swift target> <metal target> <name>
    xcrun -sdk "$1" metal -target "$3" "$reality/Parity/Copies/copies.metal" -o "$out/$4.metallib"
    xcrun -sdk "$1" swiftc -O -swift-version 5 -default-isolation MainActor -suppress-warnings -target "$2" "$reality/Parity/Copies/main.swift" "$out/RepeatedMesh.swift" -o "$out/$4"
}
build macosx arm64-apple-macos26.0 air64-apple-macos15.0 mac
run=("$out/mac" "$out/mac.metallib")
if [ $# -gt 0 ]; then
    build iphonesimulator arm64-apple-ios18.0-simulator air64-apple-ios18.0-simulator simulator
    run=(xcrun simctl spawn "$1" "$out/simulator" "$out/simulator.metallib")
fi

status=0
for crowd in "16 24 1500" "16 100 1000" "60 10 1000"; do
    name="${crowd// /-}"
    read -ra numbers <<< "$crowd"
    {
        if ! "${run[@]}" instances "${numbers[@]}" "$out/$name-instances"; then
            echo "  held to this Mac's instances:"
            "$out/mac" "$out/mac.metallib" instances "${numbers[@]}" "$out/$name-instances"
        fi
        "${run[@]}" merged "${numbers[@]}" "$out/$name-merged"
        "${run[@]}" entities "${numbers[@]}" "$out/$name-entities"
    }
    if cmp -s "$out/$name-instances" "$out/$name-merged"; then echo "  the same picture"; else
        echo "  the pictures differ"
        status=1
    fi
done
echo "pictures in $out (rgba16Float, 1266 × 585)"
exit "$status"
