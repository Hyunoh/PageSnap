#!/usr/bin/env bash
# PageSnap.app 을 빌드한다.
#
#   ./scripts/build_app.sh
#
# 서명 인증서는 다음 순서로 고른다. 같은 인증서로 계속 서명하므로 다시 빌드해도
# macOS가 화면 기록·손쉬운 사용 권한을 그대로 인식한다.
#   1. 환경변수 CODESIGN_IDENTITY (직접 지정)
#   2. 키체인의 "Apple Development" 인증서 (Xcode에 Apple ID로 로그인한 경우)
#   3. 키체인의 "PageSnap Local Signing" 인증서 — 없으면 처음 한 번 자동으로 만든다
#      (scripts/create_signing_cert.sh). 만들지 않으려면 PAGESNAP_NO_CERT=1
#   4. 모두 실패하면 ad-hoc 서명 (재빌드마다 권한을 다시 허용해야 함)
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

CONFIG="${CONFIG:-release}"
APP="$ROOT/build/PageSnap.app"
LOCAL_CERT="PageSnap Local Signing"

# 인증서 이름이 들어 있는 줄에서 SHA-1 해시를 꺼낸다.
find_identity() {
  local pattern="$1" flags="$2"
  security find-identity $flags -p codesigning 2>/dev/null | grep -F "\"$pattern" | head -1 | awk '{print $2}' || true
}

pick_identity() {
  if [[ -n "${CODESIGN_IDENTITY:-}" ]]; then
    IDENTITY="$CODESIGN_IDENTITY"; IDENTITY_NAME="$CODESIGN_IDENTITY"; return
  fi
  local hash
  hash="$(find_identity "Apple Development" -v)"
  if [[ -n "$hash" ]]; then
    IDENTITY="$hash"; IDENTITY_NAME="Apple Development 인증서"; return
  fi
  # 직접 만든 인증서는 '신뢰되지 않음'으로 표시되지만 서명에는 쓸 수 있으므로 -v 없이 찾는다.
  hash="$(find_identity "$LOCAL_CERT" "")"
  if [[ -z "$hash" && -z "${PAGESNAP_NO_CERT:-}" ]]; then
    "$ROOT/scripts/create_signing_cert.sh" "$LOCAL_CERT" || true
    hash="$(find_identity "$LOCAL_CERT" "")"
  fi
  if [[ -n "$hash" ]]; then
    IDENTITY="$hash"; IDENTITY_NAME="$LOCAL_CERT"; return
  fi
  IDENTITY="-"; IDENTITY_NAME="ad-hoc"
}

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

pick_identity
echo "▶ 서명: $IDENTITY_NAME"
if ! codesign --force --sign "$IDENTITY" --identifier com.pagesnap.app "$APP"; then
  echo "  ! '$IDENTITY_NAME'(으)로 서명하지 못해 ad-hoc 서명으로 대신합니다."
  IDENTITY="-"; IDENTITY_NAME="ad-hoc"
  codesign --force --sign - --identifier com.pagesnap.app "$APP"
fi
codesign --verify --verbose=1 "$APP"

echo
echo "✓ 완료: $APP"
if [[ "$IDENTITY" == "-" ]]; then
  echo "  (ad-hoc 서명입니다. 다시 빌드하면 화면 기록·손쉬운 사용 권한을 다시 허용해야 합니다.)"
else
  echo "  같은 인증서로 서명했으므로 다시 빌드해도 권한이 유지됩니다."
  echo "  (이 인증서로 처음 빌드했다면 예전 권한 기록과 서명이 달라 한 번만 다시 허용해야 합니다."
  echo "   앱의 권한 화면에서 [권한 기록 초기화 후 다시 시작]을 누르세요.)"
fi
echo "  실행: open \"$APP\""
