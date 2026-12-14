import AppKit
import ServiceManagement
import SwiftUI

struct SettingsView: View {
    let model: AppModel
    @Bindable var settings: AppSettings

    // Server settings are edited as a draft and applied together, since applying restarts sharing.
    @State private var port: Int
    @State private var localOnly: Bool
    @State private var filePath: String
    @State private var requirePassword: Bool
    @State private var password: String
    @State private var browseEnabled: Bool
    @State private var browseFolder: String
    @State private var browseHidden: Bool
    @State private var loginOn = LoginItem.isEnabled
    @State private var loginNote: String?

    init(model: AppModel, settings: AppSettings) {
        self.model = model
        self.settings = settings
        _port = State(initialValue: settings.port)
        _localOnly = State(initialValue: settings.localOnly)
        _filePath = State(initialValue: settings.filePath)
        _requirePassword = State(initialValue: settings.requirePassword)
        _password = State(initialValue: settings.password)
        _browseEnabled = State(initialValue: settings.browseEnabled)
        _browseFolder = State(initialValue: settings.browseFolder)
        _browseHidden = State(initialValue: settings.browseHidden)
    }

    private var savedPassword: String { settings.password }
    private var dirty: Bool {
        port != settings.port || localOnly != settings.localOnly || filePath != settings.filePath
            || requirePassword != settings.requirePassword || (requirePassword && password != savedPassword)
            || browseEnabled != settings.browseEnabled || browseFolder != settings.browseFolder
            || browseHidden != settings.browseHidden
    }
    private var problem: String? {
        if !(1...65535).contains(port) { return "Port must be between 1 and 65535." }
        if requirePassword && password.isEmpty { return "Enter a password, or turn off “Require a password”." }
        if filePath.trimmingCharacters(in: .whitespaces).isEmpty { return "Choose a file for the pad." }
        if browseEnabled {
            if browseFolder.isEmpty { return "Choose a folder to share, or turn off “Share a folder”." }
            var isDir: ObjCBool = false
            let path = (browseFolder as NSString).expandingTildeInPath
            if !FileManager.default.fileExists(atPath: path, isDirectory: &isDir) || !isDir.boolValue {
                return "The shared folder doesn't exist. Choose another one."
            }
        }
        return nil
    }

    var body: some View {
        TabView {
            sharingTab.tabItem { Label("Sharing", systemImage: "antenna.radiowaves.left.and.right") }
            generalTab.tabItem { Label("General", systemImage: "gearshape") }
        }
        // A grouped Form scrolls, so it has no height of its own; without one the window collapses to its title bar.
        .frame(width: 500, height: 720)
        .onAppear(perform: refreshLoginNote)
    }

    private var sharingTab: some View {
        Form {
            Section("Sharing") {
                TextField("Port", value: $port, format: .number.grouping(.never))
                Toggle("This Mac only (don't share on the network)", isOn: $localOnly)
                HStack {
                    TextField("Pad file", text: $filePath)
                    Button("Choose…", action: chooseFile)
                }
            }
            Section {
                Toggle("Require a password", isOn: $requirePassword)
                SecureField("Password", text: $password)
                    .disabled(!requirePassword)
            } header: {
                Text("Access")
            } footer: {
                Text("The pad uses plain HTTP: the password and text travel unencrypted. Share only on networks you trust.")
                    .foregroundStyle(.secondary)
            }
            Section {
                Toggle("Share a folder (read-only)", isOn: $browseEnabled)
                HStack {
                    Text(browseFolder.isEmpty ? "No folder chosen" : browseFolder)
                        .foregroundStyle(browseFolder.isEmpty ? .secondary : .primary)
                        .lineLimit(1).truncationMode(.middle)
                        .help(browseFolder)
                    Spacer()
                    Button("Choose…", action: chooseFolder)
                }
                Toggle("Include hidden files", isOn: $browseHidden)
                    .disabled(!browseEnabled)
            } header: {
                Text("Browse Folder")
            } footer: {
                Text("Anyone who can open the pad can list and download everything in this folder and its subfolders. Nothing outside it is reachable, and nobody can change files in it. Files dropped on the pad still go to Shared files, not here.")
                    .foregroundStyle(.secondary)
            }
            HStack {
                if let problem { Text(problem).foregroundStyle(.red).font(.callout) }
                Spacer()
                Button(model.server.isActive ? "Apply and Restart Sharing" : "Apply", action: apply)
                    .disabled(!dirty || problem != nil)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .formStyle(.grouped)
    }

    private var generalTab: some View {
        Form {
            Section("App") {
                Toggle("Start sharing when the app opens", isOn: $settings.startSharingAtLaunch)
                Toggle("Show the pad window when the app opens", isOn: $settings.showPadAtLaunch)
                Toggle("Start at login", isOn: Binding(get: { loginOn }, set: setLogin))
                if let loginNote {
                    HStack {
                        Text(loginNote).font(.callout).foregroundStyle(.secondary)
                        if LoginItem.status == .requiresApproval {
                            Button("Open Login Items") { SMAppService.openSystemSettingsLoginItems() }
                        }
                    }
                }
            }
            Section {
                LabeledContent("Show Pad") {
                    ShortcutRecorder(shortcut: $settings.shortcut)
                }
            } header: {
                Text("Shortcut")
            } footer: {
                Text("Click the shortcut, then press keys: a combination such as ⌃⌥⌘L, or modifier keys alone. Choose how to trigger it from the menu: press, double-tap, triple-tap or long press. Esc cancels, Delete clears.")
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }

    private func apply() {
        settings.port = port
        settings.localOnly = localOnly
        settings.filePath = filePath
        settings.requirePassword = requirePassword
        if requirePassword { settings.password = password }
        settings.browseEnabled = browseEnabled
        settings.browseFolder = browseFolder
        settings.browseHidden = browseHidden
        model.applyServerSettings()
    }

    private func chooseFile() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.showsHiddenFiles = true
        panel.directoryURL = URL(fileURLWithPath: (filePath as NSString).expandingTildeInPath).deletingLastPathComponent()
        panel.message = "Choose the text file the pad is saved to. To start a new one, type a new path in the field instead."
        if panel.runModal() == .OK, let url = panel.url {
            filePath = (url.path as NSString).abbreviatingWithTildeInPath
        }
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.prompt = "Share Folder"
        panel.message = "Choose a folder to share read-only on the Browse page."
        if !browseFolder.isEmpty { panel.directoryURL = URL(fileURLWithPath: (browseFolder as NSString).expandingTildeInPath) }
        if panel.runModal() == .OK, let url = panel.url {
            browseFolder = (url.path as NSString).abbreviatingWithTildeInPath
            browseEnabled = true
        }
    }

    private func setLogin(_ on: Bool) {
        do {
            try LoginItem.set(on)
        } catch {
            loginNote = "Couldn't change the login item: \(error.localizedDescription)"
        }
        loginOn = LoginItem.isEnabled
        refreshLoginNote()
    }

    private func refreshLoginNote() {
        if LoginItem.status == .requiresApproval {
            loginNote = "Approve LANning Pad in System Settings › General › Login Items."
        } else if loginNote?.hasPrefix("Couldn't") != true {
            loginNote = nil
        }
    }
}
