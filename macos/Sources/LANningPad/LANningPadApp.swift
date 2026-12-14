import AppKit
import SwiftUI

@main
struct LANningPadApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        MenuBarExtra {
            MenuContent(model: delegate.model)
        } label: {
            // Distinct symbols so running vs. stopped is visible at a glance.
            Image(systemName: delegate.model.server.isRunning
                  ? "antenna.radiowaves.left.and.right"
                  : "antenna.radiowaves.left.and.right.slash")
                .accessibilityLabel(delegate.model.statusLine)
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let model = AppModel()

    func applicationDidFinishLaunching(_ notification: Notification) {
        model.launch()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        model.showPad()
        return false
    }

    func applicationWillTerminate(_ notification: Notification) {
        model.server.stopAndWait()
    }
}

struct MenuContent: View {
    @Bindable var model: AppModel

    var body: some View {
        Text(model.statusLine)
        if case .failed(let msg) = model.server.state {
            Text(msg)
        }
        if let folder = model.server.browsing {
            Text("Browse Folder: \((folder as NSString).lastPathComponent) (read-only)")
        }
        Divider()
        Button("Show Pad" + (model.settings.shortcut.map { "  \($0.summary)" } ?? "")) { model.showPad() }
        Button("Open in Browser") { model.openInBrowser() }
            .disabled(!model.server.isRunning)
        if model.server.browsing != nil {
            Button("Open Browse Page") { model.openBrowsePage() }
        }
        Divider()
        Button("Copy LAN Link") { model.copyLANLink() }
            .disabled(model.lanURL == nil)
        Button("Show QR Code…") { model.showQR() }
        if model.network.addresses.count > 1 && model.server.isRunning {
            Picker("Share Address", selection: model.preferredInterfaceBinding) {
                ForEach(model.network.addresses) { a in Text(a.label).tag(Optional(a.interface)) }
            }
        }
        Divider()
        Button(model.server.isActive ? "Stop Sharing" : "Start Sharing") { model.toggleSharing() }
        if let port = model.server.portConflict {
            Button("Stop Other Server on Port \(port)…") { model.stopOtherServer() }
        }
        Divider()
        Button("Settings…") { model.showSettings() }
            .keyboardShortcut(",")
        Button("Quit LANning Pad") { model.quit() }
            .keyboardShortcut("q")
    }
}
