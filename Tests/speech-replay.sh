#!/bin/bash
# An isolated test bundle keeps settings and desktop permissions separate.
set -euo pipefail
cd "$(dirname "$0")/.."
dir=$(mktemp -d /tmp/MeowLingoSpeech.XXXXXXXX)
app="$dir/SpeechReplay.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp -R Bridge "$app/Contents/Resources/"
cp Packaging/MeowLingoMark.png "$app/Contents/Resources/"
cat > "$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>com.luke.MeowLingo.SpeechReplay</string>
<key>CFBundleExecutable</key><string>SpeechReplay</string>
<key>CFBundleName</key><string>SpeechReplay</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>NSSpeechRecognitionUsageDescription</key><string>Test local recognition on synthesized speech.</string>
</dict></plist>
PLIST
for name in CallInput MicrophoneInput Sink; do
    clang -mmacosx-version-min=26.0 -fobjc-arc -O2 -c "Sources/$name.m" -o "$dir/$name.o"
done
./swift.sh -D UI_CHECK -D SPEECH_REPLAY -import-objc-header Sources/Host.h Sources/*.swift Tests/SpeechReplay.swift "$dir/Sink.o" "$dir/CallInput.o" "$dir/MicrophoneInput.o" -framework AudioToolbox -framework CoreMediaIO -o "$app/Contents/MacOS/SpeechReplay"
codesign --sign - "$app"
echo "$app"
