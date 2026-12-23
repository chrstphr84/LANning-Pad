import SwiftUI

/// Settings › Help: the essentials, with links to the full manual.
struct HelpView: View {
    private static let repo = "https://github.com/chrstphr84/LANning-Pad"

    var body: some View {
        Form {
            Section("Getting Started") {
                topic("Share", "Start Sharing, then open the address shown in the pad window (or scan Show QR Code) on your other device. Everyone sees and edits the same text. It's saved on this Mac.")
                topic("Files", "Drop files on the pad, or use Add files…, on any device. They appear under Shared files for every device to download, and are removed after 24 hours. Remove All, or Select and tick several, removes them in one go. Settings › Sharing › Uploads can drop an upload that stalls.")
                topic("Browse Folder", "Settings › Sharing can list one folder read-only, with downloads, at /browse/.")
                topic("Auto-refresh", "Settings › Sharing › Auto-Refresh reloads open pads on other devices on a timer, so they pick up changes after an update. A page waits until its text is saved and nobody is typing.")
                topic("Links", "Web addresses in the pad are underlined. ⌘-click one, or right-click it and choose Open Link, to open it in the browser set in Settings › General. A plain click still edits it.")
            }
            Section("Keeping It Private") {
                topic("Password", "Turn on Require a password so only people who know it can open the pad. The pad uses plain HTTP, so share only on networks you trust.")
                topic("Wrong passwords", "Settings › Sharing can lock out a device after a number of different wrong passwords. LANning Pad asks whether to let it try again, and Locked Out in the menu unlocks it later.")
                topic("Other names", "Websites can't read or change the pad. It answers only to IP addresses, localhost and this Mac's name. To open it by another name, such as a Tailscale name, add it in Settings › Sharing › Other Names for This Mac.")
                topic("This Mac only", "Limits the pad to this Mac, for example while traveling.")
                topic("Stop automatically", "Settings › Sharing can stop sharing after a period with no activity, or after a set time.")
                topic("Devices", "The toolbar's device count and the menu list every device that has opened the pad, with its address.")
            }
            Section("History") {
                topic("Earlier text", "Once the pad has gone 5 seconds without a change, its text is added to ~/.lanpad-history.txt with the time, so overwritten text can be found again. Settings › Sharing › History sets the limit or turns it off.")
            }
            Section("Appearance") {
                topic("Pad window", "Settings › Appearance sets light or dark, colors, transparency and high contrast for the pad window on this Mac, and shows what each menu bar icon means. Other devices keep their browser's look.")
            }
            Section("Shortcut") {
                topic("Show Pad", "Settings › General. A plain key combination works right away. Double-tap, triple-tap, long press, modifier-only and left/right shortcuts need Input Monitoring. If the app in front beeps at each press, click ⓘ under the field, then Stop the Sound…, which asks for Accessibility so the shortcut's key presses don't reach it. After updating the app, if such a shortcut stops working, remove LANning Pad in System Settings › Privacy & Security › Input Monitoring and allow it again.")
            }
            Section("Updates") {
                topic("Check for Updates", "In the menu, or Settings › General. The app also checks once a day on its own. Installs the new version over this one and reopens it, after checking it's signed like this copy. After an update, a shortcut that needs Input Monitoring may need it allowed again.")
            }
            Section("Command Line") {
                topic("lanpad", "The same server without the app: run lanpad --help in Terminal for every option. The app and lanpad shouldn't use the same port at once.")
            }
            Section {
                HStack {
                    Link("Manual", destination: URL(string: Self.repo + "/blob/main/MANUAL.md")!)
                    Spacer()
                    Link("What's New", destination: URL(string: Self.repo + "/blob/main/CHANGELOG.md")!)
                    Spacer()
                    Link("Report a Problem", destination: URL(string: Self.repo + "/issues")!)
                }
            }
        }
        .formStyle(.grouped)
    }

    private func topic(_ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).fontWeight(.semibold)
            Text(text).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 2)
    }
}
