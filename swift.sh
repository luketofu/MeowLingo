#!/bin/bash
set -eu
cache="${TMPDIR:-/tmp}/MeowLingoModules-$UID"
mkdir -p "$cache"
exec xcrun swiftc -module-cache-path "$cache" -swift-version 5 -target arm64-apple-macosx26.0 "$@"
