#!/bin/bash
#
# Checks a game's shaders, which it writes once in Metal and once in GLSL
# (Docs/RealityKit.md, "Shaders, written twice"): that each function has a twin
# of its name and kind, and that all compile, the GLSL ones in each program the
# port builds round one. For a game's checks: anything wrong is named by file
# and line, and fails.
#
#   Reality/Scripts/shaders.sh <folder>... [--except <name>,<name>]
#
# The folders are searched for .metal and .glsl files. --except names functions
# that only one side is to have. Needs a Mac with Xcode's Metal toolchain;
# fetches ANGLE if there is none.

set -euo pipefail
reality="$(cd "$(dirname "$0")/.." && pwd)"
if [ $# = 0 ]; then echo "usage: shaders.sh <folder>... [--except <name>,<name>]" >&2; exit 2; fi
if [ -z "${ANGLE_DIR:-}" ] && [ ! -d "$HOME/Library/Android/sdk/emulator/lib64/gles_angle" ]; then "$reality/Scripts/angle.sh"; fi
swift build --package-path "$reality" --product RealityParity >&2
"$reality/.build/debug/RealityParity" shaders "$@"
