import Foundation
import Observation
import ShortcutCore

/// Host settings, stored locally. The password is kept in its own owner-only file, not in defaults.
@MainActor @Observable
final class AppSettings {
    private let d = UserDefaults.standard

    var port: Int { didSet { d.set(port, forKey: "port") } }
    var localOnly: Bool { didSet { d.set(localOnly, forKey: "localOnly") } }
    var filePath: String { didSet { d.set(filePath, forKey: "filePath") } }
    var requirePassword: Bool { didSet { d.set(requirePassword, forKey: "requirePassword") } }
    /// Different wrong passwords before a device is locked out (lanpad -max-password-tries; 0 = no limit).
    var maxPasswordTries: Int { didSet { d.set(maxPasswordTries, forKey: "maxPasswordTries") } }
    var startSharingAtLaunch: Bool { didSet { d.set(startSharingAtLaunch, forKey: "startSharingAtLaunch") } }
    var showPadAtLaunch: Bool { didSet { d.set(showPadAtLaunch, forKey: "showPadAtLaunch") } }
    var browseEnabled: Bool { didSet { d.set(browseEnabled, forKey: "browseEnabled") } }
    var browseFolder: String { didSet { d.set(browseFolder, forKey: "browseFolder") } }
    var browseHidden: Bool { didSet { d.set(browseHidden, forKey: "browseHidden") } }
    /// Minutes with nothing edited, shared or downloaded before sharing stops (0 = never).
    var idleTimeoutMinutes: Int { didSet { d.set(idleTimeoutMinutes, forKey: "idleTimeoutMinutes") } }
    /// Seconds an upload may send nothing before it's dropped (lanpad -upload-timeout; 0 = never).
    var uploadTimeoutSeconds: Int { didSet { d.set(uploadTimeoutSeconds, forKey: "uploadTimeoutSeconds") } }
    /// Minutes between reloads of open pad pages (lanpad -auto-refresh; 0 = never).
    var autoRefreshMinutes: Int { didSet { d.set(autoRefreshMinutes, forKey: "autoRefreshMinutes") } }
    /// Minutes after starting before sharing stops (0 = never).
    var maxDurationMinutes: Int { didSet { d.set(maxDurationMinutes, forKey: "maxDurationMinutes") } }
    /// Extra names the server answers to (lanpad -allow-host), separated by commas or spaces.
    var allowedHosts: String { didSet { d.set(allowedHosts, forKey: "allowedHosts") } }
    var showDevices: Bool { didSet { d.set(showDevices, forKey: "showDevices") } }
    /// Most lines ~/.lanpad-history.txt keeps (0 = no history).
    var historyLines: Int { didSet { d.set(historyLines, forKey: "historyLines") } }
    var floatingPad: Bool { didSet { d.set(floatingPad, forKey: "floatingPad") } }
    var showDockIcon: Bool { didSet { d.set(showDockIcon, forKey: "showDockIcon") } }
    /// Bundle ID of the browser for Open in Browser; empty = the system default.
    var browser: String { didSet { d.set(browser, forKey: "browser") } }
    // Pad window appearance (see PadAppearance).
    var appearanceMode: String { didSet { d.set(appearanceMode, forKey: "appearanceMode") } }
    var customBackground: Bool { didSet { d.set(customBackground, forKey: "customBackground") } }
    var backgroundColor: String { didSet { d.set(backgroundColor, forKey: "backgroundColor") } }
    /// 0 (solid) to 0.9: how much of what's behind shows through the pad.
    var transparency: Double { didSet { d.set(transparency, forKey: "transparency") } }
    /// 0 (off) to 1: how strongly what's behind a see-through pad is blurred.
    var blur: Double { didSet { d.set(blur, forKey: "blurAmount") } }
    var customText: Bool { didSet { d.set(customText, forKey: "customText") } }
    var textColor: String { didSet { d.set(textColor, forKey: "textColor") } }
    var highContrast: Bool { didSet { d.set(highContrast, forKey: "highContrast") } }
    var blinkOnConnect: Bool { didSet { d.set(blinkOnConnect, forKey: "blinkOnConnect") } }

    var padAppearance: PadAppearance {
        PadAppearance(mode: PadAppearance.Mode(rawValue: appearanceMode) ?? .system,
                      customBackground: customBackground, background: backgroundColor,
                      transparency: min(max(transparency, 0), PadAppearance.maxTransparency), blur: min(max(blur, 0), 1),
                      customText: customText, text: textColor, highContrast: highContrast)
    }

    func resetAppearance() {
        let def = PadAppearance()
        appearanceMode = def.mode.rawValue
        customBackground = def.customBackground
        backgroundColor = def.background
        transparency = def.transparency
        blur = def.blur
        customText = def.customText
        textColor = def.text
        highContrast = def.highContrast
    }

    /// BSD name (en0, en7, utun3…) of the interface whose address goes in links and QR codes.
    var preferredInterface: String? { didSet { d.set(preferredInterface, forKey: "preferredInterface") } }
    /// The Show Pad shortcut. Saved as "shortcut"; "hotKey" is the pre-0.8.0 format, read once.
    var shortcut: Shortcut? {
        didSet { d.set(shortcut.flatMap { try? JSONEncoder().encode($0) } ?? Data(), forKey: "shortcut") }
    }

    init() {
        // 0.10–0.11 stored opacity (0.3–1) instead; carry it over once. Before registering
        // defaults, or "transparency" would always look set.
        if d.object(forKey: "transparency") == nil, d.object(forKey: "backgroundOpacity") != nil {
            d.set(1 - d.double(forKey: "backgroundOpacity"), forKey: "transparency")
            d.removeObject(forKey: "backgroundOpacity")
        }
        // Blur was on/off before 0.13.0; "on" becomes a medium amount.
        if d.object(forKey: "blurAmount") == nil, let on = d.object(forKey: "blur") as? Bool {
            d.set(on ? 0.5 : 0, forKey: "blurAmount")
            d.removeObject(forKey: "blur")
        }
        d.register(defaults: [
            "port": 8001,
            "localOnly": false,
            "filePath": "~/.lanpad.txt",
            "requirePassword": false,
            "maxPasswordTries": 0,
            "startSharingAtLaunch": true,
            "showPadAtLaunch": true,
            "browseEnabled": false,
            "browseHidden": false,
            "idleTimeoutMinutes": 0,
            "maxDurationMinutes": 0,
            "uploadTimeoutSeconds": 0,
            "autoRefreshMinutes": 0,
            "allowedHosts": "",
            "showDevices": true,
            "historyLines": 1000,
            "floatingPad": false,
            "showDockIcon": false,
            "browser": "",
            "appearanceMode": "system",
            "customBackground": false,
            "backgroundColor": PadAppearance().background,
            "transparency": 0.0,
            "blurAmount": 0.0,
            "customText": false,
            "textColor": PadAppearance().text,
            "highContrast": false,
            "blinkOnConnect": true,
        ])
        port = d.integer(forKey: "port")
        localOnly = d.bool(forKey: "localOnly")
        filePath = d.string(forKey: "filePath") ?? "~/.lanpad.txt"
        requirePassword = d.bool(forKey: "requirePassword")
        maxPasswordTries = d.integer(forKey: "maxPasswordTries")
        startSharingAtLaunch = d.bool(forKey: "startSharingAtLaunch")
        showPadAtLaunch = d.bool(forKey: "showPadAtLaunch")
        browseEnabled = d.bool(forKey: "browseEnabled")
        browseFolder = d.string(forKey: "browseFolder") ?? ""
        browseHidden = d.bool(forKey: "browseHidden")
        preferredInterface = d.string(forKey: "preferredInterface")
        idleTimeoutMinutes = d.integer(forKey: "idleTimeoutMinutes")
        maxDurationMinutes = d.integer(forKey: "maxDurationMinutes")
        uploadTimeoutSeconds = d.integer(forKey: "uploadTimeoutSeconds")
        autoRefreshMinutes = d.integer(forKey: "autoRefreshMinutes")
        allowedHosts = d.string(forKey: "allowedHosts") ?? ""
        showDevices = d.bool(forKey: "showDevices")
        historyLines = d.integer(forKey: "historyLines")
        floatingPad = d.bool(forKey: "floatingPad")
        showDockIcon = d.bool(forKey: "showDockIcon")
        browser = d.string(forKey: "browser") ?? ""
        appearanceMode = d.string(forKey: "appearanceMode") ?? "system"
        customBackground = d.bool(forKey: "customBackground")
        backgroundColor = d.string(forKey: "backgroundColor") ?? PadAppearance().background
        transparency = d.double(forKey: "transparency")
        blur = d.double(forKey: "blurAmount")
        customText = d.bool(forKey: "customText")
        textColor = d.string(forKey: "textColor") ?? PadAppearance().text
        highContrast = d.bool(forKey: "highContrast")
        d.removeObject(forKey: "menuBarIconStyle") // replaced by one icon with status states in 0.12.0
        blinkOnConnect = d.bool(forKey: "blinkOnConnect")
        if let data = d.data(forKey: "shortcut") {
            shortcut = try? JSONDecoder().decode(Shortcut.self, from: data) // empty data = cleared
        } else if d.object(forKey: "hotKey") != nil {
            shortcut = d.data(forKey: "hotKey").flatMap(Shortcut.migrating(legacy:))
            // didSet doesn't run in init, so save the converted value before dropping the old one.
            d.set(shortcut.flatMap { try? JSONEncoder().encode($0) } ?? Data(), forKey: "shortcut")
            d.removeObject(forKey: "hotKey")
        } else {
            shortcut = .defaultShowPad
        }
    }

    /// allowedHosts split into entries, as passed to -allow-host.
    var allowedHostList: [String] { Self.hostEntries(allowedHosts) }

    static func hostEntries(_ s: String) -> [String] {
        s.split(whereSeparator: { $0 == "," || $0.isWhitespace }).map(String.init)
    }

    /// Mirrors the server's check, so a typo is caught in Settings instead of failing to start.
    static func validHostEntry(_ e: String) -> Bool {
        var name = e.lowercased()
        if name == "*" { return true }
        if name.hasPrefix("*.") { name.removeFirst(2) }
        if name.hasSuffix(".") { name.removeLast() }
        guard !name.isEmpty, name.count <= 253 else { return false }
        return name.split(separator: ".", omittingEmptySubsequences: false).allSatisfy { label in
            !label.isEmpty && label.count <= 63
                && label.allSatisfy { ("a"..."z").contains($0) || ("0"..."9").contains($0) || $0 == "-" || $0 == "_" }
        }
    }

    var expandedFilePath: String { (filePath as NSString).expandingTildeInPath }
    /// Where earlier versions of the pad are kept. Not in the UI; `defaults write … historyFile` changes it.
    var historyPath: String {
        ((d.string(forKey: "historyFile") ?? "~/.lanpad-history.txt") as NSString).expandingTildeInPath
    }
    var expandedBrowseFolder: String { (browseFolder as NSString).expandingTildeInPath }
    /// The folder the server should share, or nil when browsing is off.
    var activeBrowseFolder: String? { browseEnabled && !browseFolder.isEmpty ? expandedBrowseFolder : nil }

    var password: String {
        get { PasswordFile.read() }
        set { PasswordFile.write(newValue) }
    }

    /// The password the server should enforce, or "" for none.
    var effectivePassword: String { requirePassword ? password : "" }
}

/// The server password, in ~/Library/Application Support/LANning Pad/password (mode 0600).
///
/// Not the Keychain: an ad-hoc-signed app gets a new code identity on every build, so macOS
/// would block on an access prompt after each update. The password guards text that is
/// itself stored as a plain owner-only file, so an owner-only file matches that protection.
enum PasswordFile {
    private static var url: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("LANning Pad", isDirectory: true)
            .appendingPathComponent("password")
    }

    static func read() -> String {
        (try? String(contentsOf: url, encoding: .utf8)) ?? ""
    }

    static func write(_ value: String) {
        let fm = FileManager.default
        if value.isEmpty { try? fm.removeItem(at: url); return }
        let dir = url.deletingLastPathComponent()
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        fm.createFile(atPath: url.path, contents: Data(value.utf8), attributes: [.posixPermissions: 0o600])
        try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
}
