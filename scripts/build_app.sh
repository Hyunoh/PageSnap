#!/usr/bin/env bash
# PageSnap.app 을 빌드한다.
#
#   ./scripts/build_app.sh                 # ad-hoc 서명 (재빌드마다 권한 재허용 필요)
#   CODESIGN_IDENTITY="Apple Development: 홍길동 (ABCDE12345)" ./scripts/build_app.sh
#                                          # 개발자 인증서 서명 (재빌드해도 권한 유지)
#
# 사용 가능한 인증서 확인: security find-identity -v -p codesigning
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

CONFIG="${CONFIG:-release}"
APP="$ROOT/build/PageSnap.app"
IDENTITY="${CODESIGN_IDENTITY:--}"

echo "▶ swift build -c $CONFIG"
swift build -c "$CONFIG"
BIN_DIR="$(swift build -c "$CONFIG" --show-bin-path)"

echo "▶ 앱 번들 조립: $APP"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN_DIR/PageSnap" "$APP/Contents/MacOS/PageSnap"
cp "$ROOT/Resources/Info.plist" "$APP/Contents/Info.plist"
if [[ -f "$ROOT/Resources/AppIcon.icns" ]]; then
  cp "$ROOT/Resources/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
  /usr/libexec/PlistBuddy -c "Add :CFBundleIconFile string AppIcon" "$APP/Contents/Info.plist" >/dev/null 2>&1 || true
fi

echo "▶ 서명: $IDENTITY"
codesign --force --sign "$IDENTITY" --identifier com.pagesnap.app "$APP"
codesign --verify --verbose=1 "$APP"

echo
echo "✓ 완료: $APP"
if [[ "$IDENTITY" == "-" ]]; then
  echo "  (ad-hoc 서명입니다. 다시 빌드하면 화면 기록·손쉬운 사용 권한을 다시 허용해야 할 수 있습니다.)"
fi
echo "  실행: open \"$APP\""
