import AppKit

/// 지정한 캡처 영역을 화면에 얇은 회색 테두리로 표시한다.
/// 클릭을 통과시키고, PageSnap 창은 캡처 필터에서 제외되므로 캡처 이미지에는 찍히지 않는다.
@MainActor
final class RegionOutline {
    private var panel: NSPanel?
    private var shown: (screen: CGRect, region: CGRect)?

    /// - Parameters:
    ///   - region: 디스플레이 기준 포인트 좌표(좌상단 원점)
    func show(region: CGRect, on screen: NSScreen) {
        if let shown, shown.screen == screen.frame, shown.region == region, panel?.isVisible == true { return }
        shown = (screen.frame, region)

        // AppKit 좌표(좌하단 원점)로 바꾸고, 선이 캡처 영역 바깥쪽에 오도록 1pt 넓힌다.
        let f = screen.frame
        let frame = CGRect(
            x: f.minX + region.minX - 1,
            y: f.maxY - region.maxY - 1,
            width: region.width + 2,
            height: region.height + 2
        )

        let panel = self.panel ?? makePanel()
        self.panel = panel
        panel.setFrame(frame, display: true)
        panel.contentView?.needsDisplay = true
        panel.orderFrontRegardless()
    }

    func hide() {
        panel?.orderOut(nil)
        shown = nil
    }

    private func makePanel() -> NSPanel {
        let panel = NSPanel(
            contentRect: .zero,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.level = .floating
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.contentView = OutlineView()
        return panel
    }
}

private final class OutlineView: NSView {
    override func draw(_ dirtyRect: NSRect) {
        let path = NSBezierPath(rect: bounds.insetBy(dx: 0.5, dy: 0.5))
        path.lineWidth = 1
        NSColor.systemGray.setStroke()
        path.stroke()
    }
}
