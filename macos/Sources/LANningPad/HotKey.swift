import AppKit
import Carbon.HIToolbox
import Observation
import os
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
        case kVK_Escape: return "⎋"
        case kVK_Delete: return "⌫"
        case kVK_ForwardDelete: return "⌦"
        case kVK_Home: return "↖"
        case kVK_End: return "↘"
        case kVK_PageUp: return "⇞"
        case kVK_PageDown: return "⇟"
        case kVK_ANSI_KeypadEnter: return "⌤"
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
    /// Whether Input Monitoring is in effect. Without it macOS still creates the listener but
    /// silently drops key presses from it (modifier changes still arrive), so this checks what
    /// the listener was actually given. CGPreflightListenEventAccess can lag behind a grant.
    private(set) var canListen = false
    /// Set once the user has asked for the permission; macOS may need a relaunch to apply it.
    private(set) var askedForPermission = false
    /// True when the tap can also keep the shortcut's key presses from other apps, which stops
    /// the app in front from beeping at a key it doesn't use. Needs Accessibility, not just
    /// Input Monitoring, because it changes what other apps receive.
    private(set) var blocksKeys = false
    private(set) var askedForAccessibility = false

    @ObservationIgnored private var shortcut: Shortcut?
    @ObservationIgnored private var suspended = false
    @ObservationIgnored private var hotKeyRef: EventHotKeyRef?
    @ObservationIgnored private var hotKeyHandler: EventHandlerRef?
    @ObservationIgnored private var tap: CFMachPort?
    @ObservationIgnored private var tapSource: CFRunLoopSource?
    @ObservationIgnored private var retryTimer: Timer?
    @ObservationIgnored private var trustTimer: Timer?
    @ObservationIgnored private let blocker = KeyBlocker()
    @ObservationIgnored private lazy var detector: ShortcutDetector = {
        let d = ShortcutDetector { delay, work in
            // The detector lives on the main thread and is only ever called back there.
            nonisolated(unsafe) let work = work
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { work() }
        }
        // Taps as far apart as a double-click, within reason: a fixed 0.35 s was too quick
        // for some people's triple-taps.
        d.tapInterval = min(max(NSEvent.doubleClickInterval, 0.35), 0.6)
        d.onFire = { [weak self] in
            if Self.debug { Self.log.notice("fired") }
            self?.action?()
        }
        return d
    }()

    init() { canListen = probeTap() }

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
        askedForPermission = true
        if !CGRequestListenEventAccess() {
            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent")!)
        }
        apply()
    }

    /// Asks for Accessibility so the shortcut's key presses can be kept from other apps.
    /// The first call shows the system prompt; later calls open the pane. Picked up without a relaunch.
    func requestAccessibility() {
        let prompt = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        if !AXIsProcessTrustedWithOptions([prompt: true] as CFDictionary), askedForAccessibility {
            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
        }
        askedForAccessibility = true
        trustTimer?.invalidate()
        var checks = 0
        trustTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] t in
            MainActor.assumeIsolated {
                checks += 1
                guard let self, AXIsProcessTrusted() || checks > 150 else { return }
                t.invalidate()
                self.apply()
            }
        }
    }

    /// Quits and opens the app again, for when macOS only applies a new grant at launch.
    func relaunch() {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", "while kill -0 $1 2>/dev/null; do sleep 0.2; done; /usr/bin/open \"$0\"",
                       Bundle.main.bundlePath, String(ProcessInfo.processInfo.processIdentifier)]
        try? p.run()
        NSApp.terminate(nil)
    }

    private func apply() {
        unregisterHotKey()
        stopTap()
        retryTimer?.invalidate()
        retryTimer = nil
        blocksKeys = false
        guard let s = shortcut, !suspended else { return }

        if !s.needsEventTap, let code = s.keyCode {
            registerHotKey(code: UInt32(code), modifiers: s.carbonModifiers)
            return
        }
        detector.shortcut = s
        blocker.shortcut = s
        canListen = startTap(blocking: AXIsProcessTrusted() && !s.isModifierOnly)
        if Self.debug {
            Self.log.notice("listening=\(self.canListen, privacy: .public) shortcut=\(s.summary, privacy: .public)")
        }
        if canListen { return }
        // Pick up a grant made in System Settings, where macOS allows it without a relaunch.
        retryTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.probeTap() else { return }
                self.apply()
            }
        }
    }

    private func probeTap() -> Bool {
        guard let port = makeTap(blocking: false) else { return false }
        defer { CFMachPortInvalidate(port) }
        return Self.ownTapGetsKeys()
    }

    /// True if this process's event tap receives key presses, not just modifier changes.
    private static func ownTapGetsKeys() -> Bool {
        var count: UInt32 = 0
        guard CGGetEventTapList(0, nil, &count) == .success, count > 0 else { return false }
        var taps = [CGEventTapInformation](repeating: CGEventTapInformation(), count: Int(count))
        guard CGGetEventTapList(count, &taps, &count) == .success else { return false }
        let pid = ProcessInfo.processInfo.processIdentifier
        let keyDown = CGEventMask(1) << CGEventType.keyDown.rawValue
        return taps.prefix(Int(count)).contains { $0.tappingProcess == pid && $0.eventsOfInterest & keyDown != 0 }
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

    /// A listen-only tap, or with `blocking` an active one that can drop the shortcut's own keys.
    private func makeTap(blocking: Bool) -> CFMachPort? {
        let mask = (1 << CGEventType.keyDown.rawValue) | (1 << CGEventType.keyUp.rawValue)
            | (1 << CGEventType.flagsChanged.rawValue)
        guard let port = CGEvent.tapCreate(
            tap: .cgSessionEventTap, place: .headInsertEventTap, options: blocking ? .defaultTap : .listenOnly,
            eventsOfInterest: CGEventMask(mask), callback: { _, type, event, _ in
                // Added to the main run loop, so this runs on the main thread.
                let drop = MainActor.assumeIsolated { ShortcutMonitor.shared.received(type, event) }
                return drop ? nil : Unmanaged.passUnretained(event)
            }, userInfo: nil)
        else { return nil }
        return port
    }

    private func startTap(blocking: Bool) -> Bool {
        if blocking, startTap(port: makeTap(blocking: true)) {
            blocksKeys = true
            return true
        }
        return startTap(port: makeTap(blocking: false))
    }

    private func startTap(port: CFMachPort?) -> Bool {
        guard let port else { return false }
        guard Self.ownTapGetsKeys() else {
            CFMachPortInvalidate(port)
            return false
        }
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

    /// Opt-in trace for diagnosing shortcuts on a particular keyboard:
    /// `defaults write io.github.chrstphr84.lanningpad debugShortcuts -bool true`, reopen the app,
    /// then `log show --last 5m --predicate 'subsystem == "io.github.chrstphr84.lanningpad"'`.
    private static let debug = UserDefaults.standard.bool(forKey: "debugShortcuts")
    private static let log = Logger(subsystem: "io.github.chrstphr84.lanningpad", category: "shortcut")

    /// Feeds the detector; returns true when the event should be kept from other apps.
    private func received(_ type: CGEventType, _ e: CGEvent) -> Bool {
        // The app's own clock at arrival: CGEvent timestamps aren't reliably nanoseconds.
        let time = ProcessInfo.processInfo.systemUptime
        if Self.debug {
            let code = e.getIntegerValueField(.keyboardEventKeycode)
            let rep = e.getIntegerValueField(.keyboardEventAutorepeat)
            Self.log.notice("tap type=\(type.rawValue, privacy: .public) code=\(code, privacy: .public) flags=\(String(e.flags.rawValue, radix: 16), privacy: .public) repeat=\(rep, privacy: .public) t=\(time, privacy: .public)")
        }
        let event: KeyEvent
        switch type {
        case .keyDown:
            event = .keyDown(code: UInt16(e.getIntegerValueField(.keyboardEventKeycode)), flags: e.flags.rawValue,
                             isRepeat: e.getIntegerValueField(.keyboardEventAutorepeat) != 0, time: time)
        case .keyUp:
            event = .keyUp(code: UInt16(e.getIntegerValueField(.keyboardEventKeycode)), time: time)
        case .flagsChanged:
            event = .flagsChanged(flags: e.flags.rawValue, time: time)
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            // macOS switches off taps it thinks are stuck; turn it back on.
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            detector.reset()
            return false
        default:
            return false
        }
        detector.handle(event)
        return blocksKeys && blocker.shouldBlock(event)
    }
}

/// The Show Pad shortcut editor: a fixed-size field that shows the keys, a trigger menu
/// beside it, and below, the left/right option and the permission status. Every element
/// keeps its place whatever the state, so nothing shifts while recording.
///
/// Click the field, then press a combination such as ⌃⌥⌘L, or modifiers alone (press and
/// release them). Esc, ↺ or a click elsewhere reverts; Delete or ⓧ clears.
struct ShortcutRecorder: View {
    var title: String
    @Binding var shortcut: Shortcut?
    var monitor = ShortcutMonitor.shared
    @State private var recording = false
    @State private var keyMonitor: Any?
    @State private var clickMonitor: Any?
    @State private var resignObserver: NSObjectProtocol?
    @State private var held: [ModifierKind: Side] = [:]
    @State private var peak: [ModifierKind: Side] = [:]
    @State private var fieldFrame: CGRect = .zero
    @State private var hint: String?
    @State private var showSoundInfo = false

    private static let fieldSize = CGSize(width: 220, height: 30)

    var body: some View {
        Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 8) {
            GridRow {
                Text(title)
                HStack(spacing: 8) {
                    field
                    // Natural width inside a fixed frame: the menu's left edge never moves.
                    Picker("Trigger", selection: triggerBinding) {
                        ForEach(Shortcut.Trigger.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    .labelsHidden()
                    .fixedSize()
                    .frame(width: 118, alignment: .leading)
                    .disabled(shortcut == nil)
                }
            }
            GridRow {
                Color.clear.gridCellUnsizedAxes([.horizontal, .vertical])
                Toggle("Left and right keys are different", isOn: sideBinding)
                    .toggleStyle(.checkbox)
                    .disabled(shortcut?.modifiers.isEmpty ?? true)
                    .help("On: only the side you pressed when recording counts, such as right ⌥. Off: either side.")
            }
            GridRow {
                Color.clear.gridCellUnsizedAxes([.horizontal, .vertical])
                status
                    .font(.callout)
                    .frame(height: 22, alignment: .leading)
            }
        }
        .onDisappear { if recording { cancel() } }
    }

    // MARK: Field

    private var field: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 7)
                .fill(recording ? Color(nsColor: .textBackgroundColor) : Color.primary.opacity(0.08))
            RoundedRectangle(cornerRadius: 7)
                .strokeBorder(recording ? Color.accentColor : Color.primary.opacity(0.12), lineWidth: recording ? 2 : 1)
            fieldText
                .padding(.horizontal, 52) // room for the buttons on the right, centered
            HStack(spacing: 4) {
                Spacer()
                if recording {
                    fieldButton("arrow.uturn.backward.circle.fill", help: "Revert (Esc)", action: cancel)
                        .foregroundStyle(.orange)
                }
                if recording || shortcut != nil {
                    fieldButton("xmark.circle.fill", help: "Clear (Delete)") {
                        shortcut = nil
                        recording ? stop() : monitor.register(nil)
                    }
                    .foregroundStyle(.secondary)
                }
            }
            .padding(.trailing, 7)
        }
        .frame(width: Self.fieldSize.width, height: Self.fieldSize.height)
        .contentShape(RoundedRectangle(cornerRadius: 7))
        .onTapGesture { if !recording { begin() } }
        .background(GeometryReader { g in
            Color.clear.onAppear { fieldFrame = g.frame(in: .global) }
                .onChange(of: g.frame(in: .global)) { _, f in fieldFrame = f }
        })
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Show Pad shortcut")
        .accessibilityValue(recording ? "Recording" : (shortcut?.keys ?? "None"))
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { if !recording { begin() } }
        .help(hint ?? "Click, then press keys")
    }

    @ViewBuilder private var fieldText: some View {
        if recording && held.isEmpty {
            Text(hint ?? "Type Shortcut…").foregroundStyle(.secondary)
                .lineLimit(1).minimumScaleFactor(0.7)
        } else if recording {
            keysText(glyphs: Self.glyphs(held, sides: shortcut?.sideSpecific ?? false), key: nil)
        } else if let s = shortcut {
            keysText(glyphs: s.modifierGlyphs, key: s.keyLabel)
        } else {
            Text("Record Shortcut").foregroundStyle(.secondary)
        }
    }

    /// One line of key symbols; a side shows as a small L or R under its symbol, so even
    /// four sided modifiers and a key stay short.
    private func keysText(glyphs: [(symbol: String, side: Side?)], key: String?) -> some View {
        HStack(spacing: 1) {
            ForEach(Array(glyphs.enumerated()), id: \.offset) { _, g in
                VStack(spacing: -2) {
                    Text(g.symbol).font(.system(size: 14, weight: .medium))
                    if let side = g.side {
                        Text(side == .left ? "L" : "R").font(.system(size: 8, weight: .bold)).foregroundStyle(.secondary)
                    }
                }
            }
            if let key { Text(key).font(.system(size: 14, weight: .medium)).padding(.leading, 1) }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.6)
    }

    private func fieldButton(_ symbol: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: symbol).font(.system(size: 14)) }
            .buttonStyle(.plain)
            .help(help)
            .accessibilityLabel(help)
    }

    // MARK: Status

    @ViewBuilder private var status: some View {
        if shortcut == nil {
            Label("No shortcut: use the menu to show the pad.", systemImage: "minus.circle")
                .foregroundStyle(.secondary)
        } else if shortcut?.needsEventTap != true {
            Label("This shortcut needs no extra permission.", systemImage: "checkmark.circle")
                .foregroundStyle(.secondary)
        } else if monitor.canListen {
            HStack(spacing: 6) {
                Label("Input Monitoring is allowed.", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.secondary)
                if shortcut?.isModifierOnly == false { soundInfo }
            }
        } else if monitor.askedForPermission {
            HStack(spacing: 8) {
                Label("Allowed it? Reopen to apply.", systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                Button("Quit and Reopen") { monitor.relaunch() }.controlSize(.small)
            }
        } else {
            HStack(spacing: 8) {
                Label("Needs Input Monitoring to work.", systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                Button("Allow…") { monitor.requestPermission() }.controlSize(.small)
            }
        }
    }

    /// Kept behind a button: as a line of its own it crowded the status row.
    private var soundInfo: some View {
        Button { showSoundInfo.toggle() } label: {
            Image(systemName: monitor.blocksKeys ? "speaker.slash" : "info.circle")
        }
        .buttonStyle(.plain)
        .foregroundStyle(.secondary)
        .help("Alert sounds in other apps")
        .accessibilityLabel("Alert sounds in other apps")
        .popover(isPresented: $showSoundInfo, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 10) {
                if monitor.blocksKeys {
                    Text("Other apps don't receive this shortcut's key presses, so they don't play an alert sound.")
                } else {
                    Text("The app in front may play an alert sound each time you press the shortcut.")
                    Text("Stop the Sound asks for Accessibility, which lets LANning Pad keep the shortcut's key presses from other apps.")
                        .foregroundStyle(.secondary)
                    Button("Stop the Sound…") {
                        showSoundInfo = false
                        monitor.requestAccessibility()
                    }
                }
            }
            .font(.callout)
            .fixedSize(horizontal: false, vertical: true)
            .frame(width: 280, alignment: .leading)
            .padding(14)
        }
    }

    // MARK: Bindings

    private var triggerBinding: Binding<Shortcut.Trigger> {
        Binding(get: { shortcut?.trigger ?? .press },
                set: { t in shortcut?.trigger = t; monitor.register(shortcut) })
    }

    private var sideBinding: Binding<Bool> {
        Binding(get: { shortcut?.sideSpecific ?? false },
                set: { on in shortcut?.sideSpecific = on; monitor.register(shortcut) })
    }

    private static func glyphs(_ mods: [ModifierKind: Side], sides: Bool) -> [(symbol: String, side: Side?)] {
        Shortcut(keyCode: nil, keyLabel: nil, modifiers: mods, sideSpecific: sides).modifierGlyphs
    }

    // MARK: Recording

    private func begin() {
        recording = true
        held = [:]
        peak = [:]
        hint = nil
        monitor.setSuspended(true) // don't fire the old shortcut while recording
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged]) { e in
            handle(e)
            return nil
        }
        resignObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didResignActiveNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { cancel() }
        }
        // A click anywhere but the field reverts, like the system's shortcut fields.
        clickMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { e in
            if let window = e.window, let content = window.contentView {
                let p = e.locationInWindow
                let flipped = CGPoint(x: p.x, y: content.bounds.height - p.y)
                if fieldFrame.contains(flipped) { return e }
            }
            cancel()
            return e
        }
    }

    private func handle(_ e: NSEvent) {
        // NSEvent's raw flags carry the same per-side bits as CGEvent's.
        let state = ModifierState(flags: UInt64(e.modifierFlags.rawValue))
        let current = state.held.mapValues { $0.count == 1 ? $0.first! : .left }
        if e.type == .flagsChanged {
            held = current
            if state.isEmpty {
                if !peak.isEmpty { finish(keyCode: nil, label: nil, modifiers: peak) }
            } else if current.count >= peak.count {
                peak = current
            }
            return
        }
        if current.isEmpty && Int(e.keyCode) == kVK_Escape { return cancel() }
        if current.isEmpty && [kVK_Delete, kVK_ForwardDelete].contains(Int(e.keyCode)) {
            shortcut = nil
            return stop()
        }
        // A key shortcut must include ⌃, ⌥ or ⌘, or ordinary typing would set it off.
        guard current[.control] != nil || current[.option] != nil || current[.command] != nil else {
            NSSound.beep()
            hint = "Add ⌃, ⌥ or ⌘, or use modifiers alone"
            return
        }
        finish(keyCode: e.keyCode, label: Shortcut.keyLabel(e), modifiers: current)
    }

    private func finish(keyCode: UInt16?, label: String?, modifiers: [ModifierKind: Side]) {
        shortcut = Shortcut(keyCode: keyCode, keyLabel: label, modifiers: modifiers,
                            sideSpecific: shortcut?.sideSpecific ?? false, trigger: shortcut?.trigger ?? .press)
        stop()
    }

    /// Stops recording and keeps the shortcut as it was before.
    private func cancel() { stop() }

    private func stop() {
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        if let clickMonitor { NSEvent.removeMonitor(clickMonitor) }
        if let resignObserver { NotificationCenter.default.removeObserver(resignObserver) }
        keyMonitor = nil
        clickMonitor = nil
        resignObserver = nil
        recording = false
        held = [:]
        peak = [:]
        hint = nil
        monitor.setSuspended(false)
        monitor.register(shortcut)
    }
}
