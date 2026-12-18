import AppKit
import SwiftUI

@main
struct LANningPadApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        MenuBarExtra {
            MenuContent(model: delegate.model)
        } label: {
            // Cables unplugged while stopped, plugged in while sharing; see MenuBarIcon.
            Image(nsImage: delegate.model.menuBarImage)
                .accessibilityLabel(delegate.model.statusLine)
                .help(delegate.model.menuBarToolTip)
        }
        // The app menu, shown when the Dock icon is on: our About and Settings, with ⌘,.
        .commands {
            CommandGroup(replacing: .appInfo) {
                Button("About LANning Pad") { delegate.model.showAbout() }
                Button("Check for Updates…") { delegate.model.checkForUpdates() }
            }
            CommandGroup(replacing: .appSettings) {
                Button("Settings…") { delegate.model.showSettings() }
                    .keyboardShortcut(",")
            }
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
        if model.settings.showDevices && model.server.isRunning {
            DevicesMenu(model: model)
        }
        if !model.server.lockedOut.isEmpty {
            Menu("Locked Out (\(model.server.lockedOut.count))") {
                Text("Too many wrong passwords. Unlock to let a device try again.")
                ForEach(model.server.lockedOut, id: \.self) { ip in
                    Button("Unlock \(ip)") { model.server.unlock(ip) }
                }
                if model.server.lockedOut.count > 1 {
                    Divider()
                    Button("Unlock All") { model.server.unlock("all") }
                }
            }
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
        Button("About LANning Pad") { model.showAbout() }
        Button("Check for Updates…") { model.checkForUpdates() }
        Button("Settings…") { model.showSettings() }
            .keyboardShortcut(",")
        Button("Quit LANning Pad") { model.quit() }
            .keyboardShortcut("q")
    }
}

/// "Devices: 2" with a submenu per device: name, hostname, MAC, when it was seen, Copy IP.
struct DevicesMenu: View {
    let model: AppModel

    var body: some View {
        let devices = model.remoteDevices
        if devices.isEmpty {
            Text("No other devices yet")
        } else {
            Menu("Devices (\(devices.filter(\.active).count) connected)") {
                ForEach(devices) { d in
                    Menu(d.title) {
                        Text(d.seen)
                        if let h = d.hostname { Text("Hostname: \(h)") }
                        if let m = d.mac { Text("MAC: \(m)") }
                        Divider()
                        Button("Copy IP Address") { model.copy(d.ip) }
                        if let h = d.hostname { Button("Copy Hostname") { model.copy(h) } }
                        if let m = d.mac { Button("Copy MAC Address") { model.copy(m) } }
                    }
                }
            }
        }
    }
}
