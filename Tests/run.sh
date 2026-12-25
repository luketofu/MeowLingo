#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
jsc=/System/Library/Frameworks/JavaScriptCore.framework/Versions/A/Helpers/jsc
"$jsc" Tests/Shell.js Bridge/queue.js Bridge/engine.js Tests/Engine.js
./Tests/native.sh
