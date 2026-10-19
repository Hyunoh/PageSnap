import AppKit
import PageSnapCore

/// 연결된 모든 디스플레이를 반투명하게 덮고 캡처 영역을 고르는 오버레이.
/// 이전에 지정한 영역이 있으면 그 박스를 띄우고, 모서리·변의 손잡이로 크기를, 안쪽 드래그로 위치를 조정한다.
/// 박스를 끌어 다른 디스플레이로 옮길 수 있고, 확정하면 박스가 있는 디스플레이가 캡처 대상이 된다.
/// (화면 캡처는 디스플레이 단위라 한 영역이 두 디스플레이에 걸칠 수는 없다.)
@MainActor
final class RegionSelector {
    /// 박스 하나: 어느 화면 위에 있는지 + 그 화면 기준 좌표(포인트, 좌상단 원점)
    struct Selection {
        var screen: Int
        var rect: CGRect
    }

    private enum Drag {
        /// 빈 곳에서 새 박스 그리기. 기존 박스는 일정 거리 이상 끌었을 때만 바뀐다.
        case draw(screen: Int, start: CGPoint)
        case resize(Handle, original: Selection)
        case move(startGlobal: CGPoint, original: Selection)
    }

    static let minSize: CGFloat = 20

    private var screens: [NSScreen] = []
    private var windows: [OverlayWindow] = []
    private var views: [RegionSelectionView] = []
    private var completion: (((screen: NSScreen, region: CaptureRegion))?) -> Void = { _ in }
    private(set) var selection: Selection?
    private var drag: Drag?

    /// - Parameters:
    ///   - initialScreen: `initial` 영역이 놓일 화면 (지금 선택된 디스플레이)
    ///   - completion: 확정 시 박스가 있는 화면과 그 화면 기준 포인트 좌표(좌상단 원점), 취소 시 nil.
    func begin(screens: [NSScreen], initialScreen: NSScreen?, initial: CaptureRegion?,
               completion: @escaping (((screen: NSScreen, region: CaptureRegion))?) -> Void) {
        end(with: nil)
        guard !screens.isEmpty else { completion(nil); return }
        self.screens = screens
        self.completion = completion
        if let initial, initial.isValid, let initialScreen, let index = screens.firstIndex(of: initialScreen) {
            selection = Selection(screen: index, rect: CGRect(x: initial.x, y: initial.y, width: initial.width, height: initial.height))
        } else {
            selection = nil
        }

        for (index, screen) in screens.enumerated() {
            let window = OverlayWindow(contentRect: screen.frame, styleMask: [.borderless], backing: .buffered, defer: false)
            window.setFrame(screen.frame, display: false)
            window.level = .screenSaver
            window.isOpaque = false
            window.backgroundColor = .clear
            window.hasShadow = false
            window.ignoresMouseEvents = false
            window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
            window.isReleasedWhenClosed = false
            let view = RegionSelectionView(frame: NSRect(origin: .zero, size: screen.frame.size), index: index,
                                           pixelScale: screen.backingScaleFactor, selector: self)
            window.contentView = view
            windows.append(window)
            views.append(view)
        }

        NSApp.activate()
        for window in windows { window.orderFrontRegardless() }
        // 키 입력(Enter/Esc)은 박스가 있는 화면(없으면 선택된 디스플레이)의 창이 받는다
        let keyIndex = selection?.screen ?? initialScreen.flatMap { screens.firstIndex(of: $0) } ?? 0
        windows[keyIndex].makeKeyAndOrderFront(nil)
        windows[keyIndex].makeFirstResponder(views[keyIndex])
        refresh()
    }

    private func end(with result: (screen: NSScreen, region: CaptureRegion)?) {
        guard !windows.isEmpty else { return }
        for window in windows { window.orderOut(nil) }
        windows = []
        views = []
        drag = nil
        selection = nil
        let completion = self.completion
        self.completion = { _ in }
        completion(result)
    }

    private func refresh() {
        for (window, view) in zip(windows, views) {
            view.needsDisplay = true
            window.invalidateCursorRects(for: view)
        }
    }

    // MARK: 좌표 변환 (전역 = AppKit 화면 좌표, 좌하단 원점 / 지역 = 화면 기준, 좌상단 원점)

    private func local(_ global: CGPoint, on screen: Int) -> CGPoint {
        let f = screens[screen].frame
        return CGPoint(x: global.x - f.minX, y: f.maxY - global.y)
    }

    private func global(_ local: CGPoint, on screen: Int) -> CGPoint {
        let f = screens[screen].frame
        return CGPoint(x: f.minX + local.x, y: f.maxY - local.y)
    }

    private func bounds(of screen: Int) -> CGRect {
        CGRect(origin: .zero, size: screens[screen].frame.size)
    }

    private static func clamp(_ p: CGPoint, to b: CGRect) -> CGPoint {
        CGPoint(x: min(max(p.x, b.minX), b.maxX), y: min(max(p.y, b.minY), b.maxY))
    }

    // MARK: 마우스 (드래그 중에는 처음 누른 창으로 이벤트가 오므로 이벤트 위치를 전역 좌표로 바꿔 계산한다)

    /// 확정·취소로 창을 닫은 뒤에도 같은 클릭의 mouseUp·mouseDragged가 닫힌 뷰로 들어오므로 무시한다
    private var isActive: Bool { !windows.isEmpty }

    fileprivate func mouseDown(on screen: Int, at p: CGPoint, global mouse: CGPoint, clickCount: Int) {
        guard isActive, windows.indices.contains(screen) else { return }
        windows[screen].makeKey()
        windows[screen].makeFirstResponder(views[screen])
        if let s = selection, s.screen == screen, let h = Handle.hit(p, in: s.rect) {
            drag = .resize(h, original: s)
        } else if let s = selection, s.screen == screen, s.rect.contains(p) {
            if clickCount == 2 { confirm(); return }
            drag = .move(startGlobal: mouse, original: s)
            NSCursor.closedHand.set()
        } else {
            drag = .draw(screen: screen, start: p)
        }
    }

    fileprivate func mouseDragged(global mouse: CGPoint) {
        guard isActive, let drag else { return }
        switch drag {
        case .draw(let screen, let start):
            let p = Self.clamp(local(mouse, on: screen), to: bounds(of: screen))
            // 실수로 빈 곳을 클릭해도 기존 박스가 사라지지 않게 일정 크기 이상일 때만 새 박스로 바꾼다
            guard abs(p.x - start.x) >= Self.minSize || abs(p.y - start.y) >= Self.minSize else { return }
            selection = Selection(screen: screen, rect: CGRect(x: min(start.x, p.x), y: min(start.y, p.y),
                                                               width: abs(p.x - start.x), height: abs(p.y - start.y)))
        case .resize(let h, let original):
            let p = Self.clamp(local(mouse, on: original.screen), to: bounds(of: original.screen))
            selection = Selection(screen: original.screen, rect: h.resized(original.rect, to: p, minSize: Self.minSize))
        case .move(let startGlobal, let original):
            // 마우스가 있는 화면으로 박스를 옮긴다. 화면보다 크면 줄이고, 화면 밖으로 나가지 않게 한다.
            let target = screens.firstIndex { $0.frame.contains(mouse) } ?? original.screen
            let originGlobal = global(original.rect.origin, on: original.screen)
            let movedGlobal = CGPoint(x: originGlobal.x + mouse.x - startGlobal.x, y: originGlobal.y + mouse.y - startGlobal.y)
            let b = bounds(of: target)
            var r = CGRect(origin: local(movedGlobal, on: target), size: original.rect.size)
            r.size.width = min(r.width, b.width)
            r.size.height = min(r.height, b.height)
            r.origin.x = min(max(r.minX, 0), b.width - r.width)
            r.origin.y = min(max(r.minY, 0), b.height - r.height)
            selection = Selection(screen: target, rect: r)
        }
        refresh()
    }

    fileprivate func mouseUp() {
        // 버튼 클릭·더블클릭 확정처럼 드래그가 시작되지 않은 클릭은 할 일이 없다
        guard isActive, drag != nil else { return }
        if case .draw = drag, let s = selection, s.rect.width < Self.minSize || s.rect.height < Self.minSize {
            selection = nil
        }
        drag = nil
        if let s = selection, windows.indices.contains(s.screen) {
            windows[s.screen].makeKey()
            windows[s.screen].makeFirstResponder(views[s.screen])
        }
        refresh()
    }

    // MARK: 확정·취소

    fileprivate func confirm() {
        guard isActive, let s = selection, s.rect.width >= Self.minSize, s.rect.height >= Self.minSize else { NSSound.beep(); return }
        let r = s.rect.integral
        end(with: (screens[s.screen], CaptureRegion(x: r.minX, y: r.minY, width: r.width, height: r.height)))
    }

    fileprivate func cancel() {
        end(with: nil)
    }
}

/// 손잡이: 모서리 4개 + 변 4개. 좌표계는 좌상단 원점.
private enum Handle: CaseIterable {
    case topLeft, top, topRight, right, bottomRight, bottom, bottomLeft, left

    static let drawSize: CGFloat = 10
    /// 손잡이를 잡을 수 있는 범위 (그려지는 크기보다 넉넉하게)
    static let grabRadius: CGFloat = 9

    var movesMinX: Bool { [.topLeft, .left, .bottomLeft].contains(self) }
    var movesMaxX: Bool { [.topRight, .right, .bottomRight].contains(self) }
    var movesMinY: Bool { [.topLeft, .top, .topRight].contains(self) }
    var movesMaxY: Bool { [.bottomLeft, .bottom, .bottomRight].contains(self) }

    func point(in r: CGRect) -> CGPoint {
        let x = movesMinX ? r.minX : (movesMaxX ? r.maxX : r.midX)
        let y = movesMinY ? r.minY : (movesMaxY ? r.maxY : r.midY)
        return CGPoint(x: x, y: y)
    }

    /// 모서리를 변보다 먼저 (작은 박스에서 겹칠 때)
    static func hit(_ p: CGPoint, in r: CGRect) -> Handle? {
        let ordered: [Handle] = [.topLeft, .topRight, .bottomRight, .bottomLeft, .top, .right, .bottom, .left]
        return ordered.first { h in
            let c = h.point(in: r)
            return abs(p.x - c.x) <= grabRadius && abs(p.y - c.y) <= grabRadius
        }
    }

    /// 반대쪽 변은 고정, 최소 크기 유지. `p`는 화면 안으로 보정된 점.
    func resized(_ r: CGRect, to p: CGPoint, minSize: CGFloat) -> CGRect {
        var minX = r.minX, maxX = r.maxX, minY = r.minY, maxY = r.maxY
        if movesMinX { minX = min(p.x, maxX - minSize) }
        if movesMaxX { maxX = max(p.x, minX + minSize) }
        if movesMinY { minY = min(p.y, maxY - minSize) }
        if movesMaxY { maxY = max(p.y, minY + minSize) }
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    var cursor: NSCursor {
        let position: NSCursor.FrameResizePosition
        switch self {
        case .topLeft: position = .topLeft
        case .top: position = .top
        case .topRight: position = .topRight
        case .right: position = .right
        case .bottomRight: position = .bottomRight
        case .bottom: position = .bottom
        case .bottomLeft: position = .bottomLeft
        case .left: position = .left
        }
        return NSCursor.frameResize(position: position, directions: .all)
    }
}

/// 테두리 없는 창도 키 입력(Enter/Esc)을 받을 수 있게 한다.
private final class OverlayWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

/// 화면 하나를 덮는 뷰. 상태(박스·드래그)는 `RegionSelector`가 모든 화면에 걸쳐 관리한다.
private final class RegionSelectionView: NSView {
    private let index: Int
    private let pixelScale: CGFloat
    private weak var selector: RegionSelector?

    init(frame: NSRect, index: Int, pixelScale: CGFloat, selector: RegionSelector) {
        self.index = index
        self.pixelScale = pixelScale
        self.selector = selector
        super.init(frame: frame)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override var isFlipped: Bool { true }  // 좌상단 원점 = ScreenCaptureKit sourceRect 좌표계
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    /// 이 화면 위의 박스
    private var selection: CGRect? {
        guard let s = selector?.selection, s.screen == index else { return nil }
        return s.rect
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .crosshair)
        if let s = selection {
            addCursorRect(s.insetBy(dx: Handle.grabRadius, dy: Handle.grabRadius), cursor: .openHand)
            for h in Handle.allCases {
                let c = h.point(in: s)
                let r = Handle.grabRadius
                addCursorRect(CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2), cursor: h.cursor)
            }
        }
        let hint = hintButtonRects()
        addCursorRect(hint.confirm, cursor: .pointingHand)
        addCursorRect(hint.cancel, cursor: .pointingHand)
    }

    // MARK: Mouse / Keyboard

    /// 이벤트 위치를 전역 화면 좌표로 (창 밖으로 끌어도 정확하다. 커서 위치를 따로 읽지 않는다)
    private func globalLocation(of event: NSEvent) -> CGPoint {
        window?.convertPoint(toScreen: event.locationInWindow) ?? NSEvent.mouseLocation
    }

    override func mouseDown(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        let hint = hintButtonRects()
        if hint.confirm.contains(p) { selector?.confirm(); return }
        if hint.cancel.contains(p) { selector?.cancel(); return }
        selector?.mouseDown(on: index, at: p, global: globalLocation(of: event), clickCount: event.clickCount)
    }

    override func mouseDragged(with event: NSEvent) { selector?.mouseDragged(global: globalLocation(of: event)) }
    override func mouseUp(with event: NSEvent) { selector?.mouseUp() }

    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 36, 76: selector?.confirm()   // Return, Enter
        case 53: selector?.cancel()         // Esc
        default: super.keyDown(with: event)
        }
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
            drawHandles(for: s)
            drawSizeLabel(for: s)
        }
        drawHint()
    }

    private func drawHandles(for s: CGRect) {
        for h in Handle.allCases {
            let c = h.point(in: s)
            let size = Handle.drawSize
            let path = NSBezierPath(roundedRect: CGRect(x: c.x - size / 2, y: c.y - size / 2, width: size, height: size),
                                    xRadius: 2, yRadius: 2)
            NSColor.white.setFill()
            path.fill()
            NSColor.controlAccentColor.setStroke()
            path.lineWidth = 1.5
            path.stroke()
        }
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

    private var hintText: NSString {
        if selector?.selection == nil {
            return "드래그해서 책 본문 영역을 선택하세요 (어느 화면이든)   Enter 확정 · Esc 취소"
        }
        if selection == nil {
            return "박스를 이 화면으로 끌어 오거나, 드래그해서 새로 그리세요   Enter 확정 · Esc 취소"
        }
        return "손잡이로 크기, 안쪽을 끌어 위치 조정 (다른 화면으로도)   Enter 확정 · Esc 취소"
    }

    private static let hintAttrs: [NSAttributedString.Key: Any] = [
        .font: NSFont.systemFont(ofSize: 13, weight: .regular),
        .foregroundColor: NSColor.white
    ]
    private static let buttonAttrs: [NSAttributedString.Key: Any] = [
        .font: NSFont.systemFont(ofSize: 12, weight: .semibold),
        .foregroundColor: NSColor.white
    ]

    private func hintButtonRects() -> (panel: CGRect, cancel: CGRect, confirm: CGRect) {
        let textSize = hintText.size(withAttributes: Self.hintAttrs)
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
        let textSize = hintText.size(withAttributes: Self.hintAttrs)
        hintText.draw(at: CGPoint(x: r.panel.minX + 14, y: r.panel.midY - textSize.height / 2), withAttributes: Self.hintAttrs)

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
