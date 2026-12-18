import AppKit
import Observation
import ServiceManagement
import SwiftUI

@MainActor @Observable
final class AppModel {
    let settings = AppSettings()
    let network = NetworkMonitor()
    let server: ServerController
    let updater = Updater()

    @ObservationIgnored private var pad: PadWindowController?
    @ObservationIgnored private var qrWindow: NSWindow?
    @ObservationIgnored private var settingsWindow: NSWindow?
    @ObservationIgnored private var aboutPanel: AboutPanel?
    @ObservationIgnored private var blinkTimer: Timer?
    @ObservationIgnored private var syncingTimer: Timer?
    @ObservationIgnored private var showingLockout = false
    /// True for a moment after the pad changes, for the menu bar icon.
    private(set) var syncing = false
    /// True while the menu bar icon shows its "off" frame during a blink.
    private(set) var blinkOff = false

    init() {
        server = ServerController(settings: settings)
        server.onStateChange = { [weak self] in self?.serverStateChanged() }
        server.onDeviceConnected = { [weak self] in self?.blink() }
        server.onSynced = { [weak self] in self?.showSyncing() }
        server.onLockout = { [weak self] ip in self?.lockoutAlert(ip) }
        EditingWindow.onSettings = { [weak self] in self?.showSettings() }
        ShortcutMonitor.shared.action = { [weak self] in self?.showPad() }
    }

    func launch() {
        // Before sharing starts, so a copy being replaced in Applications can give up the port.
        MoveToApplications.offerIfNeeded()
        applyWindowSettings()
        ShortcutMonitor.shared.register(settings.shortcut)
        if settings.startSharingAtLaunch { server.start() }
        if settings.showPadAtLaunch { showPad() }
        updater.checkInBackgroundIfDue()
    }

    func checkForUpdates() {
        Task { await updater.check(userInitiated: true) }
    }

    // MARK: State for the menu and windows

    var passwordInUse: Bool {
        if case .running(_, _, let pw) = server.state { return pw }
        return false
    }

    var selectedAddress: LANAddress? { network.address(preferring: settings.preferredInterface) }

    /// The browser-ready link other devices use. Never contains the password.
    var lanURL: String? {
        guard case .running(let port, let localOnly, _) = server.state, !localOnly,
              let a = selectedAddress else { return nil }
        return "http://\(a.ip):\(port)/"
    }

    var lanUnavailableReason: String {
        switch server.state {
        case .running(_, true, _): return "Sharing is limited to this Mac. Turn off “This Mac only” in Settings to share on the network."
        case .running: return "No network connection found."
        case .failed(let msg): return msg
        case .starting: return "Starting…"
        case .stopped: return "Not sharing. Choose Start Sharing in the pad window or the menu bar."
        }
    }

    var statusLine: String {
        switch server.state {
        case .stopped: return server.stopNote.map { "Not sharing — \($0.lowercasedFirst)" } ?? "Not sharing"
        case .starting: return "Starting…"
        case .failed: return "Not sharing — couldn't start"
        case .running(let port, true, _): return "Sharing on this Mac only · port \(port)"
        case .running(let port, false, _):
            return selectedAddress.map { "Sharing at \($0.ip):\(port)" } ?? "Sharing on port \(port)"
        }
    }

    /// Other devices that have used the pad this session, when the setting is on.
    var remoteDevices: [ConnectedDevice] {
        settings.showDevices ? server.devices.filter { !$0.isSelf } : []
    }

    var preferredInterfaceBinding: Binding<String?> {
        Binding(get: { self.selectedAddress?.interface },
                set: { self.settings.preferredInterface = $0 })
    }

    // MARK: Actions

    func showPad() {
        padController.show(port: server.port, message: padMessage)
    }

    func openInBrowser() {
        guard let port = server.port, let url = URL(string: "http://localhost:\(port)/") else { return }
        Browsers.open(url, with: settings.browser)
    }

    func openBrowsePage() {
        guard server.browsing != nil, let port = server.port,
              let url = URL(string: "http://localhost:\(port)/browse/") else { return }
        Browsers.open(url, with: settings.browser)
    }

    func copyLANLink() {
        guard let url = lanURL else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(url, forType: .string)
    }

    func showQR() {
        if qrWindow == nil { qrWindow = makeWindow("Scan to Open the Pad", QRView(model: self)) }
        present(qrWindow!)
    }

    func showSettings() {
        // Rebuilt each time so its draft fields start from the saved values.
        settingsWindow?.close()
        settingsWindow = makeWindow("LANning Pad Settings", SettingsView(model: self, settings: settings))
        present(settingsWindow!)
    }

    func toggleSharing() {
        server.isActive ? server.stop() : server.start()
    }

    /// Restart the server so new port, binding, file or password settings take effect.
    func applyServerSettings() {
        if server.isActive || server.state != .stopped { server.restart() }
    }

    /// Find whatever holds the port, confirm with the user, stop it, then start sharing.
    /// Asks whether a just-locked device may try again. Run from the run loop rather than
    /// the server's event queue, so later server events aren't held up while it's open.
    private func lockoutAlert(_ ip: String) {
        guard !showingLockout else { return }
        showingLockout = true
        RunLoop.main.perform(inModes: [.common]) { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                defer { self.showingLockout = false }
                NSApp.activate()
                let a = NSAlert()
                a.messageText = "\(ip) was locked out"
                a.informativeText = "It entered \(self.settings.maxPasswordTries) different wrong passwords, so it can't open the pad, even with the right password, until you let it try again. If you don't recognize it, keep it locked. You can unlock it later from Locked Out in the menu."
                a.addButton(withTitle: "Keep Locked")
                a.addButton(withTitle: "Let It Try Again")
                if a.runModal() == .alertSecondButtonReturn { self.server.unlock(ip) }
            }
        }
    }

    func stopOtherServer() {
        guard let port = server.portConflict else { return }
        let owners = PortOwner.find(port: port).filter { $0.pid != server.childPID }
        NSApp.activate()

        guard !owners.isEmpty else {
            let a = NSAlert()
            a.messageText = "Couldn't find what's using port \(port)"
            a.informativeText = "It may already have quit, or belong to macOS or another user. Try Start Sharing again, or choose a different port in Settings."
            a.addButton(withTitle: "Start Sharing")
            a.addButton(withTitle: "Cancel")
            if a.runModal() == .alertFirstButtonReturn { server.start() }
            return
        }

        let a = NSAlert()
        let list = owners.map { "“\($0.name)” (process \($0.pid))" }.joined(separator: ", ")
        a.messageText = "Stop \(list)?"
        var info = owners.compactMap(\.path).joined(separator: "\n")
        if owners.allSatisfy(\.isLanpad) {
            info += "\n\nIts text is already saved, so nothing is lost. LANning Pad will start sharing on port \(port) afterward."
        } else {
            a.alertStyle = .warning
            info += "\n\nThis isn't a LANning Pad server. Stopping it may lose its unsaved work."
        }
        a.informativeText = info
        a.addButton(withTitle: "Stop It")
        a.addButton(withTitle: "Cancel")
        guard a.runModal() == .alertFirstButtonReturn else { return }

        Task {
            var stillRunning: [PortOwner] = []
            for o in owners where !(await o.stop()) { stillRunning.append(o) }
            if stillRunning.isEmpty {
                server.start()
            } else {
                let e = NSAlert()
                e.messageText = "Couldn't stop " + stillRunning.map { "“\($0.name)” (process \($0.pid))" }.joined(separator: ", ")
                e.informativeText = "It may belong to another user, or it didn't quit when asked. Quit it yourself, or choose a different port in Settings."
                e.runModal()
            }
        }
    }

    func quit() { NSApp.terminate(nil) }

    var menuBarState: MenuBarIcon.State {
        if case .failed = server.state { return .error }
        guard server.isRunning, !blinkOff else { return .idle }
        return syncing ? .syncing : .connected
    }

    var menuBarImage: NSImage { MenuBarIcon.image(menuBarState) }

    /// Shown when hovering over the menu bar icon.
    var menuBarToolTip: String {
        var lines = ["LANning Pad", statusLine]
        if case .failed(let msg) = server.state { lines.append(msg) }
        if server.isRunning, settings.showDevices {
            let n = remoteDevices.filter(\.active).count
            lines.append(n == 1 ? "1 device connected" : "\(n) devices connected")
        }
        return lines.joined(separator: "\n")
    }

    /// Show the syncing icon until the pad has been quiet for a moment.
    private func showSyncing() {
        syncing = true
        syncingTimer?.invalidate()
        syncingTimer = Timer.scheduledTimer(withTimeInterval: 1.2, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.syncing = false }
        }
    }

    /// Flash the menu bar icon a few times when a new device connects.
    private func blink() {
        guard settings.blinkOnConnect, blinkTimer == nil else { return }
        var flips = 0
        blinkTimer = Timer.scheduledTimer(withTimeInterval: 0.3, repeats: true) { [weak self] t in
            MainActor.assumeIsolated {
                guard let self else { return t.invalidate() }
                flips += 1
                self.blinkOff.toggle()
                if flips >= 8 {
                    t.invalidate()
                    self.blinkTimer = nil
                    self.blinkOff = false
                }
            }
        }
    }

    func applyAppearance() {
        pad?.apply(settings.padAppearance)
    }

    func showAbout() {
        if aboutPanel == nil { aboutPanel = AboutPanel() }
        aboutPanel!.show()
    }

    /// Pad window level and Dock icon, applied at launch and whenever the settings change.
    func applyWindowSettings() {
        pad?.setFloating(settings.floatingPad)
        let policy: NSApplication.ActivationPolicy = settings.showDockIcon ? .regular : .accessory
        if NSApp.activationPolicy() != policy {
            NSApp.setActivationPolicy(policy)
            // Switching policy can drop the app's windows behind others; keep the front one up.
            NSApp.activate()
        }
    }

    func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    // MARK: Private

    private var padController: PadWindowController {
        if let pad { return pad }
        let bar = NSHostingView(rootView: PadToolbar(model: self))
        let p = PadWindowController(toolbar: bar, passwordProvider: { [weak self] in self?.settings.effectivePassword ?? "" },
                                    openLink: { [weak self] url in Browsers.open(url, with: self?.settings.browser ?? "") })
        p.setFloating(settings.floatingPad)
        p.apply(settings.padAppearance)
        pad = p
        return p
    }

    private var padMessage: String? {
        if case .failed(let msg) = server.state { return msg }
        if server.state == .starting { return "Starting…" }
        if let note = server.stopNote { return "Not sharing. \(note) Use the buttons above to start again." }
        return nil
    }

    private func serverStateChanged() {
        guard let pad else { return }
        if server.isRunning { pad.reload(port: server.port!) } else { pad.update(port: nil, message: padMessage ?? "Not sharing.") }
    }

    private func makeWindow<V: View>(_ title: String, _ view: V) -> NSWindow {
        let w = EditingWindow(contentViewController: NSHostingController(rootView: view))
        w.title = title
        w.styleMask = [.titled, .closable]
        w.isReleasedWhenClosed = false
        w.center()
        return w
    }

    private func present(_ w: NSWindow) {
        NSApp.activate()
        w.makeKeyAndOrderFront(nil)
    }
}

/// Menu-bar-only apps have no visible main menu, so standard editing shortcuts
/// (⌘C, ⌘V, ⌘Z…) never reach the pad or text fields. Route them here instead.
final class EditingWindow: NSWindow {
    /// ⌘, opens Settings from any of the app's windows, with or without a menu bar.
    static var onSettings: (() -> Void)?

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if flags == .command, event.charactersIgnoringModifiers == ",", let open = Self.onSettings {
            open()
            return true
        }
        guard flags == .command || flags == [.command, .shift] else { return super.performKeyEquivalent(with: event) }
        let action: Selector?
        switch (event.charactersIgnoringModifiers?.lowercased(), flags.contains(.shift)) {
        case ("x", false): action = #selector(NSText.cut(_:))
        case ("c", false): action = #selector(NSText.copy(_:))
        case ("v", false): action = #selector(NSText.paste(_:))
        case ("a", false): action = #selector(NSText.selectAll(_:))
        case ("z", false): action = Selector(("undo:"))
        case ("z", true): action = Selector(("redo:"))
        case ("w", false): performClose(nil); return true
        default: action = nil
        }
        if let action, NSApp.sendAction(action, to: nil, from: self) { return true }
        return super.performKeyEquivalent(with: event)
    }
}

enum LoginItem {
    static var status: SMAppService.Status { SMAppService.mainApp.status }
    static var isEnabled: Bool { status == .enabled || status == .requiresApproval }

    static func set(_ on: Bool) throws {
        if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
    }
}

extension String {
    var lowercasedFirst: String { prefix(1).lowercased() + dropFirst() }
}
