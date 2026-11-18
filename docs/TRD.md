# PageSnap TRD (Technical Requirements Document)

- 버전: v1.0 (초안)
- 작성일: 2026-10-15
- 관련 문서: [PRD.md](PRD.md)

## 1. 기술 스택

| 항목 | 선택 | 이유 |
|---|---|---|
| 언어 | Swift 6 | macOS 네이티브 API 직접 사용, 외부 런타임 불필요 |
| UI | SwiftUI (+ AppKit 일부) | 창/메뉴바(`MenuBarExtra`)는 SwiftUI, 전체화면 오버레이·HUD는 `NSPanel` |
| 화면 캡처 | ScreenCaptureKit (`SCScreenshotManager`) | macOS 내장 캡처 프레임워크. 메모리 내 캡처로 빠른 반복 비교 가능, 자기 앱 창 제외, 영역 크롭 지원 |
| 키 입력 전송 | CoreGraphics `CGEvent` | 시스템 수준 키보드 이벤트 전송 |
| 전역 단축키 | Carbon `RegisterEventHotKey` | 손쉬운 사용 권한 없이 동작하는 안정적인 전역 단축키 API |
| 이미지 처리 | CoreGraphics, ImageIO | 축소·그레이스케일 변환, PNG/JPEG 인코딩 |
| PDF 생성 | CoreGraphics PDF Context | 페이지 단위 스트리밍 기록, JPEG 원본 데이터 그대로 임베드 |
| 알림 | UserNotifications | 완료/일시정지 알림 |
| 외부 의존성 | 없음 | |
| LLM/네트워크 | 사용 안 함 | |

### 1.1 대안 검토
- `screencapture` CLI(⌘⇧3과 동일한 도구): 매 캡처마다 파일 생성·프로세스 실행이 필요해 0.15초 간격의 안정화 비교에 부적합하고, 자기 앱 창 제외가 불가능하다. 따라서 동일한 OS 캡처 기능을 프레임워크로 호출하는 ScreenCaptureKit을 사용한다.
- Electron/Python: 권한(TCC)·키 이벤트·메뉴바 연동이 번거롭고 앱 크기가 크다.

## 2. 프로젝트 구조 및 빌드

```
PageSnap/
├─ Package.swift                  # macOS 15+, 타깃 3개
├─ Sources/
│  ├─ PageSnapCore/               # 플랫폼 UI와 무관한 순수 로직 (단위 테스트 대상)
│  │  ├─ GrayFrame.swift          # 축소 그레이스케일 프레임 표현
│  │  ├─ FrameDiff.swift          # 프레임 간 차이 계산
│  │  ├─ StabilityDetector.swift  # 화면 안정화 판정
│  │  ├─ PageTurnPolicy.swift     # 저장 / 키 재전송 / 마지막 페이지 판단
│  │  ├─ CaptureStateMachine.swift# 세션 상태 전이
│  │  ├─ CaptureSettings.swift    # 설정 모델 (Codable)
│  │  └─ FileNaming.swift         # 프레임·PDF 파일 이름
│  └─ PageSnap/                   # 앱
│     ├─ PageSnapApp.swift        # @main, Window + MenuBarExtra, AppDelegate
│     ├─ AppModel.swift           # 전역 상태 (@Observable), 설정 저장
│     ├─ Services/
│     │  ├─ Permissions.swift
│     │  ├─ DisplayService.swift
│     │  ├─ ScreenCapturer.swift
│     │  ├─ KeySender.swift
│     │  ├─ HotKeyManager.swift
│     │  ├─ FrameStore.swift
│     │  ├─ PDFBuilder.swift
│     │  ├─ WindowTitleReader.swift # 대상 창 제목 → PDF 기본 파일 이름
│     │  └─ Notifier.swift
│     ├─ Session/CaptureSession.swift # 루프 + 포커스 감시(FocusMonitor 역할 포함)
│     ├─ Support/ImageUtils.swift
│     └─ Views/ (RootView, OnboardingView, SettingsView, RegionSelector, CountdownHUD, MenuBarViews, CompletionView, KeyRecorderButton)
├─ Tests/PageSnapCoreTests/
├─ Resources/Info.plist
├─ scripts/build_app.sh           # release 빌드 → PageSnap.app 조립 → 서명
└─ docs/ (PRD.md, TRD.md)
```

### 2.1 빌드 방식
- `swift build -c release`로 실행 파일을 만든 뒤 `scripts/build_app.sh`가 `PageSnap.app/Contents/{MacOS,Resources,Info.plist}`를 조립하고 `codesign`으로 서명한다.
- Xcode에서는 `Package.swift`를 열어 편집·디버그·테스트할 수 있다.
- 서명: 환경변수 `CODESIGN_IDENTITY`(예: Xcode에 등록된 "Apple Development: …")가 있으면 해당 인증서로 서명한다. 인증서가 같으면 재빌드해도 macOS 권한(TCC)이 유지된다. 없으면 ad-hoc 서명(`-`)을 하며, 이 경우 재빌드할 때마다 권한을 다시 허용해야 한다.
- App Sandbox 비활성(타 앱으로 키 이벤트를 보내려면 필요), Hardened Runtime 미적용(개인용).
- 번들 ID: `com.pagesnap.app`, `LSUIElement = NO`(Dock 아이콘 표시).

## 3. 권한 (TCC)

| 권한 | 용도 | 확인 API | 요청 |
|---|---|---|---|
| 화면 및 시스템 오디오 기록 | 화면 캡처 | `CGPreflightScreenCaptureAccess()` | `CGRequestScreenCaptureAccess()` + 시스템 설정 딥링크 |
| 손쉬운 사용 | `CGEvent` 키 전송 | `AXIsProcessTrusted()` | `AXIsProcessTrustedWithOptions(prompt: true)` + 딥링크 |
| 알림 | 완료/일시정지 알림 | `UNUserNotificationCenter` | 최초 실행 시 요청(선택) |

권한 화면은 1초 주기로 상태를 다시 확인해 허용 즉시 반영한다. 화면 기록 권한은 앱 재시작 후 적용될 수 있으므로 [앱 다시 시작] 버튼을 제공한다.

## 4. 핵심 컴포넌트 설계

### 4.1 DisplayService
- `SCShareableContent.current`로 디스플레이 목록을 얻고 `NSScreen`과 `CGDirectDisplayID`로 매칭해 이름(`localizedName`), 포인트 크기, `backingScaleFactor`를 얻는다.
- 디스플레이 식별은 재부팅에도 유지되는 `CGDisplayCreateUUIDFromDisplayID`의 UUID 문자열을 사용한다(크롭 영역 저장 키).

### 4.2 ScreenCapturer
```swift
func capture(display: SCDisplay, rect: CGRect?, scale: CGFloat, maxWidth: Int?) async throws -> CGImage
```
- `SCContentFilter(display:excludingApplications:[PageSnap 자신], exceptingWindows: [])`로 PageSnap의 HUD·메뉴가 캡처에 찍히지 않게 한다.
- `SCStreamConfiguration`: `sourceRect` = 크롭 영역(포인트, 디스플레이 기준 좌표), `width/height` = 영역 × scale(원본) 또는 `maxWidth` 기준 축소(비교용 저해상도), `showsCursor = false`, `capturesAudio = false`.
- 비교용 저해상도 캡처(폭 256px)와 저장용 원본 캡처를 구분해 호출한다.

### 4.3 KeySender
- 대상 키를 `CGKeyCode` + 수식키 플래그로 표현한다(→ 124, ↓ 125, Space 49, Page Down 121).
- `CGEvent(keyboardEventSource: CGEventSource(.hidSystemState), virtualKey:, keyDown: true/false)`를 `.cghidEventTap`으로 post. keyDown과 keyUp 사이 30ms 간격.
- 키 이벤트는 현재 최전면 앱에 전달되므로 FocusMonitor와 함께 동작한다.

### 4.4 HotKeyManager
- Carbon `RegisterEventHotKey`로 중지 단축키(기본 `⌃⌥⌘S`)를 등록한다. 캡처 세션 동안에만 등록하고 종료 시 해제한다.

### 4.5 FocusMonitor
- 카운트다운 종료 시점의 `NSWorkspace.shared.frontmostApplication`(PID)을 대상 앱으로 기록한다. 이때 최전면이 PageSnap 자신이면 시작을 취소한다.
- 매 키 전송 직전에 최전면 앱 PID를 비교하고, 다르면 세션을 `paused(.focusLost)`로 전환한다. 추가로 `didActivateApplicationNotification`을 구독해 즉시 감지한다.
- 재개 시 대상 앱을 `activate()`로 앞으로 가져오고 3초 카운트다운 후 다시 시작한다.

### 4.6 GrayFrame / FrameDiff (Core)
- `GrayFrame`: 폭 ≤ 256px로 축소한 8bit 그레이스케일 버퍼(`[UInt8]`, width, height). `CGContext`(DeviceGray)에 그려서 생성한다.
- `FrameDiff.score(a, b) -> Double`: 각 픽셀 절대 차이의 평균을 255로 나눈 값(0.0~1.0). 크기가 다르면 1.0.
- 보조 지표 `changedRatio`: 차이가 16 이상인 픽셀 비율. 커서 깜빡임·작은 애니메이션처럼 국소적인 변화를 페이지 변경과 구분하는 데 사용한다.
- 판정 기본값: `score < 0.005 && changedRatio < 0.002`이면 "동일".

### 4.7 StabilityDetector (Core)
```
입력: 연속 샘플 프레임
상태: previous, stableCount
규칙: diff(previous, current)가 "동일"이면 stableCount += 1, 아니면 0
      stableCount >= requiredStableSamples(기본 2) → 안정
```
- 샘플 간격 150ms. 최소 대기 시간 이전에는 판정하지 않는다. 최대 대기 시간을 넘으면 `timedOut`으로 반환하고 그 시점 화면을 캡처한다.

### 4.8 CaptureSession (오케스트레이션)
`@MainActor` 클래스, 내부 루프는 `Task`로 실행하며 중지/일시정지는 Task 취소 및 상태 플래그로 처리한다.

```
startCountdown(5s) → FocusMonitor.lockTarget()
loop:
  1. 안정화 대기 (첫 페이지 포함)
  2. 원본 캡처 → 비교용 GrayFrame 생성
  3. 직전 저장 페이지와 비교
     - 다름: FrameStore.save(n), count += 1, retry = 0
     - 동일 & retry < 2: retry += 1, 1초 추가 대기 후 키 재전송 → 1로
     - 동일 & retry == 2: finished(.lastPageDetected)
  4. count >= maxPages → finished(.limitReached)
  5. 포커스 확인 → 다르면 paused(.focusLost)
  6. KeySender.send(nextKey) → 1로
```

### 4.9 CaptureStateMachine (Core)
| 상태 | 이벤트 → 다음 상태 |
|---|---|
| `idle` | start → `countdown` |
| `countdown` | done → `capturing` / focusIsSelf, cancel → `idle` |
| `capturing` | focusLost, userPause → `paused` / lastPage, limit, userStop, error → `finished(reason)` |
| `paused` | resume → `countdown(3s)` / userStop → `finished(.userStopped)` |
| `finished` | createPDF → `exporting` / discard → `idle` |
| `exporting` | success → `idle`(알림) / failure → `finished`(오류 표시) |

순수 값 타입으로 구현해 단위 테스트한다.

### 4.10 FrameStore
- 경로: `~/Library/Caches/PageSnap/session-<yyyyMMdd-HHmmss>/`
- 파일: `0001.png`, `0002.png` … (무손실 중간 보관) + `session.json`(디스플레이 scale, 크롭 영역, 장수, 시작 시각)
- 앱 시작 시 남은 세션 폴더가 있으면 "이전 캡처 복구" 다이얼로그: [PDF 만들기] / [삭제].
- 저장 실패(디스크 부족 등) 시 세션을 `finished(.error)`로 전환한다.

### 4.11 PDFBuilder
```swift
func build(frames: [URL], output: URL, quality: PDFQuality, scale: CGFloat,
           progress: (Int, Int) -> Void) async throws
```
- `CGContext(url:mediaBox:auxiliaryInfo:)`로 PDF 컨텍스트를 열고, 페이지마다 `beginPDFPage` → 이미지 그리기 → `endPDFPage`. 각 페이지는 `autoreleasepool`로 감싸 메모리를 일정하게 유지한다.
- 페이지 크기(pt) = 픽셀 크기 / backingScale (Retina 2x 캡처 → 144dpi 상당, 화면에서 보던 크기와 동일).
- 화질
  - 높음/보통: PNG를 읽어 `CGImageDestination`(JPEG, quality 0.9/0.75)로 메모리 인코딩 → `CGImage(jpegDataProviderSource:)`로 그려 JPEG(DCT) 데이터가 재인코딩 없이 PDF에 임베드되게 한다.
  - 무손실: PNG 원본 `CGImage`를 그대로 그린다(Flate 압축).
- 메타데이터: Title(파일명), Creator("PageSnap").
- 앞/뒤 제외 장수는 `frames` 배열을 잘라 전달한다.
- 성공 시 세션 폴더 삭제, 실패 시 보존 후 오류 표시.
- 예상 용량(완료 화면): 첫 3장을 선택 화질로 인코딩한 평균 크기 × 장수.

### 4.12 RegionSelector
- 선택 디스플레이 프레임 크기의 테두리 없는 `NSPanel`(level `.screenSaver`, 반투명 검정 배경)을 띄운다.
- 드래그로 사각형 선택, 선택 영역은 투명하게 보이고 크기(px)를 표시한다. Enter/더블클릭 확정, Esc 취소.
- 결과는 디스플레이 기준 포인트 좌표로 저장한다(좌상단 원점, ScreenCaptureKit `sourceRect`와 동일).

### 4.13 CountdownHUD / 메뉴바
- HUD: 선택 디스플레이 중앙의 `NSPanel`(클릭 통과 `ignoresMouseEvents = true`, `nonactivatingPanel`)이라 사용자가 HUD 뒤의 브라우저를 그대로 클릭할 수 있다. ScreenCaptureKit 필터로 캡처에서 제외된다.
- 메뉴바: `MenuBarExtra`. 아이콘은 상태별(대기/캡처 중 ●/일시정지 ‖)로 바뀌고 장수를 함께 표시한다.

## 5. 설정 모델

```swift
struct CaptureSettings: Codable {
    var displayUUID: String?
    var regions: [String: CGRect]          // displayUUID → 크롭 영역(pt), 없으면 전체화면
    var nextKey: KeyCombo = .rightArrow
    var stopHotKey: KeyCombo = .init(keyCode: 1 /*S*/, modifiers: [.control, .option, .command])
    var countdownSeconds = 5
    var minWait = 0.3, maxWait = 5.0, sampleInterval = 0.15
    var requiredStableSamples = 2
    var endRetryCount = 2
    var maxPages = 2000
    var quality: PDFQuality = .high       // .high(0.9) / .medium(0.75) / .lossless
    var outputFolder: URL                 // 기본 ~/Documents/PageSnap
}
```
UserDefaults에 JSON으로 저장한다.

## 6. 성능·용량 추정
- 1페이지 소요 시간 ≈ 최소 대기 0.3s + 안정화 샘플 0.3s + 원본 캡처·저장 0.1~0.2s ≈ 약 0.8~1.0초 → 300쪽 약 5분.
- 임시 PNG: 2560×1600 영역 기준 장당 1~3MB → 300장 약 0.3~0.9GB(생성 후 삭제).
- 결과 PDF(JPEG 90%): 장당 약 300~700KB → 300장 약 100~200MB.

## 7. 테스트 계획
- 단위 테스트(`swift test`, PageSnapCore)
  - FrameDiff: 동일 프레임 = 0, 반전 프레임 ≈ 1, 국소 변화(커서 크기)는 "동일" 판정
  - StabilityDetector: 계속 변하다 멈추는 시퀀스 → 안정 판정 시점, 최대 대기 초과 → timedOut
  - CaptureStateMachine: 모든 전이 및 잘못된 이벤트 무시
  - CaptureSettings: 인코딩/디코딩 왕복
- 수동 E2E(사용자 Mac)
  - 짧은 웹 전자책 또는 Google Slides(10~20쪽)로 자동 넘김·자동 종료 확인
  - 중지 단축키, 포커스 이탈 일시정지·재개, 다중 모니터에서 보조 디스플레이 캡처
  - PDF 페이지 수, 화질별 용량, 임시 폴더 삭제 확인

## 8. 리스크 및 대응
| 리스크 | 대응 |
|---|---|
| 뷰어에 애니메이션 광고/깜빡이는 요소가 있어 안정화가 안 됨 | 최대 대기 후 캡처, `changedRatio`로 국소 변화 무시, 크롭으로 해당 요소 제외 |
| 마지막 페이지에서 "다음 권" 등 팝업이 떠 화면이 변함 | 팝업도 한 페이지로 캡처될 수 있음 → 완료 화면의 "뒤 N장 제외"로 처리 |
| 넘김 키가 무시되는 뷰어(포커스가 주소창 등) | 카운트다운 중 본문 영역 클릭을 안내 문구로 강조 |
| ad-hoc 서명 시 재빌드마다 권한 초기화 | README에 개발자 인증서 서명 방법 안내 |
| macOS 업데이트로 ScreenCaptureKit 동작 변경 | 캡처 모듈을 `ScreenCapturer` 하나로 격리 |

---

## 9. v2: Kindle 출력 설계

### 9.1 모듈
| 위치 | 파일 | 역할 |
|---|---|---|
| Core | `BookKind.swift` | `BookKind`, `OutputFormat`, `KindleProfile` 프리셋 |
| Core | `OCRModel.swift` | `OCRLine`(정규화 좌표, 좌상단 원점), `OCRPage`(이미지 픽셀 크기 포함) |
| Core | `TextReconstructor.swift` | OCR 줄 → 쪽별 제목·문단 (`PageAnalysis`) |
| Core | `BookDocument.swift` | 쪽 결과 + 이미지 쪽 지정 → 책 블록, 장 나누기 |
| Core | `EPUBBuilder.swift` | EPUB 3 파일 목록 (container, opf, nav, ncx, xhtml, css, 이미지, 표지) |
| Core | `ZipWriter.swift` | 무압축 ZIP + CRC-32, `mimetype` 첫 항목 |
| Core | `ContentBounds.swift` | 테두리 중앙값을 배경으로 보고 내용 영역 감지 |
| App | `Services/TextRecognizer.swift` | Vision `VNRecognizeTextRequest`, 동시 2쪽, 취소 지원 |
| App | `Services/KindleImageProcessor.swift` | 여백 제거 → 비율 맞춤 → `CIUnsharpMask` → 레벨(25→0, 235→255) → JPEG 0.8 |
| App | `Services/PDFBuilder.swift` | 원본 PDF / Kindle PDF(페이지 = 기기 픽셀 ÷ 300dpi, 가운데 배치) |
| App | `Services/EPUBExporter.swift` | 이미지 쪽·표지 처리 후 EPUB 저장 |
| App | `Services/PDFImporter.swift` | `CGPDFDocument` 렌더링. 쪽의 이미지 XObject `Width`로 원래 해상도 추정(없으면 2배, 최대 6000px) |
| App | `Session/OCRReview.swift` | 미리보기 상태(쪽 결과, 이미지 쪽, 제목·저자) |
| App | `Views/OCRPreviewView.swift` | 미리보기 시트 |

### 9.2 재구성 규칙 (`TextReconstructor`)
1. 같은 높이의 조각을 한 줄로 합치고 위→아래 정렬 (세로 중심 차이 < 줄 높이의 0.5배)
2. 위·아래 10% 영역에서 쪽 번호 패턴(`12`, `- 12 -`, `12 / 300`, `12쪽`, `p.12`) 또는 숫자·기호를 뺀 글자가 30% 이상 쪽에서 반복되는 줄을 지움
3. 책 전체 본문 줄 높이 중앙값(h)과 줄 사이 빈 공간 중앙값(g)을 구함
4. 높이 ≥ 1.35h, 40자 이하인 줄은 제목. 바로 앞의 짧은 단독 줄(12자 이하, 종결부호 없음, 예: "1장")은 제목에 합침
5. 새 문단 조건: 빈 공간 > g + 0.6h, 들여쓰기 > 0.7em(가로 단위로 환산), 또는 앞 줄이 오른쪽 12% 이상 짧고 종결부호로 끝남
6. 줄 합치기: 공백으로 연결, 영문 소문자 앞의 하이픈 줄바꿈은 하이픈 제거
7. 쪽 경계: 다음 쪽 첫 문단이 들여쓰기 없이 시작하고 앞 쪽 마지막 문단이 종결부호로 끝나지 않으면 이어 붙임
8. 이미지 권장: 글자 없음, 40자 미만, 평균 신뢰도 0.5 미만, 또는 줄 사이 빈 공간이 쪽 높이의 30% 초과(그림). 빈 공간 권고는 그 띠에 실제 잉크가 있을 때만 낸다. 그림 영역을 찾은 쪽은 글자 수 권고를 내지 않는다(10절)

### 9.3 상태 전이 변경
- `exporting(FinishReason)`: 내보내기·글자 인식 중. 성공·실패 모두 같은 `finished(reason)`로 복귀
- `close`: `finished → idle` (임시 캡처 삭제), `importPDF`: `idle → finished(.imported)`

### 9.4 EPUB 구성
`mimetype`(무압축, 첫 항목) · `META-INF/container.xml` · `OEBPS/content.opf`(EPUB 3, `dc:language ko`, `dcterms:modified`, `cover-image` + EPUB 2식 `meta name="cover"`) · `nav.xhtml` · `toc.ncx` · `cover.xhtml` · `chapter-NNN.xhtml`(제목마다, 제목이 없으면 30쪽 단위) · `style.css` · `images/page-NNNN.jpg` · `images/fig-NNNN-K.jpg`(그림 영역, 10절). 첫 블록이 표지 쪽 이미지면 본문에서는 빼고 표지로만 쓴다.

## 10. v3: 그림·표 영역 잘라 넣기 설계 (실험 기능, 기본 꺼짐)

### 10.1 모듈
| 위치 | 파일 | 역할 |
|---|---|---|
| Core | `FigureDetector.swift` | 회색 프레임 + 글자 줄 상자 → 그림 영역(`NormalizedRect`), 글자 상자 밖 잉크 비율, 빈 공간 판정용 옅은 잉크 영역 |
| Core | `FigureCaptions.swift` | 그림에 붙은 작은 글자로 영역 넓히기, 책 전체 줄 높이 |
| Core | `OCRModel.swift` | `OCRPage.figures`, `OCRPage.inkRegions` (없으면 `decodeIfPresent`로 빈 값) |
| Core | `TextReconstructor.swift` | `LineRole.figureText`, `PageBlockKind.figure`, `PageBlock.region`, `PageAnalysis.figures` |
| Core | `BookDocument.swift`, `EPUBBuilder.swift` | `BookBlockKind.figure`, `FigureKey`, `<div class="figure"><img/></div>` |
| App | `Services/TextRecognizer.swift` | 감지를 켰을 때만 모든 쪽 인식 뒤 `detectFigures`(1000px 폭 프레임, 책 전체 줄 높이) |
| App | `Services/EPUBExporter.swift`, `KindleImageProcessor.processFigure` | 원본에서 잘라 확대 없이 화면 크기까지만 줄이고 흑백·선명도 보정 |
| App | `Views/OCRPreviewView.swift` | 빨간 박스, 그림 조각과 태그, 쪽 목록 `▣N` |
| 도구 | `Tools/ocr-check` `--figures <폴더>` | 영역 표, 박스 이미지, 조각 저장 |

### 10.2 감지 (`FigureDetector`)
길이는 모두 책 전체 글자 상자 높이 중앙값(줄 높이) 배수다.
1. 배경 = 테두리 중앙값. 밝기 차 26 초과를 잉크로 본다.
2. 글자 줄 상자를 0.25줄 넓혀 지운다.
3. 남은 잉크를 셀 격자 연결 요소로 묶고(0.3줄 간격), 0.3줄보다 작은 잔여물은 버린다.
4. 2.0줄 안의 덩어리를 한 영역으로 합친다.
5. 짧은 변 2.0줄 미만, 긴 변 2.0줄 미만, 쪽 넓이 80% 초과 영역은 버린다. 둘레 0.4줄 여백.
6. 중심이 영역 안인 글자 줄은 그림 글자.

### 10.3 재구성
1. **캡션 넓히기**: 크기 = min(상자 높이, 상자 너비의 쪽 높이 환산) ÷ 줄 높이. 크기 ≤ 0.85이고 그림과 간격 ≤ 2.5줄(가로로 겹치면 세로 간격, 세로로 겹치면 가로 간격)인 줄을 가장 가까운 것부터 하나씩 넣고 넓어진 영역으로 다시 본다. 쪽 번호·머리글(`marginRole`)은 넣지 않고, 넣으면 크기 0.85 초과 줄이나 보호 줄의 중심이 새로 덮이는 흡수는 거절한다.
2. 그림 글자는 조각을 합치기 전에 갈라 `figureText`로 둔다. 본문 글자 수·책 전체 기준값에서 빠진다.
3. 그림 블록은 세로 위치대로 블록 사이에 넣는다. `gapBefore`는 사이에 낀 그림 높이를 뺀 값이다.
4. 그림이 낀 두 줄은 앞 줄이 꽉 차고(`rightGap < 0.04`) 문장이 안 끝났을 때만 같은 문단으로 잇는다. 그림 바로 뒤 블록에는 빈 줄 표시를 넣지 않는다.
5. 쪽 경계 잇기와 책 문단 잇기는 그림 블록을 건너뛰어 본다.
6. 그림을 찾은 쪽은 "글자 없음"·"40자 미만" 권고를 내지 않고, 본문이 하나도 없으면 신뢰도 권고도 건너뛴다.

