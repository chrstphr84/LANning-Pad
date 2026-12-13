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
