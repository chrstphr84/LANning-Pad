import AppKit
import Carbon.HIToolbox
import SwiftUI

/// A global keyboard shortcut. Modifiers are Carbon flags (cmdKey, optionKey…).
struct HotKeyCombo: Codable, Equatable {
    var keyCode: UInt32
    var modifiers: UInt32
    var display: String

    /// ⌃⌥⌘L: unlikely to collide with app or system shortcuts.
    static let defaultShowPad = HotKeyCombo(
        keyCode: UInt32(kVK_ANSI_L),
        modifiers: UInt32(controlKey | optionKey | cmdKey),
        display: "⌃⌥⌘L")

    init(keyCode: UInt32, modifiers: UInt32, display: String) {
        self.keyCode = keyCode
        self.modifiers = modifiers
        self.display = display
    }

    init?(event: NSEvent) {
        let f = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        // Require ⌘, ⌃ or ⌥ so a plain keypress can't become a global shortcut.
        guard !f.intersection([.command, .control, .option]).isEmpty else { return nil }
        var mods: UInt32 = 0
        var s = ""
        if f.contains(.control) { mods |= UInt32(controlKey); s += "⌃" }
        if f.contains(.option) { mods |= UInt32(optionKey); s += "⌥" }
        if f.contains(.shift) { mods |= UInt32(shiftKey); s += "⇧" }
        if f.contains(.command) { mods |= UInt32(cmdKey); s += "⌘" }
        s += Self.keyName(event)
        self.init(keyCode: UInt32(event.keyCode), modifiers: mods, display: s)
    }

    private static func keyName(_ e: NSEvent) -> String {
        switch Int(e.keyCode) {
        case kVK_Space: return "Space"
        case kVK_Return: return "↩"
        case kVK_Tab: return "⇥"
        case kVK_UpArrow: return "↑"
        case kVK_DownArrow: return "↓"
        case kVK_LeftArrow: return "←"
        case kVK_RightArrow: return "→"
        default: return (e.charactersIgnoringModifiers ?? "?").uppercased()
        }
    }
}

/// Registers one system-wide shortcut with Carbon, which works without Accessibility permission.
final class HotKeyCenter {
    static let shared = HotKeyCenter()
    var action: (() -> Void)?
    private var ref: EventHotKeyRef?
    private var handler: EventHandlerRef?

    @discardableResult
    func register(_ combo: HotKeyCombo?) -> Bool {
        if let ref { UnregisterEventHotKey(ref); self.ref = nil }
        guard let combo else { return true }
        installHandler()
        let id = EventHotKeyID(signature: OSType(0x4C4E_5044), id: 1) // 'LNPD'
        return RegisterEventHotKey(combo.keyCode, combo.modifiers, id, GetApplicationEventTarget(), 0, &ref) == noErr
    }

    private func installHandler() {
        guard handler == nil else { return }
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in
            DispatchQueue.main.async { HotKeyCenter.shared.action?() }
            return noErr
        }, 1, &spec, nil, &handler)
    }
}

/// Click, then press the new shortcut. Esc cancels; Delete clears.
struct HotKeyRecorder: View {
    @Binding var combo: HotKeyCombo?
    @State private var recording = false
    @State private var monitor: Any?

    var body: some View {
        HStack {
            Button(recording ? "Press shortcut…" : (combo?.display ?? "None")) {
                recording ? stop() : begin()
            }
            .frame(minWidth: 120)
            if combo != nil && !recording {
                Button("Clear") { combo = nil }
            }
        }
        .onDisappear(perform: stop)
    }

    private func begin() {
        recording = true
        HotKeyCenter.shared.register(nil) // don't fire the old one while recording
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { e in
            switch Int(e.keyCode) {
            case kVK_Escape: stop()
            case kVK_Delete, kVK_ForwardDelete: combo = nil; stop()
            default:
                if let c = HotKeyCombo(event: e) { combo = c; stop() } else { NSSound.beep() }
            }
            return nil
        }
    }

    private func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        if recording { recording = false }
        HotKeyCenter.shared.register(combo)
    }
}
