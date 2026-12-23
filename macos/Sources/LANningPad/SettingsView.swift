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
    @State private var maxPasswordTries: Int
    @State private var browseEnabled: Bool
    @State private var browseFolder: String
    @State private var browseHidden: Bool
    @State private var allowedHosts: String
    @State private var idleTimeout: Int
    @State private var maxDuration: Int
    @State private var uploadTimeout: Int
    @State private var autoRefresh: Int
    @State private var historyOn: Bool
    @State private var historyLines: Int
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
        _maxPasswordTries = State(initialValue: settings.maxPasswordTries)
        _browseEnabled = State(initialValue: settings.browseEnabled)
        _browseFolder = State(initialValue: settings.browseFolder)
        _browseHidden = State(initialValue: settings.browseHidden)
        _allowedHosts = State(initialValue: settings.allowedHosts)
        _idleTimeout = State(initialValue: settings.idleTimeoutMinutes)
        _maxDuration = State(initialValue: settings.maxDurationMinutes)
        _uploadTimeout = State(initialValue: settings.uploadTimeoutSeconds)
        _autoRefresh = State(initialValue: settings.autoRefreshMinutes)
        _historyOn = State(initialValue: settings.historyLines > 0)
        _historyLines = State(initialValue: settings.historyLines > 0 ? settings.historyLines : 1000)
    }

    private static let idleChoices = [0, 5, 15, 30, 60, 120]
    private static let durationChoices = [0, 30, 60, 120, 240, 480]
    private static let autoRefreshChoices = [0, 5, 15, 30, 60, 240]
    private static let uploadTimeoutChoices = [0, 30, 60, 120, 300]
    private static let triesChoices = [0, 3, 5, 10, 20]
    private static let historyChoices = [100, 500, 1000, 5000, 10000]
    private var historyValue: Int { historyOn ? historyLines : 0 }

    private var savedPassword: String { settings.password }
    private var dirty: Bool {
        port != settings.port || localOnly != settings.localOnly || filePath != settings.filePath
            || requirePassword != settings.requirePassword || (requirePassword && password != savedPassword)
            || maxPasswordTries != settings.maxPasswordTries
            || browseEnabled != settings.browseEnabled || browseFolder != settings.browseFolder
            || browseHidden != settings.browseHidden
            || AppSettings.hostEntries(allowedHosts) != settings.allowedHostList
            || idleTimeout != settings.idleTimeoutMinutes || maxDuration != settings.maxDurationMinutes
            || uploadTimeout != settings.uploadTimeoutSeconds
            || autoRefresh != settings.autoRefreshMinutes
            || historyValue != settings.historyLines
    }
    private var problem: String? {
        if !(1...65535).contains(port) { return "Port must be between 1 and 65535." }
        if requirePassword && password.isEmpty { return "Enter a password, or turn off “Require a password”." }
        if filePath.trimmingCharacters(in: .whitespaces).isEmpty { return "Choose a file for the pad." }
        if let bad = AppSettings.hostEntries(allowedHosts).first(where: { !AppSettings.validHostEntry($0) }) {
            return "“\(bad)” isn't a name. Enter names only, such as mymac.tail1234.ts.net, without http:// or a port."
        }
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
            AppearanceView(model: model, settings: settings).tabItem { Label("Appearance", systemImage: "paintpalette") }
            HelpView().tabItem { Label("Help", systemImage: "questionmark.circle") }
        }
        // A grouped Form scrolls, so it has no height of its own; without one the window collapses to its title bar.
        // Room between the title bar and the tab buttons.
        .padding(.top, 10)
        .frame(width: 580, height: 750)
        // Grouped forms otherwise run edge to edge in a tab view.
        .contentMargins(.horizontal, 20, for: .scrollContent)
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
                Picker("Lock out a device after", selection: $maxPasswordTries) {
                    ForEach(Self.triesChoices, id: \.self) { Text($0 == 0 ? "No limit" : "\($0) wrong passwords").tag($0) }
                }
                .disabled(!requirePassword)
            } header: {
                Text("Access")
            } footer: {
                Text("The pad uses plain HTTP: the password and text travel unencrypted. Share only on networks you trust.\n\nWith a limit, a device that enters that many different wrong passwords is locked out, even with the right password, until you let it try again: LANning Pad asks when it happens, and Locked Out in the menu lists locked devices. Retyping the same wrong password counts once, and a correct password starts the count over. This Mac is never locked out, and stopping sharing unlocks everyone. From the command line: lanpad -max-password-tries 5.")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .multilineTextAlignment(.leading)
            }
            Section {
                TextField("Also answer to", text: $allowedHosts, prompt: Text("mymac.tail1234.ts.net, *.ts.net"))
            } header: {
                Text("Other Names for This Mac")
            } footer: {
                Text("To stop websites from reading the pad, LANning Pad only answers to addresses it knows: IP addresses (including Tailscale's 100.x addresses), localhost, and this Mac's own name. If you open the pad by another name, such as a Tailscale MagicDNS name or your own DNS name, add it here. Separate names with commas; *.ts.net allows every name in that domain. From the command line: lanpad -allow-host mymac.tail1234.ts.net.")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .multilineTextAlignment(.leading)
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
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .multilineTextAlignment(.leading)
            }
            Section {
                Picker("After no activity for", selection: $idleTimeout) {
                    ForEach(Self.idleChoices, id: \.self) { Text($0 == 0 ? "Never" : ServerController.minutes($0)).tag($0) }
                }
                Picker("After sharing for", selection: $maxDuration) {
                    ForEach(Self.durationChoices, id: \.self) { Text($0 == 0 ? "Never" : ServerController.minutes($0)).tag($0) }
                }
            } header: {
                Text("Stop Sharing Automatically")
            } footer: {
                Text("Activity means editing, sharing or downloading a file, or browsing; an open pad that nobody uses doesn't count. Stopping disconnects every device. Start sharing again from the menu or the pad window.")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .multilineTextAlignment(.leading)
            }
            Section {
                Picker("Reload open pads every", selection: $autoRefresh) {
                    ForEach(Self.autoRefreshChoices + (Self.autoRefreshChoices.contains(autoRefresh) ? [] : [autoRefresh]), id: \.self) {
                        Text($0 == 0 ? "Never" : ServerController.minutes($0)).tag($0)
                    }
                }
            } header: {
                Text("Auto-Refresh")
            } footer: {
                Text("A pad page keeps the version of the page it opened with, so after you update LANning Pad, pages already open on other devices don't get the changes until they're reloaded. With a time chosen, every open pad, including the pad window here, reloads itself that often. Text is never lost: a page waits until its text is saved, no upload is in progress, and nobody has typed for 10 seconds, and it skips the reload if it can't reach this Mac. The cursor and scroll position stay where they were. From the command line: lanpad -auto-refresh 30m.")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .multilineTextAlignment(.leading)
            }
            Section {
                Picker("Drop an upload that stalls for", selection: $uploadTimeout) {
                    ForEach(Self.uploadTimeoutChoices + (Self.uploadTimeoutChoices.contains(uploadTimeout) ? [] : [uploadTimeout]), id: \.self) {
                        Text($0 == 0 ? "Never" : ServerController.seconds($0)).tag($0)
                    }
                }
            } header: {
                Text("Uploads")
            } footer: {
                Text("While a file is uploading, LANning Pad sets aside room for all of it. If the sender stops sending but keeps the connection open, for example a phone that suspends the browser mid-upload or someone holding uploads open on purpose, that room stays taken until sharing stops. With a limit, an upload that sends nothing for that long is dropped, its partial file is deleted, and the room is freed. Slow uploads that keep sending are never cut off; the sender sees the upload fail and can retry. From the command line: lanpad -upload-timeout 1m.")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .multilineTextAlignment(.leading)
            }
            Section {
                Toggle("Keep earlier versions of the pad", isOn: $historyOn)
                Picker("Keep up to", selection: $historyLines) {
                    ForEach(Self.historyChoices + (Self.historyChoices.contains(historyLines) ? [] : [historyLines]), id: \.self) {
                        Text("\($0.formatted()) lines").tag($0)
                    }
                }
                .disabled(!historyOn)
                HStack {
                    Text((settings.historyPath as NSString).abbreviatingWithTildeInPath)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Open History") { openHistory() }
                        .disabled(!FileManager.default.fileExists(atPath: settings.historyPath))
                }
            } header: {
                Text("History")
            } footer: {
                Text("Once the pad has gone 5 seconds without a change, its text is added to the end of the history file with the time. The oldest entries are dropped to stay within the limit. Like the pad, it's a plain text file only you can read. From the command line: lanpad -history-lines 5000.")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .multilineTextAlignment(.leading)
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
            Section("Window and Menu Bar") {
                Toggle("Keep the pad window on top of other apps", isOn: $settings.floatingPad)
                    .onChange(of: settings.floatingPad) { model.applyWindowSettings() }
                Toggle("Show LANning Pad in the Dock", isOn: $settings.showDockIcon)
                    .onChange(of: settings.showDockIcon) { model.applyWindowSettings() }
                Toggle("Show connected devices (IP address, hostname, MAC)", isOn: $settings.showDevices)
                Picker("Open in Browser uses", selection: $settings.browser) {
                    Text(Browsers.defaultName.map { "Default Browser (\($0))" } ?? "Default Browser").tag("")
                    Divider()
                    ForEach(Browsers.installed, id: \.bundleID) { b in Text(b.name).tag(b.bundleID) }
                    if !settings.browser.isEmpty, !Browsers.installed.contains(where: { $0.bundleID == settings.browser }) {
                        Text("\(settings.browser) (not found)").tag(settings.browser)
                    }
                }
            }
            Section {
                HStack {
                    Text(model.updater.statusText).foregroundStyle(.secondary)
                    Spacer()
                    Button("Check Now") { model.checkForUpdates() }
                        .disabled(model.updater.status == .checking || model.updater.status == .downloading)
                }
            } header: {
                Text("Updates")
            } footer: {
                Text("LANning Pad checks for a new version once a day and asks before installing it.")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .multilineTextAlignment(.leading)
            }
            Section {
                ShortcutRecorder(title: "Show Pad", shortcut: $settings.shortcut)
            } header: {
                Text("Shortcut")
            } footer: {
                Text("Click the field, then press keys: a combination such as ⌃⌥⌘L, or modifier keys alone. The menu beside it sets how the shortcut triggers. Shortcuts other than a plain press need Input Monitoring. Esc or ↺ reverts; Delete or ⓧ clears.")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .multilineTextAlignment(.leading)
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
        settings.maxPasswordTries = maxPasswordTries
        settings.browseEnabled = browseEnabled
        settings.browseFolder = browseFolder
        settings.browseHidden = browseHidden
        settings.allowedHosts = AppSettings.hostEntries(allowedHosts).joined(separator: ", ")
        settings.idleTimeoutMinutes = idleTimeout
        settings.maxDurationMinutes = maxDuration
        settings.uploadTimeoutSeconds = uploadTimeout
        settings.autoRefreshMinutes = autoRefresh
        settings.historyLines = historyValue
        model.applyServerSettings()
    }

    private func openHistory() {
        NSWorkspace.shared.open(URL(fileURLWithPath: settings.historyPath))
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
