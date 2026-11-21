import AppKit
import ApplicationServices
import Observation
import os
import PageSnapCore
import SwiftUI
import UniformTypeIdentifiers

/// 미리보기 시트 열기·닫기 기록. 확인: log show --predicate 'subsystem == "com.pagesnap.app" && category == "Preview"' --last 1d
private let previewLog = Logger(subsystem: "com.pagesnap.app", category: "Preview")

/// 메인 창에 표시할 화면.
enum MainScreen {
    case onboarding
    case settings
    case completion
}

/// 메인 창 상단 안내 문구.
struct Toast: Equatable {
    enum Style { case info, success, warning }
    var message: String
    var style: Style
    var revealURL: URL?
    /// [Send to Kindle 열기] 버튼 표시
    var sendToKindle = false
}

@MainActor
@Observable
final class AppModel {
    var settings: CaptureSettings {
        didSet { SettingsStore.save(settings) }
    }
    let permissions = Permissions()
    private(set) var displays: [DisplayInfo] = []
    private(set) var session: CaptureSession?
    var toast: Toast?
    /// 권한이 모두 허용된 뒤 사용자가 [계속]을 눌렀는지.
    var onboardingDone: Bool
    private(set) var displayPreview: CGImage?
    /// 글자 인식 결과 (미리보기·EPUB 생성용)
    private(set) var ocrReview: OCRReview?
    /// 미리보기 시트를 띄울지. 닫을 때는 `closeOCRPreview(reason:)`를 쓴다 (값만 바꾸면 시트가 남는 경우가 있었다).
    var showOCRPreview = false {
        didSet {
            if oldValue != showOCRPreview {
                previewLog.notice("showOCRPreview \(oldValue) → \(self.showOCRPreview), 붙은 시트=\(self.mainWindow?.attachedSheet != nil)")
            }
        }
    }
    /// 지금 떠 있는 미리보기 시트 창 (OCRPreviewView가 알려 준다)
    @ObservationIgnored weak var previewWindow: NSWindow?
    /// 미리보기 시트를 단 화면(CompletionView)을 다시 그리게 할 때 올린다. 값과 실제 시트가 어긋났을 때 쓴다.
    private(set) var previewRefresh = 0
    /// 기존 PDF 가져오기 진행률
    private(set) var importProgress: (done: Int, total: Int)?

    @ObservationIgnored weak var mainWindow: NSWindow? {
        didSet { refreshWindowFront() }
    }
    @ObservationIgnored var openMainWindowAction: (() -> Void)?
    @ObservationIgnored private let regionSelector = RegionSelector()
    @ObservationIgnored private let regionOutline = RegionOutline()
    /// 영역 지정 오버레이가 떠 있는 동안에는 테두리를 숨긴다.
    private var isSelectingRegion = false
    @ObservationIgnored private var screenObserver: NSObjectProtocol?
    /// PageSnap 창이 앞에 보이는 중인지 (앱 활성 + 창 보임 + 최소화 아님)
    private var isMainWindowFront = false
    @ObservationIgnored private var windowObservers: [NSObjectProtocol] = []
    @ObservationIgnored private var didCheckRecovery = false
    private var workTask: Task<Void, Never>?

    init() {
        settings = SettingsStore.load()
        onboardingDone = Permissions.initiallyGranted
        refreshDisplays()
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshDisplays() }
        }
        observeWindowState()
        trackRegionOutline()
    }

    // MARK: - 캡처 영역 테두리

    /// 앱 활성화·창 최소화 등이 바뀔 때 창 표시 상태를 다시 계산한다.
    private func observeWindowState() {
        let names: [Notification.Name] = [
            NSApplication.didBecomeActiveNotification,
            NSApplication.didResignActiveNotification,
            NSApplication.didHideNotification,
            NSApplication.didUnhideNotification,
            NSWindow.didMiniaturizeNotification,
            NSWindow.didDeminiaturizeNotification,
            NSWindow.didBecomeKeyNotification,
            NSWindow.willCloseNotification,
            NSWindow.didChangeOcclusionStateNotification
        ]
        windowObservers = names.map { name in
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                // 창 닫힘 알림은 닫히기 전에 오므로 다음 차례에 확인한다
                Task { @MainActor in self?.refreshWindowFront() }
            }
        }
    }

    private func refreshWindowFront() {
        let front: Bool
        if let window = mainWindow {
            front = NSApp.isActive && window.isVisible && !window.isMiniaturized
        } else {
            front = false
        }
        if front != isMainWindowFront { isMainWindowFront = front }
    }

    /// 테두리를 그릴 영역 (없으면 숨김).
    private var outlineTarget: (displayID: CGDirectDisplayID, rect: CGRect)? {
        guard !isSelectingRegion, let region = selectedRegion, let display = selectedDisplay else { return nil }
        // PageSnap 창이 앞에 있고 설정 화면을 보는 동안에만 표시한다.
        // 앱을 최소화하거나 다른 앱을 쓰는 동안, 캡처 중에는 숨긴다.
        guard screen == .settings, isMainWindowFront else { return nil }
        return (display.displayID, CGRect(x: region.x, y: region.y, width: region.width, height: region.height))
    }

    /// 관련 상태(영역, 디스플레이, 화면, 캡처 상태)가 바뀔 때마다 테두리를 갱신한다.
    private func trackRegionOutline() {
        let target = withObservationTracking {
            outlineTarget
        } onChange: { [weak self] in
            Task { @MainActor in self?.trackRegionOutline() }
        }
        if let target, let screen = DisplayService.screen(for: target.displayID) {
            regionOutline.show(region: target.rect, on: screen)
        } else {
            regionOutline.hide()
        }
    }

    // MARK: - 화면 상태

    var screen: MainScreen {
        if let session {
            switch session.state {
            case .finished, .exporting: return .completion
            default: break
            }
        }
        if !onboardingDone || !permissions.allGranted { return .onboarding }
        return .settings
    }

    var isCapturing: Bool { session?.machine.isRunning ?? false }

    // MARK: - 디스플레이 / 영역

    func refreshDisplays() {
        displays = DisplayService.displays()
        if selectedDisplay == nil, let main = displays.first(where: \.isMain) ?? displays.first {
            settings.displayUUID = main.uuid
        }
    }

    var selectedDisplay: DisplayInfo? {
        displays.first { $0.uuid == settings.displayUUID }
    }

    var selectedRegion: CaptureRegion? {
        guard let uuid = settings.displayUUID else { return nil }
        return settings.regions[uuid]
    }

    func selectDisplay(uuid: String) {
        settings.displayUUID = uuid
        refreshPreview()
    }

    func refreshPreview() {
        guard permissions.screenRecording, let display = selectedDisplay else {
            displayPreview = nil
            return
        }
        Task {
            let image = await ScreenCapturer.preview(display: display)
            self.displayPreview = image
        }
    }

    func beginRegionSelection() {
        let screens = displays.compactMap { DisplayService.screen(for: $0.displayID) }
        guard !screens.isEmpty else {
            showToast("디스플레이를 찾을 수 없습니다.", .warning)
            return
        }
        hideMainWindow()
        isSelectingRegion = true
        // 모든 디스플레이에 오버레이를 띄우고, 지금 선택된 디스플레이에 지난번 박스를 놓는다
        let current = selectedDisplay
        let currentScreen = current.flatMap { DisplayService.screen(for: $0.displayID) }
        let initial = current.flatMap { display in
            currentScreen.flatMap { screen in
                CaptureRegion.initialSelection(current: selectedRegion, last: settings.lastRegions,
                                               displayUUID: display.uuid, displaySize: screen.frame.size)
            }
        }
        regionSelector.begin(screens: screens, initialScreen: currentScreen, initial: initial) { [weak self] result in
            guard let self else { return }
            self.isSelectingRegion = false
            // 박스를 다른 디스플레이로 옮겼으면 그 디스플레이를 캡처 대상으로 바꾼다
            if let result, let id = DisplayService.displayID(of: result.screen),
               let display = self.displays.first(where: { $0.displayID == id }) {
                self.settings.displayUUID = display.uuid
                self.settings.regions[display.uuid] = result.region
                self.settings.lastRegions[display.uuid] = result.region
            }
            self.showMainWindow()
            self.refreshPreview()
        }
    }

    func useFullScreen() {
        guard let uuid = settings.displayUUID else { return }
        settings.regions[uuid] = nil
    }

    var outputFolder: URL {
        if let path = settings.outputFolderPath {
            return URL(fileURLWithPath: path, isDirectory: true)
        }
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return docs.appendingPathComponent("PageSnap", isDirectory: true)
    }

    func chooseOutputFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "선택"
        panel.directoryURL = outputFolder
        if panel.runModal() == .OK, let url = panel.url {
            settings.outputFolderPath = url.path
        }
    }

    // MARK: - 캡처

    func startCapture() {
        guard !isCapturing else { return }
        guard permissions.allGranted else {
            showToast("화면 기록과 손쉬운 사용 권한을 먼저 허용해 주세요.", .warning)
            return
        }
        guard let display = selectedDisplay else {
            showToast("캡처할 디스플레이를 선택해 주세요.", .warning)
            return
        }
        var s = settings
        s.clamp()
        let session = CaptureSession(settings: s, display: display, region: selectedRegion)
        attach(session)
        self.session = session
        toast = nil
        hideMainWindow()
        session.start()
    }

    private func attach(_ session: CaptureSession) {
        session.onCancelledBeforeStart = { [weak self] message in
            guard let self else { return }
            self.session = nil
            self.showMainWindow()
            self.showToast(message, .warning)
        }
        session.onFinished = { [weak self] in
            guard let self, let session = self.session else { return }
            if session.savedCount == 0 {
                session.discard()
                self.session = nil
                self.showMainWindow()
                let reason = session.errorMessage.map { "캡처하지 못했습니다: \($0)" } ?? "캡처된 페이지가 없습니다."
                self.showToast(reason, .warning)
                return
            }
            self.showMainWindow()
            Notifier.shared.post(title: "캡처 완료 · \(session.savedCount)장", body: "PageSnap에서 저장할 형식을 고르세요.")
        }
    }

    func pauseCapture() { session?.pause(.user) }
    func resumeCapture() { session?.resume() }
    func stopCapture() { session?.stop() }

    // MARK: - 내보내기

    var isWorking: Bool { workTask != nil }

    /// 완료 화면의 [생성] 버튼. 텍스트 EPUB은 먼저 글자를 인식하고 미리보기를 연다.
    func export(format: OutputFormat, fileName: String, quality: PDFQuality, excludeFront: Int, excludeBack: Int) {
        guard let session, workTask == nil else { return }
        if format == .textEPUB {
            startOCR(fileName: fileName, excludeFront: excludeFront, excludeBack: excludeBack)
            return
        }
        settings.quality = quality
        let profile = settings.kindleProfile
        let folder = outputFolder
        workTask = Task {
            defer { self.workTask = nil }
            do {
                let file = try await session.exportPDF(format: format, fileName: fileName, folder: folder, quality: quality,
                                                       profile: profile, excludeFront: excludeFront, excludeBack: excludeBack)
                exportSucceeded(file)
            } catch is CancellationError {
                showToast("만들기를 취소했습니다.", .info)
            } catch {
                showToast("\(format.label)을 만들지 못했습니다: \(error.localizedDescription)", .warning)
            }
        }
    }

    /// 글자 인식 → 재구성 → 미리보기. 같은 범위로 이미 인식했으면 결과를 다시 보여 준다.
    func startOCR(fileName: String, excludeFront: Int, excludeBack: Int) {
        guard let session, workTask == nil else { return }
        if let review = ocrReview, review.excludeFront == excludeFront, review.excludeBack == excludeBack {
            previewLog.notice("미리보기 다시 열기 (같은 범위)")
            showOCRPreview = true
            return
        }
        workTask = Task {
            defer { self.workTask = nil }
            do {
                let ocr = try await session.recognizeText(excludeFront: excludeFront, excludeBack: excludeBack)
                let analyses = TextReconstructor().analyze(ocr)
                var frames: [Int: URL] = [:]
                for item in session.includedFrames(excludeFront: excludeFront, excludeBack: excludeBack) {
                    frames[item.index] = item.url
                }
                ocrReview = OCRReview(pages: analyses, frames: frames, title: fileName,
                                      excludeFront: excludeFront, excludeBack: excludeBack)
                showOCRPreview = true
            } catch is CancellationError {
                showToast("글자 인식을 취소했습니다.", .info)
            } catch {
                showToast("글자 인식에 실패했습니다: \(error.localizedDescription)", .warning)
            }
        }
    }

    /// 미리보기 시트를 닫는다.
    /// 2026-11-20 사례: EPUB을 만든 뒤 `showOCRPreview`는 false가 됐는데 시트가 메인 창에 붙은 채 남았다.
    /// 그 뒤로는 [닫기]·Esc가 false를 다시 false로 바꿀 뿐이라 아무 일도 일어나지 않고, 앱 종료도 거부됐다(-128).
    /// 시험 앱 실험(값 false + 시트 붙음을 일부러 만듦): 같은 false 다시 넣기·AppKit endSheet·orderOut은 모두 효과 없고,
    /// SwiftUI가 시트 줄을 다시 그리게 하거나(같은 false를 다시 읽음) 열었다 닫으면 내려갔다.
    /// 그래서 값을 바꾼 뒤 미리보기 시트가 아직 붙어 있으면 ① 다시 그리기 ② 열었다 닫기 순으로 내린다.
    func closeOCRPreview(reason: String) {
        previewLog.notice("미리보기 닫기 요청: \(reason), 지금 값=\(self.showOCRPreview)")
        showOCRPreview = false
        Task { @MainActor [weak self] in
            for attempt in 1...3 {
                // SwiftUI 시트 닫기 애니메이션(약 0.3초)이 끝난 뒤 확인한다
                try? await Task.sleep(for: .milliseconds(800))
                guard let self, !self.showOCRPreview,
                      let main = self.mainWindow, let sheet = main.attachedSheet else { return }
                // 미리보기 시트일 때만 손댄다 (다른 시트는 건드리지 않는다)
                guard let preview = self.previewWindow, sheet === preview else {
                    previewLog.notice("닫기 뒤 남은 시트가 미리보기 시트가 아님 — 그대로 둠")
                    return
                }
                let detail = "보임=\(sheet.isVisible) 앱 활성=\(NSApp.isActive) 시트=\(NSStringFromRect(sheet.frame)) 메인=\(NSStringFromRect(main.frame))"
                switch attempt {
                case 1:
                    previewLog.error("미리보기 시트가 닫히지 않고 남음 (\(reason)) — 다시 그려 내림. \(detail)")
                    previewRefresh += 1
                case 2:
                    previewLog.error("다시 그려도 남음 (\(reason)) — 열었다 닫아 내림. \(detail)")
                    showOCRPreview = true
                    try? await Task.sleep(for: .milliseconds(300))
                    showOCRPreview = false
                default:
                    previewLog.fault("미리보기 시트를 내리지 못함 (\(reason)). \(detail)")
                }
            }
        }
    }

    func cancelWork() {
        workTask?.cancel()
    }

    /// 미리보기의 [EPUB 생성].
    func buildEPUB() {
        guard let session, let review = ocrReview, workTask == nil else { return }
        let document = review.document
        let profile = settings.kindleProfile
        let folder = outputFolder
        workTask = Task {
            defer { self.workTask = nil }
            do {
                let file = try await session.exportEPUB(document: document, coverPage: review.coverPage, profile: profile,
                                                        fileName: review.title, folder: folder)
                closeOCRPreview(reason: "EPUB 생성 완료")
                exportSucceeded(file)
            } catch is CancellationError {
                showToast("EPUB 만들기를 취소했습니다.", .info)
            } catch {
                showToast("EPUB을 만들지 못했습니다: \(error.localizedDescription)", .warning)
            }
        }
    }

    private func exportSucceeded(_ file: ExportedFile) {
        var message = "\(file.format.label) 저장 완료: \(file.url.lastPathComponent) (\(file.sizeText))"
        if file.format == .textEPUB {
            message += file.size > 50 * 1024 * 1024
                ? " · 50MB를 넘어 이메일로는 보낼 수 없습니다. Send to Kindle 앱이나 웹을 쓰세요."
                : " · Send to Kindle로 보내세요."
        }
        toast = Toast(message: message, style: .success, revealURL: file.url, sendToKindle: file.format != .originalPDF)
        Notifier.shared.post(title: "\(file.format.label) 저장 완료", body: "\(file.url.lastPathComponent) · \(file.sizeText)", reveal: file.url)
    }

    /// 완료 화면의 [완료]: 임시 캡처를 지우고 메인 화면으로 돌아간다.
    func finishSession() {
        guard let session, workTask == nil else { return }
        let names = session.exportedFiles.map { $0.url.lastPathComponent }
        session.close()
        self.session = nil
        ocrReview = nil
        closeOCRPreview(reason: "완료")
        toast = names.isEmpty ? nil : Toast(message: "저장한 파일: " + names.joined(separator: ", "), style: .success,
                                            revealURL: session.exportedFiles.last?.url)
    }

    func discardCapture() {
        guard workTask == nil else { return }
        session?.discard()
        session = nil
        ocrReview = nil
        closeOCRPreview(reason: "폐기")
        showToast("캡처를 폐기했습니다.", .info)
    }

    func openSendToKindle() {
        if let url = URL(string: "https://www.amazon.com/sendtokindle") {
            NSWorkspace.shared.open(url)
        }
    }

    // MARK: - 기존 PDF 가져오기

    func chooseAndImportPDF() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.pdf]
        panel.allowsMultipleSelection = false
        panel.directoryURL = outputFolder
        panel.prompt = "가져오기"
        panel.message = "Kindle용으로 다시 만들 PDF를 고르세요."
        if panel.runModal() == .OK, let url = panel.url {
            importPDF(url)
        }
    }

    func importPDF(_ url: URL) {
        guard session == nil, workTask == nil else {
            showToast("진행 중인 캡처를 먼저 완료하거나 폐기해 주세요.", .warning)
            return
        }
        let settings = self.settings
        workTask = Task {
            defer {
                self.workTask = nil
                self.importProgress = nil
            }
            var store: FrameStore?
            do {
                let title = url.deletingPathExtension().lastPathComponent
                let newStore = try FrameStore(metadata: SessionMetadata(
                    createdAt: Date(), displayName: url.lastPathComponent, scale: 2,
                    pixelWidth: 0, pixelHeight: 0, suggestedTitle: FileNaming.sanitize(title)
                ))
                store = newStore
                importProgress = (0, PDFImporter.pageCount(of: url) ?? 0)
                let result = try await PDFImporter.renderPages(from: url, into: newStore.directory) { done, total in
                    Task { @MainActor [weak self] in self?.importProgress = (done, total) }
                }
                newStore.reloadFromDisk()
                newStore.updateMetadata {
                    $0.scale = result.scale
                    $0.pixelWidth = result.pixelWidth
                    $0.pixelHeight = result.pixelHeight
                }
                guard newStore.count > 0 else { throw PDFImportError.empty }
                let session = CaptureSession(adopting: newStore, settings: settings, reason: .imported)
                attach(session)
                self.session = session
                toast = nil
            } catch is CancellationError {
                store?.deleteAll()
            } catch {
                store?.deleteAll()
                showToast("PDF를 가져오지 못했습니다: \(error.localizedDescription)", .warning)
            }
        }
    }

    // MARK: - 이전 세션 복구

    func checkForLeftoverSessions() {
        guard !didCheckRecovery, session == nil else { return }
        didCheckRecovery = true
        let leftovers = FrameStore.leftoverSessions()
        guard let latest = leftovers.last else { return }

        let alert = NSAlert()
        alert.messageText = "이전에 캡처한 \(latest.count)장이 남아 있습니다"
        alert.informativeText = "앱이 예기치 않게 종료되어 저장하지 못한 캡처입니다. 완료 화면에서 EPUB이나 PDF로 만들거나 삭제할 수 있습니다."
            + (leftovers.count > 1 ? "\n(더 오래된 캡처 \(leftovers.count - 1)건은 삭제됩니다.)" : "")
        alert.addButton(withTitle: "열기")
        alert.addButton(withTitle: "삭제")
        alert.addButton(withTitle: "나중에")
        let response = alert.runModal()

        switch response {
        case .alertFirstButtonReturn:
            leftovers.dropLast().forEach { $0.deleteAll() }
            let session = CaptureSession(adopting: latest, settings: settings)
            attach(session)
            self.session = session
        case .alertSecondButtonReturn:
            leftovers.forEach { $0.deleteAll() }
        default:
            break
        }
    }

    // MARK: - 창 / 안내

    func showToast(_ message: String, _ style: Toast.Style) {
        toast = Toast(message: message, style: style)
    }

    func hideMainWindow() {
        mainWindow?.orderOut(nil)
        refreshWindowFront()
    }

    func showMainWindow() {
        NSApp.activate()
        if let mainWindow {
            mainWindow.makeKeyAndOrderFront(nil)
            refreshWindowFront()
        } else {
            openMainWindowAction?()
        }
    }

    func revealInFinder(_ url: URL) {
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    func applicationWillTerminate() {
        regionOutline.hide()
        workTask?.cancel()
        session?.tearDown()
    }
}

/// 설정 저장 (UserDefaults, JSON).
enum SettingsStore {
    private static let key = "captureSettings.v1"

    static func load() -> CaptureSettings {
        guard let data = UserDefaults.standard.data(forKey: key),
              let settings = try? JSONDecoder().decode(CaptureSettings.self, from: data) else {
            return CaptureSettings()
        }
        return settings
    }

    static func save(_ settings: CaptureSettings) {
        if let data = try? JSONEncoder().encode(settings) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }
}

extension Permissions {
    static var initiallyGranted: Bool {
        CGPreflightScreenCaptureAccess() && AXIsProcessTrusted()
    }
}
