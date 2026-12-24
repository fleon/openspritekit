#!/bin/bash
#
# Builds the demo (Reality/Demo: SpriteKit over RealityKit) into an APK, in
# the Gradle project a game starts from (Templates/App/base).
#
#   Reality/Scripts/demo-android.sh                    # arm64-v8a, unoptimised
#   Reality/Scripts/demo-android.sh --release          # optimised, to time frames
#   Reality/Scripts/demo-android.sh --debug x86_64     # what else build-shell.sh takes
#
# Laid out under .build/reality-demo as a game's repository is, the runtime a
# link to this checkout. Prints the APK's path last. Needs what
# Scripts/check-template.sh does.

set -euo pipefail

root="$(cd "$(dirname "$0")/../.." && pwd)"
game="$root/.build/reality-demo"
export GAME_ANDROID_DIR="$game/Android" GAME_PACKAGE_DIR="$root/Reality/Demo"

. "$root/Scripts/config.sh"

mode=--debug
abi=arm64-v8a
for arg in "$@"; do
    case "$arg" in
        --*) mode="$arg" ;;
        *) abi="$arg" ;;
    esac
done
package="com.example.realitydemo"
path="${package//.//}"

mkdir -p "$game/Android/App" "$game/Assets/Fonts" "$game/Assets/Shaders"
ln -sfn "$root" "$game/openspritekit"
cp "$root/Text/Tests/Fixtures/Fonts/Montserrat.ttf" "$game/Assets/Fonts/"
cp "$root"/Reality/Demo/Shaders/*.glsl "$game/Assets/Shaders/"
# Gradle's own state and what the shell stages survive between runs.
rsync -a --delete --exclude /.gradle --exclude build --exclude jniLibs \
    "$root/Templates/App/base/" "$game/Android/App/"
java="$game/Android/App/app/src/main/java"
mkdir -p "$java/$path"
mv "$java/PACKAGE_PATH/"* "$java/$path/"
rmdir "$java/PACKAGE_PATH"
grep -rlI --exclude-dir=build --exclude-dir=.gradle --exclude-dir=jniLibs \
    -e GAME_ -e PACKAGE_ -e APP_NAME -e XCODE_PROJECT "$game/Android/App" |
    while read -r file; do
        perl -pi -e "
            s/GAME_SIGNING_ITEM/Reality Demo Upload Key/g;
            s/PACKAGE_NAME/$package/g;
            s/APP_NAME/Reality Demo/g;
            s/XCODE_PROJECT/RealityDemo/g;
        " "$file"
    done
# It draws no art of its own; the app won't package without an index of some.
node "$root/Tools/guard.js" 12 -- node "$root/Tools/Art/xcassets-art.js" \
    "$game/Android/Assets" "$root/Templates/Check/Assets.xcassets" --png

"$root/Scripts/build-shell.sh" "$mode" "$abi"
(cd "$game/Android/App" && ./gradlew --no-daemon -q assembleDebug \
    "-Pgame.abis=$abi" -Pgame.versionCode=1 -Pgame.versionName=1.0)
echo "$game/Android/App/app/build/outputs/apk/debug/app-debug.apk"
