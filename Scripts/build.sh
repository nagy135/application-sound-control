#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
swift build -c release
bin=$(swift build -c release --show-bin-path)
mkdir -p dist
stage=$(mktemp -d "$PWD/dist/stage.XXXXXXXX")
trap 'rm -rf "$stage"' EXIT
name="Application Sound Control.app"
app="$stage/$name"
mkdir -p "$app/Contents/"{MacOS,Resources}
cp "$bin/SoundControl" "$app/Contents/MacOS/"
cp Resources/Info.plist "$app/Contents/"
xcrun swift Scripts/icon.swift "$stage/AppIcon.iconset"
iconutil -c icns "$stage/AppIcon.iconset" -o "$app/Contents/Resources/AppIcon.icns"
codesign --force --options runtime --sign "${SIGN_IDENTITY:--}" "$app"
codesign --verify --strict --deep "$app"
if [[ -d "dist/$name" ]]; then mv "dist/$name" "$stage/previous.app"; fi
mv "$app" dist/
echo "Built $PWD/dist/$name"
