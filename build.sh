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
clang -arch arm64 -mmacosx-version-min=26.0 -fobjc-arc -O2 -c Sources/CallInput.m -o "$tmp/CallInput.o"
clang -arch arm64 -mmacosx-version-min=26.0 -fobjc-arc -O2 -c Sources/MicrophoneInput.m -o "$tmp/MicrophoneInput.o"
./swift.sh -O -import-objc-header Sources/Host.h Sources/*.swift "$tmp/Sink.o" "$tmp/CallInput.o" "$tmp/MicrophoneInput.o" -framework AudioToolbox -framework CoreMediaIO -o "$app/Contents/MacOS/MeowLingo"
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
dest="${OUTPUT_DIR:-dist}/MeowLingo.app"
mkdir -p "$(dirname "$dest")"
if [[ -e "$dest" ]]; then mv "$dest" "$tmp/previous.app";fi
mv "$app" "$dest"
echo "Built $dest"
# File Provider adds FinderInfo to packages in synced Documents/Desktop.
# Verify the installed bytes as well as a strict copy free of sync metadata.
codesign --verify --deep "$dest"
if ! codesign --verify --deep --strict "$dest" 2>"$tmp/strict.log"; then
    grep -q 'resource fork, Finder information' "$tmp/strict.log" || { cat "$tmp/strict.log" >&2; exit 1; }
    ditto --noextattr --norsrc "$dest" "$app"
    diff -qr "$dest" "$app"
    codesign --verify --deep --strict "$app"
    echo "Finder metadata detected. Verified an identical, metadata-free copy."
fi
