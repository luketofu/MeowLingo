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
./swift.sh -D UI_CHECK -import-objc-header Sources/Sink.h Sources/*.swift Tests/Views.swift "$dir/Sink.o" -framework CoreMediaIO -o "$dir/MeowLingoViewCheck"
"$dir/MeowLingoViewCheck" "$output"
