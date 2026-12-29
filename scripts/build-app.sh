#!/bin/bash
# Builds dist/Murmel.app. "debug" as the first argument builds in seconds instead of minutes.
# Signs with the first Apple Development certificate, so that macOS keeps the permissions across builds. Without one, the app
# works as well, but macOS asks for the permissions again after every build.
set -euo pipefail
cd "$(dirname "$0")/.."
configuration="${1:-release}"
swift build -c "$configuration" --product Murmel
products="$(swift build -c "$configuration" --show-bin-path)"
app="dist/Murmel.app"
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Frameworks" "$app/Contents/Resources"
cp App/Info.plist "$app/Contents/"
cp App/Murmel.icns "$app/Contents/Resources/"
licences="$app/Contents/Resources/Licences"
mkdir "$licences"
cp LICENSE THIRD-PARTY.md .build/checkouts/FluidAudio/ThirdPartyLicenses/{fastcluster,vbx}-LICENSE.md "$licences/"
cp Vendor/TinyASR.xcframework/LICENSE "$licences/Apache-2.0.txt"
cp "$products/Murmel" "$app/Contents/MacOS/"
cp -R "$products/llama.framework" "$products/whisper.framework" "$app/Contents/Frameworks/"
install_name_tool -add_rpath @executable_path/../Frameworks "$app/Contents/MacOS/Murmel"
identity="${IDENTITY:-$(security find-identity -v -p codesigning | awk '/Apple Development/ {print $2; exit}')}"
sign=(codesign --force --timestamp=none --sign "${identity:--}")
# The hardened runtime loads only libraries of the same team, and without a certificate there is no team.
if [ "${identity:--}" != - ]; then sign+=(--options runtime); fi
"${sign[@]}" "$app"/Contents/Frameworks/*.framework
"${sign[@]}" --entitlements App/Murmel.entitlements "$app"
codesign --verify --strict --deep "$app"
echo "$app"
