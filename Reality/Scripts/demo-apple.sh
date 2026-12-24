#!/bin/bash
#
# Builds the demo (Reality/Demo) into an app for the iOS Simulator, where Apple's
# RealityKit and SpriteKit draw it: what the port's is to look like. Prints the
# app's path last.
#
#   Reality/Scripts/demo-apple.sh
set -euo pipefail

root="$(cd "$(dirname "$0")/../.." && pwd)"
build="$root/.build/reality-demo-apple"
app="$build/RealityDemo.app"

(cd "$root/Reality/Demo" && xcodebuild build -scheme RealityAppleDemo -destination 'generic/platform=iOS Simulator' \
    -derivedDataPath "$build/DerivedData" ARCHS=arm64 \
    -skipMacroValidation -skipPackagePluginValidation CODE_SIGNING_ALLOWED=NO) | { grep -E "error:|BUILD" || true; }

rm -rf "$app"
mkdir -p "$app"
cp "$build/DerivedData/Build/Products/Debug-iphonesimulator/RealityAppleDemo" "$app/"
cp "$root/Text/Tests/Fixtures/Fonts/Montserrat.ttf" "$app/"
# A package's executable says it was linked with the SDK of its oldest iOS, for
# which RealityKit plays animations another way (`.autoReverse` stops after one
# turn). An app that Xcode links says which it was.
xcrun vtool -set-build-version iossim 26.0 "$(xcrun --sdk iphonesimulator --show-sdk-version)" -replace -output "$app/RealityAppleDemo" "$app/RealityAppleDemo" 2>/dev/null
sdk="$(xcrun --sdk iphonesimulator --show-sdk-path)"
xcrun -sdk iphonesimulator metal -target air64-apple-ios26.0-simulator -isysroot "$sdk" \
    "$root/Reality/Demo/Shaders/demo.metal" -o "$app/default.metallib"
cat > "$app/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>RealityAppleDemo</string>
<key>CFBundleIdentifier</key><string>com.example.realitydemo</string>
<key>CFBundleName</key><string>Reality Demo</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>1.0</string>
<key>CFBundleVersion</key><string>1</string>
<key>MinimumOSVersion</key><string>26.0</string>
<key>UIAppFonts</key><array><string>Montserrat.ttf</string></array>
<key>UILaunchScreen</key><dict/>
<key>UIApplicationSceneManifest</key><dict><key>UIApplicationSupportsMultipleScenes</key><false/></dict>
<key>UISupportedInterfaceOrientations</key><array><string>UIInterfaceOrientationPortrait</string><string>UIInterfaceOrientationLandscapeLeft</string><string>UIInterfaceOrientationLandscapeRight</string></array>
</dict></plist>
PLIST
codesign --force --sign - "$app"
echo "$app"
