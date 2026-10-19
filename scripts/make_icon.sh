#!/bin/bash
# Resources/AppIcon-1024.png(1024×1024, 투명 배경) → Resources/AppIcon.icns
# 아이콘을 바꾸면 PNG만 교체하고 이 스크립트를 다시 실행한다. build_app.sh가 .icns를 앱에 넣는다.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SRC="$ROOT/Resources/AppIcon-1024.png"
OUT="$ROOT/Resources/AppIcon.icns"
TMP="$(mktemp -d)/AppIcon.iconset"
mkdir -p "$TMP"
for size in 16 32 128 256 512; do
  sips -z $size $size "$SRC" --out "$TMP/icon_${size}x${size}.png" >/dev/null
  sips -z $((size * 2)) $((size * 2)) "$SRC" --out "$TMP/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil -c icns "$TMP" -o "$OUT"
rm -rf "$(dirname "$TMP")"
echo "✓ $OUT"
