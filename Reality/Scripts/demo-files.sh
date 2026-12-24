#!/bin/bash
#
# Puts the demo's own files where a shell looks for a game's: its font, and its
# shaders.
#
#   Reality/Scripts/demo-files.sh <folder>
set -euo pipefail

root="$(cd "$(dirname "$0")/../.." && pwd)"
mkdir -p "$1/fonts" "$1/resources/Shaders"
cp "$root/Text/Tests/Fixtures/Fonts/Montserrat.ttf" "$1/fonts/"
cp "$root"/Reality/Demo/Shaders/*.glsl "$1/resources/Shaders/"
