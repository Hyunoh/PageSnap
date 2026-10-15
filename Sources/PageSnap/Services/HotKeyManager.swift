import Carbon.HIToolbox
import Foundation
import PageSnapCore

/// 전역 단축키 (Carbon RegisterEventHotKey). 손쉬운 사용 권한 없이도 동작한다.
final class HotKeyManager {
    static let shared = HotKeyManager()

    private var hotKeyRef: EventHotKeyRef?
    private var handlerRef: EventHandlerRef?
    private var onPress: (() -> Void)?

    private init() {}

    /// 등록에 성공하면 true. 다른 앱이 같은 조합을 쓰고 있으면 실패할 수 있다.
    @discardableResult
    func register(_ combo: KeyCombo, onPress: @escaping () -> Void) -> Bool {
        unregister()
        self.onPress = onPress

        var eventType = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let selfPtr = Unmanaged.passUnretained(self).toOpaque()
        let installStatus = InstallEventHandler(
            GetApplicationEventTarget(),
            { _, _, userData -> OSStatus in
                guard let userData else { return noErr }
                let manager = Unmanaged<HotKeyManager>.fromOpaque(userData).takeUnretainedValue()
                DispatchQueue.main.async { manager.onPress?() }
                return noErr
            },
            1,
            &eventType,
            selfPtr,
            &handlerRef
        )
        guard installStatus == noErr else { return false }

        let hotKeyID = EventHotKeyID(signature: OSType(0x5053_4E50), id: 1) // 'PSNP'
        let status = RegisterEventHotKey(
            UInt32(combo.keyCode),
            carbonModifiers(combo.modifiers),
            hotKeyID,
            GetApplicationEventTarget(),
            0,
            &hotKeyRef
        )
        if status != noErr {
            unregister()
            return false
        }
        return true
    }

    func unregister() {
        if let hotKeyRef {
            UnregisterEventHotKey(hotKeyRef)
        }
        hotKeyRef = nil
        if let handlerRef {
            RemoveEventHandler(handlerRef)
        }
        handlerRef = nil
        onPress = nil
    }

    private func carbonModifiers(_ m: KeyModifiers) -> UInt32 {
        var flags = 0
        if m.contains(.command) { flags |= cmdKey }
        if m.contains(.option) { flags |= optionKey }
        if m.contains(.control) { flags |= controlKey }
        if m.contains(.shift) { flags |= shiftKey }
        return UInt32(flags)
    }
}
