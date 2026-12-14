import AppKit
import UniformTypeIdentifiers

/// Apps that can open web pages, for the Open in Browser setting.
@MainActor
enum Browsers {
    struct App { let bundleID: String; let name: String; let url: URL }

    private static let probe = URL(string: "http://localhost/")!

    /// Every installed app registered for http links, by name; reread each time Settings asks.
    static var installed: [App] {
        var seen = Set<String>()
        // Terminals also claim http links and even HTML files; browsers also open XHTML.
        let xhtml = UTType(filenameExtension: "xhtml") ?? .html
        let html = Set(NSWorkspace.shared.urlsForApplications(toOpen: xhtml).compactMap { Bundle(url: $0)?.bundleIdentifier })
        return NSWorkspace.shared.urlsForApplications(toOpen: probe).compactMap { url -> App? in
            guard let b = Bundle(url: url), let id = b.bundleIdentifier, html.contains(id),
                  seen.insert(id).inserted else { return nil }
            var name = FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
            // Parallels wraps Windows apps as Mac apps with the Windows app's name.
            if id.hasPrefix("com.parallels.winapp.") { name += " (Windows, Parallels)" }
            return App(bundleID: id, name: name, url: url)
        }
        .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// The system default browser's name, as set in System Settings › Desktop & Dock.
    static var defaultName: String? {
        NSWorkspace.shared.urlForApplication(toOpen: probe)
            .map { FileManager.default.displayName(atPath: $0.path).replacingOccurrences(of: ".app", with: "") }
    }

    /// Opens url in the chosen browser, or the default one if none is chosen or it's gone.
    static func open(_ url: URL, with bundleID: String) {
        guard !bundleID.isEmpty, let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else {
            NSWorkspace.shared.open(url)
            return
        }
        NSWorkspace.shared.open([url], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration())
    }
}
