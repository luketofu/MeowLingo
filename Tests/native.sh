#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT
clang -mmacosx-version-min=26.0 -fobjc-arc -O2 -c Sources/Sink.m -o "$dir/Sink.o"
clang -mmacosx-version-min=26.0 -fobjc-arc -O2 -c Sources/CallInput.m -o "$dir/CallInput.o"
./swift.sh -D TESTING -O -import-objc-header Sources/Host.h Sources/{Bridge,Video,Audio,Meter,CallAudio,SubtitlePresentation}.swift Tests/Native.swift "$dir/Sink.o" "$dir/CallInput.o" -framework CoreMediaIO -o "$dir/bench"
"$dir/bench" "$@"
