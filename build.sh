#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
team="${TEAM_ID:-LOCAL}"
id=com.luke.LiveTranslator.Camera
app="$tmp/MeowLingo.app"
ext="$app/Contents/Library/SystemExtensions/$id.systemextension"
mkdir -p "$app/Contents/"{MacOS,Resources} "$ext/Contents/MacOS" dist
python3 Packaging/metadata.py "$tmp" "$team"
cp "$tmp/app.plist" "$app/Contents/Info.plist"
cp "$tmp/camera.plist" "$ext/Contents/Info.plist"
cp -R Bridge "$app/Contents/Resources/"
cp Packaging/MeowLingo.icns Packaging/MeowLingoMark.png "$app/Contents/Resources/"
clang -arch arm64 -mmacosx-version-min=26.0 -fobjc-arc -O2 Camera/Extension.m -framework Foundation -framework CoreMediaIO -framework CoreVideo -framework CoreMedia -o "$ext/Contents/MacOS/$id"
clang -arch arm64 -mmacosx-version-min=26.0 -fobjc-arc -O2 -c Sources/Sink.m -o "$tmp/Sink.o"
./swift.sh -O -import-objc-header Sources/Sink.h Sources/*.swift "$tmp/Sink.o" -framework CoreMediaIO -o "$app/Contents/MacOS/MeowLingo"
if [[ "$team" = LOCAL ]]; then
    codesign --force --sign - "$ext"
    codesign --force --sign - "$app"
else
    : "${SIGN_IDENTITY:?Supply signing identity}" "${APP_PROFILE:?Supply host profile}" "${CAMERA_PROFILE:?Supply extension profile}"
    cp "$APP_PROFILE" "$app/Contents/embedded.provisionprofile"
    cp "$CAMERA_PROFILE" "$ext/Contents/embedded.provisionprofile"
    codesign --force --timestamp --options runtime --sign "$SIGN_IDENTITY" --entitlements "$tmp/camera.entitlements" "$ext"
    codesign --force --timestamp --options runtime --sign "$SIGN_IDENTITY" --entitlements "$tmp/app.entitlements" "$app"
fi
codesign --verify --strict --deep "$app"
dest="dist/MeowLingo.app"
if [[ -e "$dest" ]]; then mv "$dest" "$tmp/previous.app";fi
mv "$app" "$dest"
echo "Built $dest"
# Finder can add display metadata during the final move on managed volumes.
xattr -d com.apple.FinderInfo "$dest" 2>/dev/null || true
codesign --verify --deep --strict "$dest"
