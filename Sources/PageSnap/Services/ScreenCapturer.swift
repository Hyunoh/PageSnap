import CoreGraphics
import Foundation
import ScreenCaptureKit

enum CaptureError: LocalizedError {
    case displayNotFound
    case permissionDenied

    var errorDescription: String? {
        switch self {
        case .displayNotFound: return "선택한 디스플레이를 찾을 수 없습니다. 모니터 연결을 확인해 주세요."
        case .permissionDenied: return "화면 기록 권한이 없습니다. 시스템 설정에서 PageSnap을 허용해 주세요."
        }
    }
}

/// ScreenCaptureKit으로 디스플레이(또는 그 일부 영역)를 캡처한다.
/// PageSnap 자신의 창(HUD, 메뉴 등)은 캡처에서 제외된다.
final class ScreenCapturer {
    let display: DisplayInfo
    /// nil이면 디스플레이 전체.
    let sourceRect: CGRect?
    private let filter: SCContentFilter

    private init(display: DisplayInfo, sourceRect: CGRect?, filter: SCContentFilter) {
        self.display = display
        self.sourceRect = sourceRect
        self.filter = filter
    }

    static func make(display: DisplayInfo, sourceRect: CGRect?) async throws -> ScreenCapturer {
        let content: SCShareableContent
        do {
            content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        } catch {
            throw CaptureError.permissionDenied
        }
        guard let scDisplay = content.displays.first(where: { $0.displayID == display.displayID }) else {
            throw CaptureError.displayNotFound
        }
        let myPID = ProcessInfo.processInfo.processIdentifier
        let mine = content.applications.filter { $0.processID == myPID }
        let filter = SCContentFilter(display: scDisplay, excludingApplications: mine, exceptingWindows: [])
        return ScreenCapturer(display: display, sourceRect: sourceRect, filter: filter)
    }

    /// 캡처할 영역의 원본 픽셀 크기.
    var fullPixelSize: CGSize {
        let rect = sourceRect ?? CGRect(origin: .zero, size: display.size)
        return CGSize(width: (rect.width * display.scale).rounded(), height: (rect.height * display.scale).rounded())
    }

    /// - Parameter maxWidth: 지정하면 이 폭 이하로 축소해 캡처한다(비교용).
    func capture(maxWidth: Int? = nil) async throws -> CGImage {
        let config = SCStreamConfiguration()
        if let sourceRect {
            config.sourceRect = sourceRect
        }
        var size = fullPixelSize
        if let maxWidth, size.width > CGFloat(maxWidth) {
            let k = CGFloat(maxWidth) / size.width
            size = CGSize(width: CGFloat(maxWidth), height: max(1, (size.height * k).rounded()))
        }
        config.width = max(1, Int(size.width))
        config.height = max(1, Int(size.height))
        config.showsCursor = false
        config.capturesAudio = false
        config.captureResolution = .best
        config.colorSpaceName = CGColorSpace.sRGB
        return try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
    }

    /// 미리보기용 디스플레이 전체 저해상도 캡처.
    static func preview(display: DisplayInfo, maxWidth: Int = 360) async -> CGImage? {
        guard let capturer = try? await make(display: display, sourceRect: nil) else { return nil }
        return try? await capturer.capture(maxWidth: maxWidth)
    }
}
