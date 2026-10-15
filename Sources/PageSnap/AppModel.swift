import AppKit
import ApplicationServices
import Observation
import PageSnapCore
import SwiftUI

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

    @ObservationIgnored weak var mainWindow: NSWindow?
    @ObservationIgnored var openMainWindowAction: (() -> Void)?
    @ObservationIgnored private let regionSelector = RegionSelector()
    @ObservationIgnored private var screenObserver: NSObjectProtocol?
    @ObservationIgnored private var didCheckRecovery = false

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
        guard let display = selectedDisplay, let screen = DisplayService.screen(for: display.displayID) else {
            showToast("선택한 디스플레이를 찾을 수 없습니다.", .warning)
            return
        }
        hideMainWindow()
        regionSelector.begin(on: screen, scale: display.scale, initial: selectedRegion) { [weak self] region in
            guard let self else { return }
            if let region {
                self.settings.regions[display.uuid] = region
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
            Notifier.shared.post(title: "캡처 완료 · \(session.savedCount)장", body: "PageSnap에서 PDF를 생성하세요.")
        }
    }

    func pauseCapture() { session?.pause(.user) }
    func resumeCapture() { session?.resume() }
    func stopCapture() { session?.stop() }

    func exportPDF(fileName: String, quality: PDFQuality, excludeFront: Int, excludeBack: Int) async {
        guard let session else { return }
        do {
            let url = try await session.exportPDF(
                fileName: fileName,
                folder: outputFolder,
                quality: quality,
                excludeFront: excludeFront,
                excludeBack: excludeBack
            )
            let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.int64Value ?? 0
            let sizeText = ByteCountFormatter.string(fromByteCount: size, countStyle: .file)
            self.session = nil
            toast = Toast(message: "PDF 저장 완료: \(url.lastPathComponent) (\(sizeText))", style: .success, revealURL: url)
            Notifier.shared.post(title: "PDF 저장 완료", body: "\(url.lastPathComponent) · \(sizeText)", reveal: url)
        } catch {
            // 실패 시 캡처는 남아 있으므로 완료 화면에서 다시 시도할 수 있다.
            showToast("PDF를 만들지 못했습니다: \(error.localizedDescription)", .warning)
        }
    }

    func discardCapture() {
        session?.discard()
        session = nil
        showToast("캡처를 폐기했습니다.", .info)
    }

    // MARK: - 이전 세션 복구

    func checkForLeftoverSessions() {
        guard !didCheckRecovery, session == nil else { return }
        didCheckRecovery = true
        let leftovers = FrameStore.leftoverSessions()
        guard let latest = leftovers.last else { return }

        let alert = NSAlert()
        alert.messageText = "이전에 캡처한 \(latest.count)장이 남아 있습니다"
        alert.informativeText = "앱이 예기치 않게 종료되어 PDF로 만들지 못한 캡처입니다. PDF로 만들거나 삭제할 수 있습니다."
            + (leftovers.count > 1 ? "\n(더 오래된 캡처 \(leftovers.count - 1)건은 삭제됩니다.)" : "")
        alert.addButton(withTitle: "PDF 만들기")
        alert.addButton(withTitle: "삭제")
        alert.addButton(withTitle: "나중에")
        let response = alert.runModal()

        switch response {
        case .alertFirstButtonReturn:
            leftovers.dropLast().forEach { $0.deleteAll() }
            let session = CaptureSession(recovering: latest, settings: settings)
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
    }

    func showMainWindow() {
        NSApp.activate()
        if let mainWindow {
            mainWindow.makeKeyAndOrderFront(nil)
        } else {
            openMainWindowAction?()
        }
    }

    func revealInFinder(_ url: URL) {
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    func applicationWillTerminate() {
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
