#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT
output="$dir"
if [[ $# == 1 ]]; then
    mkdir -p "$1"
    output="$(cd "$1" && pwd)"
fi
clang -mmacosx-version-min=26.0 -fobjc-arc -O2 -c Sources/Sink.m -o "$dir/Sink.o"
clang -mmacosx-version-min=26.0 -fobjc-arc -O2 -c Sources/CallInput.m -o "$dir/CallInput.o"
clang -mmacosx-version-min=26.0 -fobjc-arc -O2 -c Sources/MicrophoneInput.m -o "$dir/MicrophoneInput.o"
./swift.sh -D UI_CHECK -import-objc-header Sources/Host.h Sources/*.swift Tests/Views.swift "$dir/Sink.o" "$dir/CallInput.o" "$dir/MicrophoneInput.o" -framework AudioToolbox -framework CoreMediaIO -o "$dir/MeowLingoViewCheck"
"$dir/MeowLingoViewCheck" "$output"
