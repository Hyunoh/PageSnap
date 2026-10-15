import CoreGraphics
import Foundation
import PageSnapCore

/// 현재 최전면 앱으로 키보드 이벤트를 보낸다. (손쉬운 사용 권한 필요)
enum KeySender {
    static func send(_ combo: KeyCombo) {
        let source = CGEventSource(stateID: .hidSystemState)
        let keyCode = CGKeyCode(combo.keyCode)
        let flags = eventFlags(for: combo)
        guard let down = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: false) else { return }
        down.flags = flags
        up.flags = flags
        down.post(tap: .cghidEventTap)
        // keyUp이 누락되면 키가 눌린 상태로 남으므로 취소와 무관하게 짧게 대기 후 반드시 보낸다.
        usleep(25_000)
        up.post(tap: .cghidEventTap)
    }

    static func eventFlags(for combo: KeyCombo) -> CGEventFlags {
        var flags: CGEventFlags = []
        if combo.modifiers.contains(.control) { flags.insert(.maskControl) }
        if combo.modifiers.contains(.option) { flags.insert(.maskAlternate) }
        if combo.modifiers.contains(.shift) { flags.insert(.maskShift) }
        if combo.modifiers.contains(.command) { flags.insert(.maskCommand) }
        // 실제 키보드와 같은 플래그: 화살표는 숫자패드+Fn, 탐색 키는 Fn
        switch combo.keyCode {
        case 123...126:
            flags.insert([.maskNumericPad, .maskSecondaryFn])
        case 115, 116, 119, 121:
            flags.insert(.maskSecondaryFn)
        default:
            break
        }
        return flags
    }
}
