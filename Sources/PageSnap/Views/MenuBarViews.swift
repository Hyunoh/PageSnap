import PageSnapCore
import SwiftUI

/// 메뉴바 아이콘 + 진행 장수.
struct MenuBarLabel: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        HStack(spacing: 3) {
            Image(systemName: symbol)
            if let text {
                Text(text).monospacedDigit()
            }
        }
        .onAppear {
            model.openMainWindowAction = { openWindow(id: "main") }
        }
    }

    private var symbol: String {
        switch model.session?.state {
        case .capturing: return "record.circle.fill"
        case .paused: return "pause.circle.fill"
        case .countdown: return "timer"
        case .exporting: return "doc.badge.gearshape"
        default: return "doc.viewfinder"
        }
    }

    private var text: String? {
        switch model.session?.state {
        case .capturing, .paused: return "\(model.session?.savedCount ?? 0)"
        default: return nil
        }
    }
}

/// 메뉴바 메뉴.
struct MenuBarContent: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let session = model.session
        let stopKey = model.settings.stopHotKey.displayString
        switch session?.state {
        case .capturing:
            Text("캡처 중 · \(session?.savedCount ?? 0)장")
            if let name = session?.targetAppName { Text("대상: \(name)") }
            Divider()
            Button("일시정지") { model.pauseCapture() }
            Button("중지 및 완료 (\(stopKey))") { model.stopCapture() }
        case .paused(let reason):
            Text("일시정지됨 · \(session?.savedCount ?? 0)장")
            if reason == .focusLost { Text("다른 앱이 활성화되어 멈췄습니다") }
            Divider()
            Button("재개") { model.resumeCapture() }
            Button("중지 및 완료 (\(stopKey))") { model.stopCapture() }
        case .countdown:
            Text("캡처 시작 대기 중")
            Divider()
            Button("취소") { model.stopCapture() }
        default:
            Button("PageSnap 열기") { model.showMainWindow() }
            Divider()
            Button("PageSnap 종료") { NSApp.terminate(nil) }
                .keyboardShortcut("q")
        }
    }
}
