import AppKit
import SwiftUI

/// A small About window: icon, version, a link to the project, and Close.
/// It stays until closed. Opened from the menu bar while another app is in front, a panel that
/// hid on deactivation or closed on losing key vanished before it was seen.
@MainActor
final class AboutPanel: NSObject {
    private var panel: NSPanel?

    func show() {
        if panel == nil {
            let p = NSPanel(contentRect: .zero, styleMask: [.titled, .closable, .fullSizeContentView],
                            backing: .buffered, defer: false)
            p.titlebarAppearsTransparent = true
            p.titleVisibility = .hidden
            p.title = "About LANning Pad"
            p.isMovableByWindowBackground = true
            p.hidesOnDeactivate = false
            p.isReleasedWhenClosed = false
            p.contentViewController = NSHostingController(rootView: AboutView { [weak self] in self?.panel?.close() })
            panel = p
            p.center()
        }
        NSApp.activate()
        panel!.orderFrontRegardless()
        panel!.makeKey()
    }
}

struct AboutView: View {
    let close: () -> Void
    private var version: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?" }

    var body: some View {
        VStack(spacing: 10) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 96, height: 96)
                .accessibilityHidden(true)
            Text("LANning Pad").font(.title2.bold())
            Text("Version \(version)").foregroundStyle(.secondary)
            Text("A shared text pad and file handoff for devices on your network.")
                .font(.callout).multilineTextAlignment(.center).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Link("github.com/chrstphr84/LANning-Pad", destination: URL(string: "https://github.com/chrstphr84/LANning-Pad")!)
                .font(.callout)
            Button("Close", action: close)
                .keyboardShortcut(.defaultAction)
                .padding(.top, 4)
        }
        .onExitCommand(perform: close)
        .padding(.horizontal, 28)
        .padding(.top, 20)
        .padding(.bottom, 18)
        .frame(width: 300)
    }
}
