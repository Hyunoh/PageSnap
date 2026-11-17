#!/bin/bash
# 앱 없이 실제 캡처로 글자 인식·재구성 결과를 본다 (인식 규칙을 바꾼 뒤 전후 비교용).
#   bash scripts/ocr_check.sh ~/Library/Caches/PageSnap/session-…  [--pages 13,14] [--cache /tmp/a.json] [--raw] [--title 제목]
#                                                                  [--figures 출력폴더]
# --figures: 그림·표 영역을 쪽마다 표로 찍고(영역 수·좌표·글자 상자 밖 잉크 비율·영역 안 글자 줄 수), 박스를 그린 쪽 이미지와
#            잘라 낸 그림 PNG를 출력 폴더에 저장한다. --cache를 함께 쓰면 인식은 건너뛰고 영역만 원본 PNG로 다시 계산한다.
#            줄 높이 기준은 모든 쪽 글자 상자 높이의 중앙값이다 (앱과 같음). 기준값 중 일부만 실측했다 (FigureDetector.Options).
#            --figures가 없으면 영역 감지는 꺼져 있다(앱과 같음). PAGESNAP_FIGURES=1을 앞에 붙이면 인식 중에 감지한다.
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
