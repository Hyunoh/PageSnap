import AppKit
import ApplicationServices
import CoreGraphics
import Observation

/// 화면 기록 · 손쉬운 사용 권한 상태.
@MainActor
@Observable
final class Permissions {
    private(set) var screenRecording = CGPreflightScreenCaptureAccess()
    private(set) var accessibility = AXIsProcessTrusted()
    private(set) var screenRequested = false
    private(set) var accessibilityRequested = false

    @ObservationIgnored private var timer: Timer?

    var allGranted: Bool { screenRecording && accessibility }

    func refresh() {
        screenRecording = CGPreflightScreenCaptureAccess()
        accessibility = AXIsProcessTrusted()
    }

    /// 권한 화면이 보이는 동안 1초마다 다시 확인한다.
    func startPolling() {
        guard timer == nil else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
    }

    func stopPolling() {
        timer?.invalidate()
        timer = nil
    }

    func requestScreenRecording() {
        screenRequested = true
        // 최초 1회는 시스템 대화상자가 뜨고, 이후에는 시스템 설정을 연다.
        if !CGRequestScreenCaptureAccess() {
            open("x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")
        }
        refresh()
    }

    func requestAccessibility() {
        accessibilityRequested = true
        let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
        if !AXIsProcessTrustedWithOptions(options) {
            open("x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")
        }
        refresh()
    }

    /// 시스템 설정에서 켜져 있는데도 인식되지 않을 때: 예전 빌드(다른 서명)의 권한 기록을 지우고 다시 시작한다.
    /// 다시 시작한 뒤 두 권한을 한 번 더 허용하면 된다.
    func resetAndRelaunch() {
        let bundleID = Bundle.main.bundleIdentifier ?? "com.pagesnap.app"
        for service in ["ScreenCapture", "Accessibility"] {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/tccutil")
            process.arguments = ["reset", service, bundleID]
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            do {
                try process.run()
                process.waitUntilExit()
            } catch {
                continue
            }
        }
        relaunch()
    }

    /// 화면 기록 권한은 앱을 다시 시작해야 적용되는 경우가 있다.
    func relaunch() {
        let config = NSWorkspace.OpenConfiguration()
        config.createsNewApplicationInstance = true
        NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: config) { _, _ in
            DispatchQueue.main.async { NSApp.terminate(nil) }
        }
    }

    private func open(_ string: String) {
        if let url = URL(string: string) {
            NSWorkspace.shared.open(url)
        }
    }
}
