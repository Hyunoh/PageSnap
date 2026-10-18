#!/usr/bin/env bash
# PageSnap 전용 로컬 코드 서명 인증서를 로그인 키체인에 한 번만 만든다.
#
# 왜 필요한가: macOS는 화면 기록·손쉬운 사용 권한을 앱의 "서명"에 묶어 기억한다.
# 인증서 없이(ad-hoc) 서명하면 빌드할 때마다 서명이 바뀌어 권한을 다시 허용해야 한다.
# 같은 인증서로 계속 서명하면 다시 빌드해도 macOS가 같은 앱으로 인식한다.
#
# 이 인증서는 이 Mac에서 PageSnap을 서명하는 데만 쓰이며, 배포·공증에는 쓸 수 없다.
# 지우려면: 키체인 접근 앱 › 로그인 › 인증서에서 "PageSnap Local Signing"을 삭제.
set -euo pipefail

NAME="${1:-PageSnap Local Signing}"
KEYCHAIN="$HOME/Library/Keychains/login.keychain-db"

if security find-certificate -c "$NAME" "$KEYCHAIN" >/dev/null 2>&1; then
  echo "이미 있습니다: $NAME"
  exit 0
fi

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
# 시스템 기본 openssl(LibreSSL)을 써야 키체인이 읽을 수 있는 p12가 만들어진다.
OPENSSL=/usr/bin/openssl
PASS="pagesnap-$RANDOM$RANDOM"

cat > "$TMP/cert.cnf" <<CNF
[ req ]
distinguished_name = dn
x509_extensions = ext
prompt = no
[ dn ]
CN = $NAME
[ ext ]
basicConstraints = critical, CA:false
keyUsage = critical, digitalSignature
extendedKeyUsage = critical, codeSigning
CNF

echo "▶ 로컬 서명 인증서 만들기: $NAME (유효기간 10년)"
"$OPENSSL" req -x509 -newkey rsa:2048 -nodes -days 3650 -sha256 \
  -keyout "$TMP/key.pem" -out "$TMP/cert.pem" -config "$TMP/cert.cnf" >/dev/null 2>&1
"$OPENSSL" pkcs12 -export -inkey "$TMP/key.pem" -in "$TMP/cert.pem" \
  -out "$TMP/identity.p12" -name "$NAME" -passout "pass:$PASS" >/dev/null 2>&1

echo "▶ 로그인 키체인에 추가"
security import "$TMP/identity.p12" -k "$KEYCHAIN" -P "$PASS" -T /usr/bin/codesign >/dev/null

echo "✓ 완료. 처음 서명할 때 키체인 접근 확인 창이 뜨면 로그인 암호를 입력하고 [항상 허용]을 누르세요."
