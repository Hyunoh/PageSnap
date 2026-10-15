import AppKit
import Observation
import OSLog
import PageSnapCore

private let logger = Logger(subsystem: "com.pagesnap.app", category: "CaptureSession")

/// 한 번의 캡처 작업: 카운트다운 → 자동 넘김·캡처 루프 → 완료.
///
/// 루프 (TRD 4.8):
/// 1. 화면 안정화 대기 → 2. 직전 저장 페이지와 비교
///    - 다름: 원본 해상도로 캡처·저장
///    - 같음: 키 재전송(최대 N회) 후에도 같으면 마지막 페이지로 판단하고 종료
/// 3. 포커스 확인 → 4. 넘김 키 전송 → 1로
@MainActor
@Observable
final class CaptureSession {
    // MARK: 관찰 대상 상태
    private(set) var machine = CaptureStateMachine()
    private(set) var savedCount = 0
    private(set) var startedAt: Date?
    private(set) var endedAt: Date?
    private(set) var targetAppName: String?
    private(set) var errorMessage: String?
    private(set) var suggestedTitle: String?
    private(set) var exportProgress: (done: Int, total: Int)?

    var state: CaptureState { machine.state }
    var frames: [URL] { store?.frames ?? [] }
    var pixelSize: CGSize {
        guard let m = store?.metadata else { return .zero }
        return CGSize(width: m.pixelWidth, height: m.pixelHeight)
    }

    // MARK: 구성
    @ObservationIgnored let settings: CaptureSettings
    @ObservationIgnored let display: DisplayInfo?
    @ObservationIgnored let region: CaptureRegion?
    @ObservationIgnored private(set) var store: FrameStore?

    /// 시작 카운트다운이 취소되었을 때 (안내 문구).
    @ObservationIgnored var onCancelledBeforeStart: ((String) -> Void)?
    /// 캡처가 끝났을 때 (완료 화면 표시).
    @ObservationIgnored var onFinished: (() -> Void)?

    // MARK: 내부 상태
    @ObservationIgnored private let hud = CountdownHUD()
    @ObservationIgnored private var capturer: ScreenCapturer?
    @ObservationIgnored private var targetApp: NSRunningApplication?
    @ObservationIgnored private var loopTask: Task<Void, Never>?
    @ObservationIgnored private var countdownTask: Task<Void, Never>?
    @ObservationIgnored private var activationObserver: NSObjectProtocol?
    @ObservationIgnored private var lastSavedFrame: GrayFrame?
    @ObservationIgnored private var retries = 0
    /// 일시정지 후 재개할 때 넘김 키부터 보낼지 여부 (캡처 직후 멈춘 경우 true).
    @ObservationIgnored private var resumeWithKey = false

    private static let compareWidth = 256

    init(settings: CaptureSettings, display: DisplayInfo, region: CaptureRegion?) {
        self.settings = settings
        self.display = display
        self.region = region
    }

    /// 이전 실행에서 남은 캡처를 완료 화면으로 불러온다.
    init(recovering store: FrameStore, settings: CaptureSettings) {
        self.settings = settings
        self.display = nil
        self.region = nil
        self.store = store
        self.savedCount = store.count
        self.suggestedTitle = store.metadata.suggestedTitle
        self.startedAt = store.metadata.createdAt
        machine.handle(.recover)
    }

    var scale: Double { store?.metadata.scale ?? Double(display?.scale ?? 2) }

    // MARK: - 시작 / 카운트다운

    func start() {
        guard machine.handle(.start) else { return }
        observeActivation()
        // 카운트다운 중에도 중지(시작 취소)할 수 있도록 바로 등록한다.
        let hotKeyOK = HotKeyManager.shared.register(settings.stopHotKey) { [weak self] in
            MainActor.assumeIsolated { self?.stop() }
        }
        if !hotKeyOK {
            logger.warning("stop hotkey registration failed")
        }
        runCountdown(seconds: settings.countdownSeconds, resuming: false)
    }

    private func runCountdown(seconds: Int, resuming: Bool) {
        countdownTask?.cancel()
        let screen = display.flatMap { DisplayService.screen(for: $0.displayID) } ?? NSScreen.main
        if let screen { hud.show(on: screen) }
        if resuming, let targetApp {
            targetApp.activate()
        }
        countdownTask = Task { [weak self] in
            guard let self else { return }
            var n = seconds
            while n > 0 {
                self.updateHUD(number: n, resuming: resuming)
                do { try await Task.sleep(for: .seconds(1)) } catch { return }
                n -= 1
            }
            self.hud.hide()
            if resuming {
                self.beginCapturing()
            } else {
                await self.lockTargetAndBegin()
            }
        }
    }

    private func updateHUD(number: Int, resuming: Bool) {
        hud.model.number = number
        if resuming {
            hud.model.message = "곧 캡처를 재개합니다"
            hud.model.detail = "중지: \(settings.stopHotKey.displayString)"
            return
        }
        hud.model.message = "브라우저의 책 본문을 클릭하세요"
        if let front = NSWorkspace.shared.frontmostApplication, front.processIdentifier != ProcessInfo.processInfo.processIdentifier {
            hud.model.detail = "✓ \(front.localizedName ?? "앱") 활성화됨 · 중지: \(settings.stopHotKey.displayString)"
        } else {
            hud.model.detail = "아직 브라우저가 활성화되지 않았습니다"
        }
    }

    private func lockTargetAndBegin() async {
        let myPID = ProcessInfo.processInfo.processIdentifier
        guard let front = NSWorkspace.shared.frontmostApplication, front.processIdentifier != myPID else {
            cancelBeforeStart("브라우저가 활성화되지 않아 시작을 취소했습니다. 카운트다운 중에 책 본문을 클릭해 주세요.")
            return
        }
        guard let display else { return }
        targetApp = front
        targetAppName = front.localizedName

        do {
            let sourceRect = region.map { CGRect(x: $0.x, y: $0.y, width: $0.width, height: $0.height) }
            let capturer = try await ScreenCapturer.make(display: display, sourceRect: sourceRect)
            self.capturer = capturer
            let px = capturer.fullPixelSize
            let title = FileNaming.suggestedTitle(fromWindowTitle: WindowTitleReader.frontWindowTitle(pid: front.processIdentifier))
            suggestedTitle = title
            store = try FrameStore(metadata: SessionMetadata(
                createdAt: Date(),
                displayName: display.name,
                scale: Double(display.scale),
                pixelWidth: Int(px.width),
                pixelHeight: Int(px.height),
                suggestedTitle: title
            ))
        } catch {
            cancelBeforeStart(error.localizedDescription)
            return
        }

        startedAt = Date()
        logger.info("capture started, target=\(front.localizedName ?? "?", privacy: .public)")
        beginCapturing()
    }

    private func cancelBeforeStart(_ message: String) {
        countdownTask?.cancel()
        countdownTask = nil
        hud.hide()
        HotKeyManager.shared.unregister()
        removeActivationObserver()
        machine.handle(.countdownCancelled)
        store?.deleteAll()
        store = nil
        onCancelledBeforeStart?(message)
    }

    private func beginCapturing() {
        guard machine.handle(.countdownDone) else { return }
        // 카운트다운 중 다른 앱으로 바뀌었으면 바로 일시정지
        if let target = targetApp, NSWorkspace.shared.frontmostApplication?.processIdentifier != target.processIdentifier {
            pause(.focusLost)
            return
        }
        loopTask = Task { [weak self] in
            await self?.runLoop()
        }
    }

    // MARK: - 캡처 루프

    private func runLoop() async {
        let policy = PageTurnPolicy(maxRetries: settings.endRetryCount)
        do {
            if resumeWithKey {
                resumeWithKey = false
                try turnPage()
            }
            // 첫 페이지는 넘김 직후가 아니므로 최소 대기 없이 바로 안정화만 확인한다.
            var afterTurn = savedCount > 0
            while true {
                try Task.checkCancellation()
                let frame = try await waitForStableFrame(afterTurn: afterTurn)
                let same = lastSavedFrame.map { settings.comparator.isSame($0, frame) } ?? false

                switch policy.decide(sameAsLastSaved: same, retriesSoFar: retries) {
                case .retry(let attempt):
                    retries = attempt
                    logger.info("screen unchanged, retry \(attempt)")
                    try await Task.sleep(for: .seconds(settings.retryDelay))
                    guard focusIsOnTarget() else { pause(.focusLost); return }
                    try turnPage()
                    afterTurn = true
                    continue
                case .finish:
                    logger.info("last page detected")
                    finish(.lastPageDetected)
                    return
                case .save:
                    break
                }

                guard let capturer, let store else { return }
                let image = try await capturer.capture()
                try Task.checkCancellation()
                _ = try await store.save(image)
                lastSavedFrame = frame
                savedCount = store.count
                retries = 0

                if savedCount >= settings.maxPages {
                    finish(.limitReached)
                    return
                }
                guard focusIsOnTarget() else {
                    resumeWithKey = true
                    pause(.focusLost)
                    return
                }
                try turnPage()
                afterTurn = true
            }
        } catch is CancellationError {
            // 일시정지·중지로 취소됨
        } catch {
            logger.error("capture failed: \(error.localizedDescription, privacy: .public)")
            errorMessage = error.localizedDescription
            finish(.error)
        }
    }

    /// 넘김 키를 보낸다. 대상 앱이 최전면이 아니면 보내지 않는다.
    private func turnPage() throws {
        // 일시정지·중지된 뒤에는 키를 보내지 않는다. 재개할 때 넘김부터 다시 한다.
        guard machine.state == .capturing, !Task.isCancelled else {
            resumeWithKey = true
            throw CancellationError()
        }
        guard focusIsOnTarget() else {
            resumeWithKey = true
            pause(.focusLost)
            throw CancellationError()
        }
        KeySender.send(settings.nextKey)
    }

    /// 화면이 멈출 때까지 저해상도로 샘플링하고, 안정된 프레임을 돌려준다.
    private func waitForStableFrame(afterTurn: Bool) async throws -> GrayFrame {
        guard let capturer else { throw CancellationError() }
        if afterTurn {
            try await Task.sleep(for: .seconds(settings.minWait))
        }
        var detector = StabilityDetector(requiredStableSamples: settings.requiredStableSamples, comparator: settings.comparator)
        let deadline = ContinuousClock.now + .seconds(settings.maxWait)
        while true {
            try Task.checkCancellation()
            let image = try await capturer.capture(maxWidth: Self.compareWidth)
            guard let frame = GrayFrame(cgImage: image, maxWidth: Self.compareWidth) else { throw CancellationError() }
            if detector.feed(frame) { return frame }
            if ContinuousClock.now >= deadline {
                logger.info("stability timeout, capturing as is")
                return frame
            }
            try await Task.sleep(for: .seconds(settings.sampleInterval))
        }
    }

    private func focusIsOnTarget() -> Bool {
        guard let targetApp else { return false }
        return NSWorkspace.shared.frontmostApplication?.processIdentifier == targetApp.processIdentifier
    }

    // MARK: - 포커스 감시

    private func observeActivation() {
        removeActivationObserver()
        activationObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            let pid = app?.processIdentifier
            MainActor.assumeIsolated {
                self?.handleActivation(pid: pid)
            }
        }
    }

    private func handleActivation(pid: pid_t?) {
        switch machine.state {
        case .countdown(resuming: false):
            updateHUD(number: hud.model.number, resuming: false)
        case .capturing:
            if let target = targetApp, pid != target.processIdentifier {
                logger.info("focus lost")
                pause(.focusLost)
            }
        default:
            break
        }
    }

    private func removeActivationObserver() {
        if let activationObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(activationObserver)
        }
        activationObserver = nil
    }

    // MARK: - 일시정지 / 재개 / 중지

    func pause(_ reason: PauseReason = .user) {
        let event: CaptureEvent = reason == .focusLost ? .focusLost : .userPause
        guard machine.handle(event) else { return }
        loopTask?.cancel()
        loopTask = nil
        // 루프가 저장 직후 멈췄다면 resumeWithKey가 이미 설정되어 있다.
        let body = reason == .focusLost
            ? "다른 앱이 활성화되어 일시정지했습니다. 메뉴바의 PageSnap에서 재개할 수 있습니다."
            : "메뉴바의 PageSnap에서 재개하거나 완료할 수 있습니다."
        Notifier.shared.post(title: "캡처 일시정지됨 · \(savedCount)장", body: body)
    }

    func resume() {
        guard machine.handle(.resume) else { return }
        runCountdown(seconds: settings.resumeCountdownSeconds, resuming: true)
    }

    /// 중지 단축키·메뉴. 지금까지 캡처한 내용으로 완료 화면을 연다.
    func stop() {
        switch machine.state {
        case .countdown(resuming: false):
            countdownTask?.cancel()
            cancelBeforeStart("캡처 시작을 취소했습니다.")
        case .capturing, .paused, .countdown(resuming: true):
            finish(.userStopped)
        default:
            break
        }
    }

    private func finish(_ reason: FinishReason) {
        let event: CaptureEvent
        switch reason {
        case .lastPageDetected: event = .lastPageDetected
        case .limitReached: event = .limitReached
        case .error: event = .failure
        default: event = .userStop
        }
        // 일시정지/재개 카운트다운 상태에서도 중지할 수 있게 한다.
        if !machine.handle(event) {
            guard machine.handle(.userStop) else { return }
        }
        loopTask?.cancel()
        loopTask = nil
        countdownTask?.cancel()
        countdownTask = nil
        hud.hide()
        HotKeyManager.shared.unregister()
        removeActivationObserver()
        endedAt = Date()
        logger.info("capture finished: \(reason.rawValue, privacy: .public), pages=\(self.savedCount)")
        onFinished?()
    }

    // MARK: - 완료 후

    /// PDF를 만들고 성공하면 임시 캡처를 삭제한다. 저장된 파일 URL을 돌려준다.
    func exportPDF(fileName: String, folder: URL, quality: PDFQuality, excludeFront: Int, excludeBack: Int) async throws -> URL {
        guard let store else { throw PDFBuildError.noPages }
        let all = store.frames
        let lower = min(max(excludeFront, 0), all.count)
        let upper = max(lower, all.count - max(excludeBack, 0))
        let pages = Array(all[lower..<upper])
        guard !pages.isEmpty else { throw PDFBuildError.noPages }
        guard machine.handle(.createPDF) else { throw PDFBuildError.noPages }

        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let base = FileNaming.sanitize(fileName).isEmpty ? "PageSnap" : FileNaming.sanitize(fileName)
            let name = FileNaming.uniqueName(base: base, ext: "pdf") { candidate in
                FileManager.default.fileExists(atPath: folder.appendingPathComponent(candidate).path)
            }
            let output = folder.appendingPathComponent(name)
            exportProgress = (0, pages.count)
            try await PDFBuilder.build(
                frames: pages,
                output: output,
                quality: quality,
                scale: store.metadata.scale,
                title: base
            ) { done, total in
                Task { @MainActor [weak self] in self?.exportProgress = (done, total) }
            }
            machine.handle(.exportSucceeded)
            store.deleteAll()
            self.store = nil
            exportProgress = nil
            return output
        } catch {
            machine.handle(.exportFailed)
            exportProgress = nil
            errorMessage = error.localizedDescription
            throw error
        }
    }

    func discard() {
        guard machine.handle(.discard) else { return }
        store?.deleteAll()
        store = nil
    }

    /// 앱 종료 시 정리 (캡처 파일은 복구할 수 있도록 남겨 둔다).
    func tearDown() {
        loopTask?.cancel()
        countdownTask?.cancel()
        hud.hide()
        HotKeyManager.shared.unregister()
        removeActivationObserver()
    }
}
