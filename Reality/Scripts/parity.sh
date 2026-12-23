#!/bin/bash
#
# Draws every scene in Reality/Parity with the port, through ANGLE, and
# compares it with Apple's picture of it (Docs/RealityKit.md, "Parity").
#
#   Reality/Scripts/parity.sh                 # against the pictures kept here
#   Reality/Scripts/parity.sh --record        # draw Apple's again first
#
# --record needs a Mac whose GPU runs RealityKit, and also measures the
# numbers the port's tests are held to. ANGLE is the Android emulator's,
# or what angle.sh fetches; ANGLE_DIR names another's folder. A sheet a scene (Apple's, the port's, and
# ten times the difference) goes to the folder printed at the end, or SHEETS.

set -euo pipefail
reality="$(cd "$(dirname "$0")/.." && pwd)"
pictures="$reality/Parity/Pictures"
sheets="${SHEETS:-$(mktemp -d)}"
if [ "${1:-}" = --record ]; then
    # Outside the package, where `RealityKit` is Apple's.
    xcrun swiftc -O "$reality"/Parity/Scenes/*.swift "$reality"/Parity/Apple/*.swift -o "$sheets/apple"
    mkdir -p "$pictures"
    SDKROOT="$(xcrun --sdk macosx --show-sdk-path)" "$sheets/apple" "$pictures"
    rm "$sheets/apple"
fi
swift build --package-path "$reality" --product RealityParity
"$reality/.build/debug/RealityParity" compare "$pictures" "$sheets" || status=$?
echo "sheets in $sheets"
exit "${status:-0}"
