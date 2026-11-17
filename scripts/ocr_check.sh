#!/bin/bash
# 앱 없이 실제 캡처로 글자 인식·재구성 결과를 본다 (인식 규칙을 바꾼 뒤 전후 비교용).
#   bash scripts/ocr_check.sh ~/Library/Caches/PageSnap/session-…  [--pages 13,14] [--cache /tmp/a.json] [--raw] [--title 제목]
# 두 번 읽기를 끄고 빠르게 보려면 앞에 PAGESNAP_NO_ARBITRATION=1 을 붙인다.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
WORK="$ROOT/.build/ocr-check"
mkdir -p "$WORK"
# 앱 파일을 PageSnapCore와 한 모듈로 컴파일하도록 import를 지우고,
# Vision에도 있는 NormalizedRect는 PageSnapCore 것을 가리키는 별칭으로 바꾼다
for f in Services/TextRecognizer.swift Support/ImageUtils.swift; do
  sed -e 's/^import PageSnapCore$//' -e 's/PageSnapCore\.NormalizedRect/CoreNormalizedRect/g' \
    "$ROOT/Sources/PageSnap/$f" > "$WORK/$(basename "$f")"
done
echo 'typealias CoreNormalizedRect = NormalizedRect' > "$WORK/Alias.swift"
cp "$ROOT/Tools/ocr-check/main.swift" "$WORK/main.swift"
swiftc -O -o "$WORK/ocr-check" "$WORK"/*.swift "$ROOT"/Sources/PageSnapCore/*.swift
exec "$WORK/ocr-check" "$@"
