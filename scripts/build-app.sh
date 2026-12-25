#!/bin/bash
# Builds dist/Murmel.app and signs it with the first Apple Development certificate, so that macOS keeps the
# permissions across builds. "debug" as the first argument builds in seconds instead of minutes.
set -euo pipefail
cd "$(dirname "$0")/.."
configuration="${1:-release}"
swift build -c "$configuration" --product Murmel
products="$(swift build -c "$configuration" --show-bin-path)"
app="dist/Murmel.app"
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Frameworks" "$app/Contents/Resources"
cp App/Info.plist "$app/Contents/"
if [ -f App/Murmel.icns ]; then cp App/Murmel.icns "$app/Contents/Resources/"; fi
cp "$products/Murmel" "$app/Contents/MacOS/"
cp -R "$products/llama.framework" "$app/Contents/Frameworks/"
install_name_tool -add_rpath @executable_path/../Frameworks "$app/Contents/MacOS/Murmel"
identity="$(security find-identity -v -p codesigning | awk '/Apple Development/ {print $2; exit}')"
codesign --force --options runtime --timestamp=none --sign "$identity" "$app/Contents/Frameworks/llama.framework"
codesign --force --options runtime --timestamp=none --sign "$identity" --entitlements App/Murmel.entitlements "$app"
codesign --verify --strict --deep "$app"
echo "$app"
