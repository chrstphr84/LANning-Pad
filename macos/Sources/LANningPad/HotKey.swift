import AppKit
import Carbon.HIToolbox
import Observation
import ShortcutCore
import SwiftUI

extension Shortcut {
    /// ⌃⌥⌘L: unlikely to collide with app or system shortcuts.
    static let defaultShowPad = Shortcut(keyCode: UInt16(kVK_ANSI_L), keyLabel: "L",
                                         modifiers: [.control: .left, .option: .left, .command: .left])

    var carbonModifiers: UInt32 {
        var m: UInt32 = 0
        if modifiers[.control] != nil { m |= UInt32(controlKey) }
        if modifiers[.option] != nil { m |= UInt32(optionKey) }
        if modifiers[.shift] != nil { m |= UInt32(shiftKey) }
        if modifiers[.command] != nil { m |= UInt32(cmdKey) }
        return m
    }

    /// Reads the format saved before 0.8.0 ({keyCode, modifiers (Carbon), display}).
    static func migrating(legacy data: Data) -> Shortcut? {
        struct Legacy: Decodable { var keyCode: UInt32; var modifiers: UInt32; var display: String }
        guard let old = try? JSONDecoder().decode(Legacy.self, from: data) else { return nil }
        var mods: [ModifierKind: Side] = [:]
        if old.modifiers & UInt32(controlKey) != 0 { mods[.control] = .left }
        if old.modifiers & UInt32(optionKey) != 0 { mods[.option] = .left }
        if old.modifiers & UInt32(shiftKey) != 0 { mods[.shift] = .left }
        if old.modifiers & UInt32(cmdKey) != 0 { mods[.command] = .left }
        let label = String(old.display.drop(while: { "⌃⌥⇧⌘".contains($0) }))
        return Shortcut(keyCode: UInt16(old.keyCode), keyLabel: label, modifiers: mods)
    }

    static func keyLabel(_ e: NSEvent) -> String {
        switch Int(e.keyCode) {
        case kVK_Space: return "Space"
        case kVK_Return: return "↩"
        case kVK_Tab: return "⇥"
        case kVK_UpArrow: return "↑"
        case kVK_DownArrow: return "↓"
        case kVK_LeftArrow: return "←"
        case kVK_RightArrow: return "→"
        default:
            // Function-key codes aren't in order, so look them up.
            let fKeys = [kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6, kVK_F7, kVK_F8, kVK_F9, kVK_F10,
                         kVK_F11, kVK_F12, kVK_F13, kVK_F14, kVK_F15, kVK_F16, kVK_F17, kVK_F18, kVK_F19, kVK_F20]
            if let i = fKeys.firstIndex(of: Int(e.keyCode)) { return "F\(i + 1)" }
            return (e.charactersIgnoringModifiers ?? "?").uppercased()
        }
    }
}

/// Watches for the Show Pad shortcut.
///
/// A plain press of a key combination uses a Carbon hot key: no permission needed,
/// and the keystroke doesn't reach other apps. Taps, holds, modifier-only and
/// left/right-specific shortcuts need every key event, which a listen-only event
/// tap provides once the user grants Input Monitoring.
@MainActor @Observable
final class ShortcutMonitor {
    static let shared = ShortcutMonitor()

    @ObservationIgnored var action: (() -> Void)?
    /// False when the current shortcut needs Input Monitoring and macOS hasn't granted it.
    private(set) var hasPermission = true

    @ObservationIgnored private var shortcut: Shortcut?
    @ObservationIgnored private var suspended = false
    @ObservationIgnored private var hotKeyRef: EventHotKeyRef?
    @ObservationIgnored private var hotKeyHandler: EventHandlerRef?
    @ObservationIgnored private var tap: CFMachPort?
    @ObservationIgnored private var tapSource: CFRunLoopSource?
    @ObservationIgnored private var retryTimer: Timer?
    @ObservationIgnored private lazy var detector: ShortcutDetector = {
        let d = ShortcutDetector { delay, work in
            // The detector lives on the main thread and is only ever called back there.
            nonisolated(unsafe) let work = work
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { work() }
        }
        d.onFire = { [weak self] in self?.action?() }
        return d
    }()

    func register(_ s: Shortcut?) {
        shortcut = s
        apply()
    }

    /// Stop reacting while the recorder captures a new shortcut.
    func setSuspended(_ on: Bool) {
        suspended = on
        apply()
    }

    /// Asks macOS for Input Monitoring. The first call shows the system prompt and adds
    /// the app to the list in System Settings; later calls only open that pane.
    func requestPermission() {
        if !CGRequestListenEventAccess() {
            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent")!)
        }
        apply()
    }

    private func apply() {
        unregisterHotKey()
        stopTap()
        retryTimer?.invalidate()
        retryTimer = nil
        hasPermission = true
        guard let s = shortcut, !suspended else { return }

        if !s.needsEventTap, let code = s.keyCode {
            registerHotKey(code: UInt32(code), modifiers: s.carbonModifiers)
            return
        }
        detector.shortcut = s
        if startTap() { return }
        hasPermission = false
        // Pick up a grant made in System Settings without needing a relaunch.
        retryTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, CGPreflightListenEventAccess() else { return }
                self.apply()
            }
        }
    }

    // MARK: Carbon

    private func registerHotKey(code: UInt32, modifiers: UInt32) {
        if hotKeyHandler == nil {
            var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
            InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in
                DispatchQueue.main.async { MainActor.assumeIsolated { ShortcutMonitor.shared.action?() } }
                return noErr
            }, 1, &spec, nil, &hotKeyHandler)
        }
        let id = EventHotKeyID(signature: OSType(0x4C4E_5044), id: 1) // 'LNPD'
        RegisterEventHotKey(code, modifiers, id, GetApplicationEventTarget(), 0, &hotKeyRef)
    }

    private func unregisterHotKey() {
        if let hotKeyRef { UnregisterEventHotKey(hotKeyRef) }
        hotKeyRef = nil
    }

    // MARK: Event tap

    private func startTap() -> Bool {
        guard CGPreflightListenEventAccess() else { return false }
        let mask = (1 << CGEventType.keyDown.rawValue) | (1 << CGEventType.keyUp.rawValue)
            | (1 << CGEventType.flagsChanged.rawValue)
        guard let port = CGEvent.tapCreate(
            tap: .cgSessionEventTap, place: .headInsertEventTap, options: .listenOnly,
            eventsOfInterest: CGEventMask(mask), callback: { _, type, event, _ in
                // Added to the main run loop, so this runs on the main thread.
                MainActor.assumeIsolated { ShortcutMonitor.shared.received(type, event) }
                return Unmanaged.passUnretained(event)
            }, userInfo: nil)
        else { return false }
        tap = port
        tapSource = CFMachPortCreateRunLoopSource(nil, port, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), tapSource, .commonModes)
        CGEvent.tapEnable(tap: port, enable: true)
        detector.reset()
        return true
    }

    private func stopTap() {
        if let tap { CGEvent.tapEnable(tap: tap, enable: false); CFMachPortInvalidate(tap) }
        if let tapSource { CFRunLoopRemoveSource(CFRunLoopGetMain(), tapSource, .commonModes) }
        tap = nil
        tapSource = nil
    }

    private func received(_ type: CGEventType, _ e: CGEvent) {
        let time = Double(e.timestamp) / 1e9
        switch type {
        case .keyDown:
            detector.handle(.keyDown(code: UInt16(e.getIntegerValueField(.keyboardEventKeycode)), flags: e.flags.rawValue,
                                     isRepeat: e.getIntegerValueField(.keyboardEventAutorepeat) != 0, time: time))
        case .keyUp:
            detector.handle(.keyUp(code: UInt16(e.getIntegerValueField(.keyboardEventKeycode)), time: time))
        case .flagsChanged:
            detector.handle(.flagsChanged(flags: e.flags.rawValue, time: time))
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            // macOS switches off taps it thinks are stuck; turn it back on.
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            detector.reset()
        default:
            break
        }
    }
}

/// Click, then press the keys: a combination such as ⌃⌥⌘L, or modifiers alone
/// (press and release them). Esc cancels; Delete clears. The trigger menu and
/// the left/right option sit beside it.
struct ShortcutRecorder: View {
    @Binding var shortcut: Shortcut?
    var monitor = ShortcutMonitor.shared
    @State private var recording = false
    @State private var eventMonitor: Any?
    @State private var peak: [ModifierKind: Side] = [:]
    @State private var hint: String?

    var body: some View {
        VStack(alignment: .trailing, spacing: 6) {
            HStack {
                Button(recording ? (peak.isEmpty ? "Press keys…" : preview) : (shortcut?.keys ?? "None")) {
                    recording ? stop() : begin()
                }
                .frame(minWidth: 140)
                Picker("Trigger", selection: triggerBinding) {
                    ForEach(Shortcut.Trigger.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .labelsHidden()
                .fixedSize()
                .disabled(shortcut == nil)
                if shortcut != nil && !recording {
                    Button("Clear") { shortcut = nil; monitor.register(nil) }
                }
            }
            if let s = shortcut, !s.modifiers.isEmpty {
                Toggle("Left and right keys are different", isOn: sideBinding)
                    .toggleStyle(.checkbox)
                    .help("On: only the side you pressed when recording counts, such as Right ⌥. Off: either side.")
            }
            if let hint {
                Text(hint).font(.callout).foregroundStyle(.secondary)
            }
            if let s = shortcut, s.needsEventTap, !monitor.hasPermission {
                HStack {
                    Text("This shortcut needs Input Monitoring permission.")
                        .font(.callout).foregroundStyle(.secondary)
                    Button("Allow…") { monitor.requestPermission() }
                }
            }
        }
        .onDisappear { if recording { stop() } }
    }

    private var preview: String {
        Shortcut(keyCode: nil, keyLabel: nil, modifiers: peak, sideSpecific: shortcut?.sideSpecific ?? false).keys + "…"
    }

    private var triggerBinding: Binding<Shortcut.Trigger> {
        Binding(get: { shortcut?.trigger ?? .press },
                set: { t in shortcut?.trigger = t; monitor.register(shortcut) })
    }

    private var sideBinding: Binding<Bool> {
        Binding(get: { shortcut?.sideSpecific ?? false },
                set: { on in shortcut?.sideSpecific = on; monitor.register(shortcut) })
    }

    private func begin() {
        recording = true
        peak = [:]
        hint = nil
        monitor.setSuspended(true) // don't fire the old shortcut while recording
        eventMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged]) { e in
            handle(e)
            return nil
        }
    }

    private func handle(_ e: NSEvent) {
        // NSEvent's raw flags carry the same per-side bits as CGEvent's.
        let state = ModifierState(flags: UInt64(e.modifierFlags.rawValue))
        let current = state.held.mapValues { $0.count == 1 ? $0.first! : .left }
        if e.type == .flagsChanged {
            if state.isEmpty {
                if !peak.isEmpty { finish(keyCode: nil, label: nil, modifiers: peak) }
            } else if current.count >= peak.count {
                peak = current
            }
            return
        }
        if current.isEmpty && (Int(e.keyCode) == kVK_Escape) { return stop() }
        if current.isEmpty && [kVK_Delete, kVK_ForwardDelete].contains(Int(e.keyCode)) {
            shortcut = nil
            return stop()
        }
        // A key shortcut must include ⌃, ⌥ or ⌘, or ordinary typing would set it off.
        guard current[.control] != nil || current[.option] != nil || current[.command] != nil else {
            NSSound.beep()
            hint = "Hold ⌃, ⌥ or ⌘ with the key, or press modifiers alone."
            return
        }
        finish(keyCode: e.keyCode, label: Shortcut.keyLabel(e), modifiers: current)
    }

    private func finish(keyCode: UInt16?, label: String?, modifiers: [ModifierKind: Side]) {
        shortcut = Shortcut(keyCode: keyCode, keyLabel: label, modifiers: modifiers,
                            sideSpecific: shortcut?.sideSpecific ?? false, trigger: shortcut?.trigger ?? .press)
        stop()
    }

    private func stop() {
        if let eventMonitor { NSEvent.removeMonitor(eventMonitor) }
        eventMonitor = nil
        recording = false
        peak = [:]
        monitor.setSuspended(false)
        monitor.register(shortcut)
    }
}
