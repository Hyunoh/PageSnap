# PageSnap

웹 전자책을 자동으로 넘기며 캡처해 PDF·Kindle PDF·텍스트 EPUB으로 만드는 macOS 앱 (Swift 6, SwiftUI, Vision OCR, LLM·네트워크 미사용).

**새 세션은 먼저 [작업 인계](docs/HANDOFF.md)를 읽는다** — 현재 상태, 이 사용자와 일하는 방식, 규칙을 만들 때의 원칙, 결정 사항과 근거, 남은 문제, 검증 방법이 있다. 요구사항은 [PRD](docs/PRD.md), 설계는 [TRD](docs/TRD.md), 사용법은 [README](README.md).

## 핵심 지침

- 대화·문서·커밋 메시지·코드 주석은 **한국어**.
- 문제를 고치기 전에 **실제 캡처로 원인을 실험해 수치로** 보여 준다. 새 보정 규칙은 문제 사례가 고쳐지는지와 **일반 본문에서 오탐 0**인지를 둘 다 확인한다.
- LLM·네트워크를 쓰지 않는다. 흔적(넓은 글자 상자, 판독 불일치 등)이 있는 오류만 규칙으로 고치고, 판정할 수 없으면 첫 판독을 유지한다.
- **커밋·푸시, 앱 종료·재실행은 매번 사용자에게 묻는다.**
- 실제 사례는 회귀 테스트로 남긴다. 합성 테스트의 줄 너비는 `naturalWidth`로 글자 수에 맞춘다.

## 명령

```bash
swift test                    # PageSnapCore 단위 테스트
bash scripts/build_app.sh     # release 빌드 → build/PageSnap.app (PageSnap Local Signing 인증서로 서명, 권한 유지)
bash scripts/ocr_check.sh <캡처 폴더> [--pages 13,14] [--raw] [--cache a.json] [--title 제목]   # 앱 없이 인식·재구성 확인
bash scripts/make_icon.sh     # Resources/AppIcon-1024.png → Resources/AppIcon.icns (아이콘 바꿀 때만)
```

캡처 원본: `~/Library/Caches/PageSnap/session-*/NNNN.png` (완료 화면 [완료] 전까지만 있다).

## 앱 다시 띄우기 (자주 틀리는 부분)

- 앱이 켜져 있으면 `open build/PageSnap.app`은 **예전 앱을 앞으로 가져올 뿐** 새 빌드를 띄우지 않는다. 먼저 끈다:
  `osascript -e 'quit app id "com.pagesnap.app"'`
- 글자 인식 미리보기 시트가 열려 있으면 종료가 거부된다(-128). 사용자가 시트를 닫아야 한다. 강제 종료하지 않는다.
- `open -n`은 이미 켜져 있어도 **사본을 하나 더** 띄운다. 꺼져 있는데 `open`이 안 먹을 때만 쓴다.
- 특정 인스턴스만 끄기: `osascript -l JavaScript -e "ObjC.import('AppKit'); \$.NSRunningApplication.runningApplicationWithProcessIdentifier(PID).terminate"`
- 실행 중인 빌드 확인: 프로세스 시작 시각(`ps -o lstart`)과 `build/PageSnap.app/Contents/MacOS/PageSnap` 수정 시각 비교.

## 구조 메모

- `Sources/PageSnapCore`: 테스트 가능한 순수 로직 (재구성 `TextReconstructor`, EPUB, 보정 규칙 `MissingGlyph`·`ReadingArbiter`·`TitleCorrection`·`HanjaSupport`, `LoadingScreen` 등)
- `Sources/PageSnap`: 앱 (Vision 호출은 `Services/TextRecognizer.swift`, 캡처 루프는 `Session/CaptureSession.swift`, 영역 지정은 `Views/RegionSelector.swift`, 미리보기는 `Views/OCRPreviewView.swift`)
- `Tools/ocr-check`: 검증 도구 (`scripts/ocr_check.sh`가 앱 인식 코드와 함께 컴파일)
- Vision에도 `NormalizedRect`가 있어 앱 타깃에서는 `PageSnapCore.NormalizedRect`로 쓴다.
- SwiftUI 시트는 macOS에서 크기 조절이 꺼져 있다 → `WindowAccessor`로 `.resizable`을 켠다.
