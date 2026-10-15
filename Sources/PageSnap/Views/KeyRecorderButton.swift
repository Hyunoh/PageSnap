import AppKit
import PageSnapCore
import SwiftUI

/// 누르면 다음 키 입력을 녹화한다. Esc는 녹화를 취소한다.
struct KeyRecorderButton: View {
    let title: String
    /// true면 ⌘/⌃/⌥ 중 하나 이상이 포함된 조합만 받는다 (전역 단축키용).
    var requiresModifier = false
    let onRecord: (KeyCombo) -> Void

    @State private var recording = false
    @State private var monitor: Any?
    @State private var hint: String?

    var body: some View {
        Button(recording ? (hint ?? "키를 누르세요…") : title) {
            recording ? stop() : start()
        }
        .onDisappear { stop() }
    }

    private func start() {
        hint = nil
        recording = true
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if event.keyCode == 53 { // Esc
                stop()
                return nil
            }
            let mods = Self.modifiers(from: event.modifierFlags)
            if requiresModifier && mods.intersection([.command, .control, .option]).isEmpty {
                hint = "⌘, ⌃, ⌥ 중 하나와 함께 누르세요"
                return nil
            }
            let label = KeyCombo.specialKeyLabel(for: event.keyCode)
                ?? (event.charactersIgnoringModifiers?.uppercased() ?? "Key \(event.keyCode)")
            onRecord(KeyCombo(keyCode: event.keyCode, modifiers: mods, label: label))
            stop()
            return nil
        }
    }

    private func stop() {
        if let monitor {
            NSEvent.removeMonitor(monitor)
        }
        monitor = nil
        recording = false
        hint = nil
    }

    static func modifiers(from flags: NSEvent.ModifierFlags) -> KeyModifiers {
        var m: KeyModifiers = []
        if flags.contains(.control) { m.insert(.control) }
        if flags.contains(.option) { m.insert(.option) }
        if flags.contains(.shift) { m.insert(.shift) }
        if flags.contains(.command) { m.insert(.command) }
        return m
    }
}
