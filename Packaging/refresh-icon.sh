#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
temp=$(mktemp -d)
trap 'rm -rf "$temp"' EXIT
clang -fobjc-arc -framework AppKit Icon.m -o "$temp/icon"
dir="MeowLingo.iconset"
mkdir -p "$dir"
for n in 16 32 128 256 512; do
  "$temp/icon" Photograph.png icns "$n" "$dir/icon_${n}x${n}.png"
  "$temp/icon" Photograph.png icns "$((n*2))" "$dir/icon_${n}x${n}@2x.png"
done
"$temp/icon" Photograph.png square 1024 MeowLingo.png
"$temp/icon" Photograph.png wide 1024 MeowLingo-4x3.png
"$temp/icon" Photograph.png mark 384 MeowLingoMark.png
"$temp/icon" Photograph.png mark 128 ../Bridge/meowlingo.png
python3 - "$dir" <<'PYTHON'
from pathlib import Path
from struct import pack
import sys
icons=Path(sys.argv[1])
chunks=bytearray()
for n,k,k2 in [(16,"icp4","ic11"),(32,"icp5","ic12"),(128,"ic07","ic13"),(256,"ic08","ic14"),(512,"ic09","ic10")]:
    for tag,suffix in [(k,""),(k2,"@2x")]:
        image=(icons/f"icon_{n}x{n}{suffix}.png").read_bytes()
        chunks+=pack(">4sI",tag.encode(),8+len(image))+image
Path("MeowLingo.icns").write_bytes(pack(">4sI",b"icns",len(chunks)+8)+chunks)
PYTHON
