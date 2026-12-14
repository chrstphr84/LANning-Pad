import AppKit
import Observation
import ServiceManagement
import SwiftUI

@MainActor @Observable
final class AppModel {
    let settings = AppSettings()
    let network = NetworkMonitor()
    let server: ServerController

    @ObservationIgnored private var pad: PadWindowController?
    @ObservationIgnored private var qrWindow: NSWindow?
    @ObservationIgnored private var settingsWindow: NSWindow?

    init() {
        server = ServerController(settings: settings)
        server.onStateChange = { [weak self] in self?.serverStateChanged() }
        ShortcutMonitor.shared.action = { [weak self] in self?.showPad() }
    }

    func launch() {
        ShortcutMonitor.shared.register(settings.shortcut)
        if settings.startSharingAtLaunch { server.start() }
        if settings.showPadAtLaunch { showPad() }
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
        case .stopped: return "Not sharing"
        case .starting: return "Starting…"
        case .failed: return "Not sharing — couldn't start"
        case .running(let port, true, _): return "Sharing on this Mac only · port \(port)"
        case .running(let port, false, _):
            return selectedAddress.map { "Sharing at \($0.ip):\(port)" } ?? "Sharing on port \(port)"
        }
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
        NSWorkspace.shared.open(url)
    }

    func openBrowsePage() {
        guard server.browsing != nil, let port = server.port,
              let url = URL(string: "http://localhost:\(port)/browse/") else { return }
        NSWorkspace.shared.open(url)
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

    // MARK: Private

    private var padController: PadWindowController {
        if let pad { return pad }
        let bar = NSHostingView(rootView: PadToolbar(model: self))
        let p = PadWindowController(toolbar: bar, passwordProvider: { [weak self] in self?.settings.effectivePassword ?? "" })
        pad = p
        return p
    }

    private var padMessage: String? {
        if case .failed(let msg) = server.state { return msg }
        if server.state == .starting { return "Starting…" }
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
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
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
