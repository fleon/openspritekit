#!/bin/bash
#
# Builds the parity run's program for Android and runs it from the device's
# shell: no app, no window, a GLES context of its own. For a phone, wrap it in
# Scripts/device-lock.sh, and keep its screen on for a benchmark, or it is three
# times as slow; an emulator says only whether the pictures match.
#
#   Reality/Scripts/on-device.sh <serial> parity    # draw there, compare here
#   Reality/Scripts/on-device.sh <serial> bench [width height]
#   Reality/Scripts/on-device.sh <serial> characters [width height]
#   Reality/Scripts/on-device.sh <serial> clips [width height]
#   Reality/Scripts/on-device.sh <serial> lights [width height]
#   Reality/Scripts/on-device.sh <serial> modifiers [width height]
#   Reality/Scripts/on-device.sh <serial> environments [width height]
#   Reality/Scripts/on-device.sh <serial> picking
#
# ABI=x86_64 for an emulator on an Intel Mac.

. "$(dirname "$0")/../../Scripts/config.sh"
require_ndk
use_swiftly
set -euo pipefail

serial="$1"
mode="$2"
shift 2
reality="$RUNTIME_DIR/Reality"
abi="${ABI:-arm64-v8a}"
swiftpm=(--package-path "$reality" --swift-sdk "$SWIFT_SDK" --triple "$(swift_triple "$abi")" -c release --product RealityParity)
swift build "${swiftpm[@]}"
staged="$(mktemp -d)"
trap 'rm -rf "$staged"' EXIT
stage_with_dependencies "$(swift build "${swiftpm[@]}" --show-bin-path)/RealityParity" "$staged" "$abi"

there=/data/local/tmp/reality-parity
device() { timeout "${LIMIT:-60}" adb -s "$serial" "$@"; }
device shell "rm -rf $there && mkdir -p $there/pictures"
device push "$staged/." "$there/" >/dev/null
trap 'rm -rf "$staged"; device shell "rm -rf $there"' EXIT
if [ "$mode" != parity ]; then
    LIMIT=600 device shell "cd $there && LD_LIBRARY_PATH=. ./RealityParity $mode $*"
else
    device shell "cd $there && LD_LIBRARY_PATH=. ./RealityParity draw pictures"
    mine="$(mktemp -d)"
    device pull "$there/pictures" "$mine/" >/dev/null
    swift build --package-path "$reality" --product RealityParity
    "$reality/.build/debug/RealityParity" compare "$reality/Parity/Pictures" "$mine" "$mine/pictures" || status=$?
    echo "sheets in $mine"
    exit "${status:-0}"
fi
