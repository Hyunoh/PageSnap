import AppKit
import PageSnapCore

/// 선택한 디스플레이 전체를 반투명하게 덮고, 드래그로 캡처 영역을 고르는 오버레이.
@MainActor
final class RegionSelector {
    private var window: OverlayWindow?
    private var completion: ((CaptureRegion?) -> Void)?

    /// - Parameter completion: 확정 시 디스플레이 기준 포인트 좌표(좌상단 원점), 취소 시 nil.
    func begin(on screen: NSScreen, scale: CGFloat, initial: CaptureRegion?, completion: @escaping (CaptureRegion?) -> Void) {
        end(with: nil)
        self.completion = completion

        let window = OverlayWindow(
            contentRect: screen.frame,
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.setFrame(screen.frame, display: false)
        window.level = .screenSaver
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.ignoresMouseEvents = false
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        window.isReleasedWhenClosed = false

        let view = RegionSelectionView(frame: NSRect(origin: .zero, size: screen.frame.size), pixelScale: scale)
        if let initial, initial.isValid {
            view.selection = CGRect(x: initial.x, y: initial.y, width: initial.width, height: initial.height)
        }
        view.onFinish = { [weak self] rect in
            self?.end(with: rect.map { CaptureRegion(x: $0.minX, y: $0.minY, width: $0.width, height: $0.height) })
        }
        window.contentView = view
        self.window = window

        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(view)
        NSCursor.crosshair.push()
    }

    private func end(with region: CaptureRegion?) {
        guard let window else { return }
        NSCursor.pop()
        window.orderOut(nil)
        self.window = nil
        let completion = self.completion
        self.completion = nil
        completion?(region)
    }
}

/// 테두리 없는 창도 키 입력(Enter/Esc)을 받을 수 있게 한다.
private final class OverlayWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

private final class RegionSelectionView: NSView {
    var selection: CGRect?
    var onFinish: ((CGRect?) -> Void)?
    private let pixelScale: CGFloat
    private var dragStart: CGPoint?

    init(frame: NSRect, pixelScale: CGFloat) {
        self.pixelScale = pixelScale
        super.init(frame: frame)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override var isFlipped: Bool { true }  // 좌상단 원점 = ScreenCaptureKit sourceRect 좌표계
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    // MARK: Mouse

    override func mouseDown(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        if event.clickCount == 2, let selection, selection.contains(p) {
            confirm()
            return
        }
        if hintButtonRects().confirm.contains(p) { confirm(); return }
        if hintButtonRects().cancel.contains(p) { onFinish?(nil); return }
        dragStart = p
        selection = CGRect(origin: p, size: .zero)
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        guard let start = dragStart else { return }
        var p = convert(event.locationInWindow, from: nil)
        p.x = min(max(p.x, 0), bounds.width)
        p.y = min(max(p.y, 0), bounds.height)
        selection = CGRect(x: min(start.x, p.x), y: min(start.y, p.y), width: abs(p.x - start.x), height: abs(p.y - start.y))
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        dragStart = nil
        if let s = selection, s.width < 20 || s.height < 20 {
            selection = nil
        }
        needsDisplay = true
    }

    // MARK: Keyboard

    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 36, 76: confirm()           // Return, Enter
        case 53: onFinish?(nil)           // Esc
        default: super.keyDown(with: event)
        }
    }

    private func confirm() {
        guard let s = selection, s.width >= 20, s.height >= 20 else { NSSound.beep(); return }
        onFinish?(s.integral)
    }

    // MARK: Drawing

    override func draw(_ dirtyRect: NSRect) {
        NSColor.black.withAlphaComponent(0.45).setFill()
        bounds.fill()

        if let s = selection, s.width > 0, s.height > 0 {
            NSColor.clear.setFill()
            s.fill(using: .copy)
            let border = NSBezierPath(rect: s.insetBy(dx: -0.75, dy: -0.75))
            border.lineWidth = 1.5
            NSColor.white.setStroke()
            border.stroke()
            drawSizeLabel(for: s)
        }
        drawHint()
    }

    private func drawSizeLabel(for s: CGRect) {
        let w = Int((s.width * pixelScale).rounded())
        let h = Int((s.height * pixelScale).rounded())
        let text = "\(w) × \(h) px" as NSString
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium),
            .foregroundColor: NSColor.white
        ]
        let size = text.size(withAttributes: attrs)
        var origin = CGPoint(x: s.minX, y: s.maxY + 6)
        if origin.y + size.height + 6 > bounds.height { origin.y = s.maxY - size.height - 10 }
        let bg = CGRect(x: origin.x, y: origin.y, width: size.width + 12, height: size.height + 4)
        NSColor.controlAccentColor.setFill()
        NSBezierPath(roundedRect: bg, xRadius: 5, yRadius: 5).fill()
        text.draw(at: CGPoint(x: bg.minX + 6, y: bg.minY + 2), withAttributes: attrs)
    }

    private static let hintText = "드래그해서 책 본문 영역을 선택하세요   Enter 확정 · Esc 취소" as NSString
    private static let hintAttrs: [NSAttributedString.Key: Any] = [
        .font: NSFont.systemFont(ofSize: 13, weight: .regular),
        .foregroundColor: NSColor.white
    ]
    private static let buttonAttrs: [NSAttributedString.Key: Any] = [
        .font: NSFont.systemFont(ofSize: 12, weight: .semibold),
        .foregroundColor: NSColor.white
    ]

    private func hintButtonRects() -> (panel: CGRect, cancel: CGRect, confirm: CGRect) {
        let textSize = Self.hintText.size(withAttributes: Self.hintAttrs)
        let buttonW: CGFloat = 52, buttonH: CGFloat = 24, gap: CGFloat = 8
        let width = textSize.width + 16 + buttonW * 2 + gap + 28
        let panel = CGRect(x: (bounds.width - width) / 2, y: 60, width: width, height: 40)
        let confirm = CGRect(x: panel.maxX - 14 - buttonW, y: panel.midY - buttonH / 2, width: buttonW, height: buttonH)
        let cancel = confirm.offsetBy(dx: -(buttonW + gap), dy: 0)
        return (panel, cancel, confirm)
    }

    private func drawHint() {
        let r = hintButtonRects()
        NSColor(white: 0.08, alpha: 0.85).setFill()
        NSBezierPath(roundedRect: r.panel, xRadius: 10, yRadius: 10).fill()
        let textSize = Self.hintText.size(withAttributes: Self.hintAttrs)
        Self.hintText.draw(at: CGPoint(x: r.panel.minX + 14, y: r.panel.midY - textSize.height / 2), withAttributes: Self.hintAttrs)

        func button(_ rect: CGRect, _ title: String, _ color: NSColor) {
            color.setFill()
            NSBezierPath(roundedRect: rect, xRadius: 6, yRadius: 6).fill()
            let t = title as NSString
            let s = t.size(withAttributes: Self.buttonAttrs)
            t.draw(at: CGPoint(x: rect.midX - s.width / 2, y: rect.midY - s.height / 2), withAttributes: Self.buttonAttrs)
        }
        button(r.cancel, "취소", NSColor(white: 1, alpha: 0.2))
        button(r.confirm, "확정", .controlAccentColor)
    }
}
