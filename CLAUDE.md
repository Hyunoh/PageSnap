# PageSnap

웹 전자책을 자동으로 넘기며 캡처해 PDF·Kindle PDF·텍스트 EPUB으로 만드는 macOS 앱 (Swift 6, SwiftUI, Vision OCR, LLM·네트워크 미사용).

- 먼저 읽기: [작업 인계](docs/HANDOFF.md) (현재 상태·남은 문제·다음 할 일), [PRD](docs/PRD.md), [TRD](docs/TRD.md), [README](README.md)
- 대화·문서·커밋 메시지·코드 주석은 한국어로 쓴다.

## 명령

```bash
swift test                    # PageSnapCore 단위 테스트
bash scripts/make_icon.sh     # Resources/AppIcon-1024.png → Resources/AppIcon.icns (아이콘 바꿀 때만)
bash scripts/build_app.sh     # release 빌드 → build/PageSnap.app (PageSnap Local Signing 인증서로 서명, 권한 유지)
```

## 앱 다시 띄우기 (자주 틀리는 부분)

- 앱이 켜져 있으면 `open build/PageSnap.app`은 **예전 앱을 앞으로 가져올 뿐** 새 빌드를 띄우지 않는다. 먼저 끈다:
  `osascript -e 'quit app id "com.pagesnap.app"'`
- 글자 인식 미리보기 시트가 열려 있으면 종료가 거부된다(-128). 사용자가 시트를 닫아야 한다. 강제 종료하지 않는다.
- `open -n`은 이미 켜져 있어도 **사본을 하나 더** 띄운다. 꺼져 있는데 `open`이 안 먹을 때만 쓴다.
- 특정 인스턴스만 끄기: `osascript -l JavaScript -e "ObjC.import('AppKit'); \$.NSRunningApplication.runningApplicationWithProcessIdentifier(PID).terminate"`
- 실행 중인 빌드 확인: 프로세스 시작 시각(`ps -o lstart`)과 `build/PageSnap.app/Contents/MacOS/PageSnap` 수정 시각 비교.

## 구조 메모

- `Sources/PageSnapCore`: 테스트 가능한 순수 로직 (재구성 `TextReconstructor`, EPUB, 보정 규칙 `MissingGlyph`·`ReadingArbiter`·`TitleCorrection`·`HanjaSupport`, `LoadingScreen` 등)
- `Sources/PageSnap`: 앱 (Vision 호출은 `Services/TextRecognizer.swift`, 캡처 루프는 `Session/CaptureSession.swift`, 영역 지정은 `Views/RegionSelector.swift`)
- Vision에도 `NormalizedRect`가 있어 앱 타깃에서는 `PageSnapCore.NormalizedRect`로 쓴다.
