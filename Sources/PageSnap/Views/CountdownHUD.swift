import AppKit
import Observation
import SwiftUI

@MainActor
@Observable
final class CountdownModel {
    var number = 5
    var message = ""
    var detail = ""
}

/// 화면 중앙의 카운트다운 표시. 클릭을 통과시키므로 HUD 뒤의 브라우저를 그대로 클릭할 수 있다.
/// PageSnap 창은 캡처 필터에서 제외되므로 캡처 이미지에 찍히지 않는다.
@MainActor
final class CountdownHUD {
    let model = CountdownModel()
    private var panel: NSPanel?

    func show(on screen: NSScreen) {
        if panel == nil {
            let size = NSSize(width: 280, height: 220)
            let panel = NSPanel(
                contentRect: NSRect(origin: .zero, size: size),
                styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered,
                defer: false
            )
            panel.level = .statusBar
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.hasShadow = true
            panel.ignoresMouseEvents = true
            panel.hidesOnDeactivate = false
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
            panel.isReleasedWhenClosed = false
            let host = NSHostingView(rootView: CountdownView(model: model))
            host.frame = NSRect(origin: .zero, size: size)
            panel.contentView = host
            self.panel = panel
        }
        guard let panel else { return }
        let f = screen.frame
        panel.setFrameOrigin(NSPoint(x: f.midX - panel.frame.width / 2, y: f.midY - panel.frame.height / 2))
        panel.orderFrontRegardless()
    }

    func hide() {
        panel?.orderOut(nil)
    }
}

private struct CountdownView: View {
    let model: CountdownModel

    var body: some View {
        VStack(spacing: 10) {
            Text("\(model.number)")
                .font(.system(size: 76, weight: .light, design: .rounded))
                .monospacedDigit()
                .contentTransition(.numericText(countsDown: true))
            Text(model.message)
                .font(.system(size: 14, weight: .medium))
                .multilineTextAlignment(.center)
            Text(model.detail)
                .font(.system(size: 12))
                .foregroundStyle(.white.opacity(0.7))
                .multilineTextAlignment(.center)
        }
        .foregroundStyle(.white)
        .padding(20)
        .frame(width: 280, height: 220)
        .background(.black.opacity(0.78), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }
}
