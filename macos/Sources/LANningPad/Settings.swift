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
    var startSharingAtLaunch: Bool { didSet { d.set(startSharingAtLaunch, forKey: "startSharingAtLaunch") } }
    var showPadAtLaunch: Bool { didSet { d.set(showPadAtLaunch, forKey: "showPadAtLaunch") } }
    var browseEnabled: Bool { didSet { d.set(browseEnabled, forKey: "browseEnabled") } }
    var browseFolder: String { didSet { d.set(browseFolder, forKey: "browseFolder") } }
    var browseHidden: Bool { didSet { d.set(browseHidden, forKey: "browseHidden") } }
    /// Minutes with nothing edited, shared or downloaded before sharing stops (0 = never).
    var idleTimeoutMinutes: Int { didSet { d.set(idleTimeoutMinutes, forKey: "idleTimeoutMinutes") } }
    /// Minutes after starting before sharing stops (0 = never).
    var maxDurationMinutes: Int { didSet { d.set(maxDurationMinutes, forKey: "maxDurationMinutes") } }
    var showDevices: Bool { didSet { d.set(showDevices, forKey: "showDevices") } }
    var floatingPad: Bool { didSet { d.set(floatingPad, forKey: "floatingPad") } }
    var showDockIcon: Bool { didSet { d.set(showDockIcon, forKey: "showDockIcon") } }
    // Pad window appearance (see PadAppearance).
    var appearanceMode: String { didSet { d.set(appearanceMode, forKey: "appearanceMode") } }
    var customBackground: Bool { didSet { d.set(customBackground, forKey: "customBackground") } }
    var backgroundColor: String { didSet { d.set(backgroundColor, forKey: "backgroundColor") } }
    var backgroundOpacity: Double { didSet { d.set(backgroundOpacity, forKey: "backgroundOpacity") } }
    var blur: Bool { didSet { d.set(blur, forKey: "blur") } }
    var customText: Bool { didSet { d.set(customText, forKey: "customText") } }
    var textColor: String { didSet { d.set(textColor, forKey: "textColor") } }
    var highContrast: Bool { didSet { d.set(highContrast, forKey: "highContrast") } }
    var menuBarIconStyle: String { didSet { d.set(menuBarIconStyle, forKey: "menuBarIconStyle") } }
    var blinkOnConnect: Bool { didSet { d.set(blinkOnConnect, forKey: "blinkOnConnect") } }

    var padAppearance: PadAppearance {
        PadAppearance(mode: PadAppearance.Mode(rawValue: appearanceMode) ?? .system,
                      customBackground: customBackground, background: backgroundColor,
                      opacity: min(max(backgroundOpacity, 0.3), 1), blur: blur,
                      customText: customText, text: textColor, highContrast: highContrast)
    }

    func resetAppearance() {
        let def = PadAppearance()
        appearanceMode = def.mode.rawValue
        customBackground = def.customBackground
        backgroundColor = def.background
        backgroundOpacity = def.opacity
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
        d.register(defaults: [
            "port": 8001,
            "localOnly": false,
            "filePath": "~/.lanpad.txt",
            "requirePassword": false,
            "startSharingAtLaunch": true,
            "showPadAtLaunch": true,
            "browseEnabled": false,
            "browseHidden": false,
            "idleTimeoutMinutes": 0,
            "maxDurationMinutes": 0,
            "showDevices": true,
            "floatingPad": false,
            "showDockIcon": false,
            "appearanceMode": "system",
            "customBackground": false,
            "backgroundColor": PadAppearance().background,
            "backgroundOpacity": 1.0,
            "blur": true,
            "customText": false,
            "textColor": PadAppearance().text,
            "highContrast": false,
            "menuBarIconStyle": MenuBarIcon.Style.monitor.rawValue,
            "blinkOnConnect": true,
        ])
        port = d.integer(forKey: "port")
        localOnly = d.bool(forKey: "localOnly")
        filePath = d.string(forKey: "filePath") ?? "~/.lanpad.txt"
        requirePassword = d.bool(forKey: "requirePassword")
        startSharingAtLaunch = d.bool(forKey: "startSharingAtLaunch")
        showPadAtLaunch = d.bool(forKey: "showPadAtLaunch")
        browseEnabled = d.bool(forKey: "browseEnabled")
        browseFolder = d.string(forKey: "browseFolder") ?? ""
        browseHidden = d.bool(forKey: "browseHidden")
        preferredInterface = d.string(forKey: "preferredInterface")
        idleTimeoutMinutes = d.integer(forKey: "idleTimeoutMinutes")
        maxDurationMinutes = d.integer(forKey: "maxDurationMinutes")
        showDevices = d.bool(forKey: "showDevices")
        floatingPad = d.bool(forKey: "floatingPad")
        showDockIcon = d.bool(forKey: "showDockIcon")
        appearanceMode = d.string(forKey: "appearanceMode") ?? "system"
        customBackground = d.bool(forKey: "customBackground")
        backgroundColor = d.string(forKey: "backgroundColor") ?? PadAppearance().background
        backgroundOpacity = d.double(forKey: "backgroundOpacity")
        blur = d.bool(forKey: "blur")
        customText = d.bool(forKey: "customText")
        textColor = d.string(forKey: "textColor") ?? PadAppearance().text
        highContrast = d.bool(forKey: "highContrast")
        menuBarIconStyle = d.string(forKey: "menuBarIconStyle") ?? MenuBarIcon.Style.monitor.rawValue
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

    var expandedFilePath: String { (filePath as NSString).expandingTildeInPath }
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
