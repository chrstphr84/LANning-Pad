import SwiftUI

/// The menu bar item's actions, repeated in the pad window. On a notched MacBook
/// with a full menu bar, macOS hides the newest status items behind the notch and
/// gives the app no way to tell, so the window must not depend on the menu.
struct PadToolbar: View {
    @Bindable var model: AppModel
    @State private var copied = false

    var body: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(model.server.isRunning ? Color.green : Color.secondary.opacity(0.5))
                .frame(width: 7, height: 7)
                .accessibilityHidden(true)
            Text(model.statusLine)
                .font(.callout)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
                .help(model.statusLine)
            Spacer(minLength: 8)

            if model.settings.showDevices && model.server.isRunning {
                DevicesButton(model: model)
            }

            if let port = model.server.portConflict {
                Button("Stop Other Server…") { model.stopOtherServer() }
                    .help("Stop whatever is using port \(port), then start sharing")
            } else {
                Button(model.server.isActive ? "Stop Sharing" : "Start Sharing") { model.toggleSharing() }
            }

            Button {
                model.copyLANLink()
                copied = true
                Task { try? await Task.sleep(for: .seconds(1.5)); copied = false }
            } label: {
                Image(systemName: copied ? "checkmark" : "link")
            }
            .disabled(model.lanURL == nil)
            .help(copied ? "Copied" : "Copy LAN Link")
            .accessibilityLabel("Copy LAN Link")

            Button { model.openInBrowser() } label: { Image(systemName: "safari") }
                .disabled(!model.server.isRunning)
                .help("Open in Browser")
                .accessibilityLabel("Open in Browser")

            Button { model.showQR() } label: { Image(systemName: "qrcode") }
                .help("Show QR Code")
                .accessibilityLabel("Show QR Code")

            Menu {
                Button("Open in Browser") { model.openInBrowser() }
                    .disabled(!model.server.isRunning)
                if model.server.browsing != nil {
                    Button("Open Browse Page") { model.openBrowsePage() }
                }
                if model.network.addresses.count > 1 && model.server.isRunning {
                    Picker("Share Address", selection: model.preferredInterfaceBinding) {
                        ForEach(model.network.addresses) { a in Text(a.label).tag(Optional(a.interface)) }
                    }
                }
                Divider()
                Button("About LANning Pad") { model.showAbout() }
                Button("Check for Updates…") { model.checkForUpdates() }
                Button("Settings…") { model.showSettings() }
                Button("Quit LANning Pad") { model.quit() }
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .menuIndicator(.hidden)
            .fixedSize()
            .help("More")
            .accessibilityLabel("More")
        }
        .controlSize(.small)
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(.bar)
        .overlay(alignment: .bottom) { Divider() }
    }
}

/// A device count in the toolbar; click for each device's address, hostname and MAC.
struct DevicesButton: View {
    let model: AppModel
    @State private var open = false

    var body: some View {
        let devices = model.remoteDevices
        let connected = devices.filter(\.active).count
        Button { open.toggle() } label: {
            Label("\(connected)", systemImage: connected > 0 ? "laptopcomputer.and.iphone" : "laptopcomputer")
                .labelStyle(.titleAndIcon)
                .monospacedDigit()
        }
        .help(connected == 1 ? "1 other device connected" : "\(connected) other devices connected")
        .accessibilityLabel("Devices, \(connected) connected")
        .popover(isPresented: $open, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 10) {
                Text("Devices").font(.headline)
                if devices.isEmpty {
                    Text("No other device has opened the pad yet.").foregroundStyle(.secondary)
                }
                ForEach(devices) { d in
                    VStack(alignment: .leading, spacing: 2) {
                        HStack {
                            Circle().fill(d.active ? Color.green : Color.secondary.opacity(0.4)).frame(width: 7, height: 7)
                            Text(d.device).fontWeight(.medium)
                            Spacer()
                            Text(d.seen).font(.caption).foregroundStyle(.secondary)
                        }
                        Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 2) {
                            row("IP", d.ip)
                            if let h = d.hostname { row("Hostname", h) }
                            if let m = d.mac { row("MAC", m) }
                        }
                        .font(.callout)
                        .padding(.leading, 15)
                    }
                }
                Text("Hostname and MAC appear when the network provides them. Phones often use a private MAC address per network.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            .padding(14)
            .frame(width: 330)
        }
    }

    private func row(_ label: String, _ value: String) -> some View {
        GridRow {
            Text(label).foregroundStyle(.secondary)
            Text(value).textSelection(.enabled).font(.callout.monospaced())
        }
    }
}
