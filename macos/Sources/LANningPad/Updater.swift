import AppKit
import Observation

/// Checks GitHub for a newer release and installs it over this copy of the app.
@MainActor @Observable
final class Updater {
    static let releasesAPI = URL(string: "https://api.github.com/repos/chrstphr84/lanning-pad/releases/latest")!
    /// The release file with the zipped app. Its name doesn't change between versions.
    static let appAsset = "LANning-Pad.zip"

    enum Status: Equatable {
        case idle, checking, upToDate, available(String), downloading, failed(String)
    }

    private(set) var status: Status = .idle
    private let defaults = UserDefaults.standard

    var current: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0" }

    var automatic: Bool {
        get { access(keyPath: \.automatic); return defaults.object(forKey: "checkForUpdates") as? Bool ?? true }
        set { withMutation(keyPath: \.automatic) { defaults.set(newValue, forKey: "checkForUpdates") } }
    }

    var statusText: String {
        switch status {
        case .idle:
            if let last = defaults.object(forKey: "lastUpdateCheck") as? Date {
                return "Last checked \(last.formatted(.relative(presentation: .named)))."
            }
            return "Not checked yet."
        case .checking: return "Checking…"
        case .upToDate: return "LANning Pad \(current) is the latest version."
        case .available(let v): return "Version \(v) is available."
        case .downloading: return "Downloading…"
        case .failed(let msg): return msg
        }
    }

    /// At launch: at most once a day, and quiet unless there's an update.
    func checkInBackgroundIfDue() {
        guard automatic else { return }
        if let last = defaults.object(forKey: "lastUpdateCheck") as? Date, Date().timeIntervalSince(last) < 86_400 { return }
        Task { await check(userInitiated: false) }
    }

    func check(userInitiated: Bool) async {
        guard status != .checking, status != .downloading else { return }
        status = .checking
        do {
            let r = try await latestRelease()
            defaults.set(Date(), forKey: "lastUpdateCheck")
            let latest = r.tag.hasPrefix("v") ? String(r.tag.dropFirst()) : r.tag
            guard Self.isNewer(latest, than: current) else {
                status = .upToDate
                if userInitiated { inform("You're up to date", "LANning Pad \(current) is the latest version.") }
                return
            }
            status = .available(latest)
            offer(r, version: latest)
        } catch {
            status = .failed(error.localizedDescription)
            if userInitiated { inform("Couldn't check for updates", error.localizedDescription) }
        }
    }

    private struct Release: Decodable {
        let tag: String
        let page: URL
        let notes: String?
        let assets: [Asset]
        struct Asset: Decodable {
            let name: String
            let url: URL
            enum CodingKeys: String, CodingKey { case name, url = "browser_download_url" }
        }
        enum CodingKeys: String, CodingKey { case tag = "tag_name", page = "html_url", notes = "body", assets }
    }

    private struct UpdateError: LocalizedError {
        let errorDescription: String?
        init(_ s: String) { errorDescription = s }
    }

    private func latestRelease() async throws -> Release {
        var req = URLRequest(url: Self.releasesAPI, timeoutInterval: 20)
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        req.setValue("LANningPad/\(current)", forHTTPHeaderField: "User-Agent")
        let (data, resp) = try await URLSession.shared.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        if code == 404 { throw UpdateError("No releases have been published yet.") }
        guard code == 200 else { throw UpdateError("GitHub answered with status \(code).") }
        return try JSONDecoder().decode(Release.self, from: data)
    }

    private func offer(_ r: Release, version: String) {
        let a = NSAlert()
        a.messageText = "LANning Pad \(version) is available"
        var info = "You have \(current)."
        // A short summary; the full notes can be long, and Release Notes opens them.
        let summary = ReleaseSummary.text(r.notes ?? "")
        if !summary.isEmpty { info += " What's new:\n\n" + summary }
        a.informativeText = info
        a.addButton(withTitle: "Install and Relaunch")
        a.addButton(withTitle: "Later")
        a.addButton(withTitle: "Release Notes")
        NSApp.activate()
        switch a.runModal() {
        case .alertFirstButtonReturn:
            Task { await install(r, version: version) }
        case .alertThirdButtonReturn:
            NSWorkspace.shared.open(r.page)
        default:
            break
        }
    }

    private func install(_ r: Release, version: String) async {
        guard let asset = r.assets.first(where: { $0.name == Self.appAsset }) else {
            return fail("This release has no app download. Get it from the release page instead.", page: r.page)
        }
        guard Self.trusted(asset.url) else { return fail("Refusing to download from \(asset.url.host ?? "?").", page: r.page) }
        status = .downloading
        do {
            let new = try await Self.downloadAndUnpack(asset.url)
            let info = Bundle(url: new)
            guard info?.bundleIdentifier == Bundle.main.bundleIdentifier else {
                throw UpdateError("The download isn't LANning Pad.")
            }
            guard info?.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String == version else {
                throw UpdateError("The download's version doesn't match release \(version).")
            }
            let dest = Bundle.main.bundleURL
            // Replacing the bundle under a running app is safe on macOS: the process keeps what it loaded.
            _ = try FileManager.default.replaceItemAt(dest, withItemAt: new)
            AppRelauncher.relaunch(dest)
        } catch {
            fail("Couldn't install the update: \(error.localizedDescription)", page: r.page)
        }
    }

    private func fail(_ msg: String, page: URL) {
        status = .failed(msg)
        let a = NSAlert()
        a.messageText = "Update failed"
        a.informativeText = msg
        a.addButton(withTitle: "OK")
        a.addButton(withTitle: "Open Release Page")
        if a.runModal() == .alertSecondButtonReturn { NSWorkspace.shared.open(page) }
    }

    private func inform(_ title: String, _ text: String) {
        let a = NSAlert()
        a.messageText = title
        a.informativeText = text
        NSApp.activate()
        a.runModal()
    }

    nonisolated private static func downloadAndUnpack(_ url: URL) async throws -> URL {
        let (zip, resp) = try await URLSession.shared.download(from: url)
        guard (resp as? HTTPURLResponse)?.statusCode == 200 else { throw UpdateError("The download failed.") }
        // Unpack on the same volume as the app so the final swap is a rename, not a copy.
        let dir = try FileManager.default.url(for: .itemReplacementDirectory, in: .userDomainMask,
                                              appropriateFor: Bundle.main.bundleURL, create: true)
        let ditto = Process()
        ditto.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        ditto.arguments = ["-x", "-k", zip.path, dir.path]
        try ditto.run()
        ditto.waitUntilExit()
        guard ditto.terminationStatus == 0 else { throw UpdateError("Couldn't unzip the download.") }
        let app = dir.appendingPathComponent("LANning Pad.app")
        guard FileManager.default.fileExists(atPath: app.path) else { throw UpdateError("The download has no app in it.") }
        return app
    }

    nonisolated static func trusted(_ url: URL) -> Bool {
        guard url.scheme == "https", let host = url.host else { return false }
        return host == "github.com" || host.hasSuffix(".githubusercontent.com")
    }

    /// "0.10.0" vs "0.9.2", numerically. Anything unparsable is never newer.
    nonisolated static func isNewer(_ a: String, than b: String) -> Bool {
        func parts(_ s: String) -> [Int]? {
            let core = s.split(whereSeparator: { $0 == "-" || $0 == "+" }).first.map(String.init) ?? s
            let p = core.split(separator: ".").compactMap { Int($0) }
            return p.count == 3 ? p : nil
        }
        guard let x = parts(a), let y = parts(b) else { return false }
        return x.lexicographicallyPrecedes(y) == false && x != y
    }
}

enum AppRelauncher {
    /// Quit, then open the app at `url` once this process is gone.
    @MainActor static func relaunch(_ url: URL) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", "while kill -0 \(ProcessInfo.processInfo.processIdentifier) 2>/dev/null; do sleep 0.2; done; /usr/bin/open \"$0\"", url.path]
        try? p.run()
        NSApp.terminate(nil)
    }
}

/// Offers, once, to move a downloaded copy into /Applications, replacing an older copy there.
@MainActor
enum MoveToApplications {
    static let dest = URL(fileURLWithPath: "/Applications/LANning Pad.app")

    static func offerIfNeeded() {
        let here = Bundle.main.bundleURL.standardizedFileURL
        let path = here.path
        guard !path.hasPrefix("/Applications/"),
              !path.contains("/dist/"), !path.contains("/.build/"), // development builds
              Bundle.main.bundleIdentifier == "io.github.chrstphr84.lanningpad",
              !UserDefaults.standard.bool(forKey: "dontOfferMove") else { return }

        let a = NSAlert()
        a.messageText = "Move LANning Pad to the Applications folder?"
        a.informativeText = FileManager.default.fileExists(atPath: dest.path)
            ? "This replaces the copy already in Applications, so you keep one up-to-date copy."
            : "Apps run best from Applications, and updates can replace them in place."
        a.addButton(withTitle: "Move to Applications")
        a.addButton(withTitle: "Not Now")
        a.showsSuppressionButton = true
        a.suppressionButton?.title = "Don't ask again"
        NSApp.activate()
        let answer = a.runModal()
        if a.suppressionButton?.state == .on { UserDefaults.standard.set(true, forKey: "dontOfferMove") }
        guard answer == .alertFirstButtonReturn else { return }

        do {
            try quitOtherCopy()
            let fm = FileManager.default
            let staged = URL(fileURLWithPath: "/Applications/.LANning Pad (moving).app")
            try? fm.removeItem(at: staged)
            try fm.copyItem(at: here, to: staged)
            if fm.fileExists(atPath: dest.path) {
                _ = try fm.replaceItemAt(dest, withItemAt: staged)
            } else {
                try fm.moveItem(at: staged, to: dest)
            }
            // A copy opened straight from a download runs from a read-only, randomized path; leave that original alone.
            if !path.contains("/AppTranslocation/") {
                NSWorkspace.shared.recycle([here])
            }
            AppRelauncher.relaunch(dest)
        } catch {
            let e = NSAlert()
            e.messageText = "Couldn't move LANning Pad"
            e.informativeText = "\(error.localizedDescription)\n\nDrag it to the Applications folder in Finder instead."
            e.runModal()
        }
    }

    /// Another copy of the app (an older one, from Applications) holds the port and the menu bar spot.
    private static func quitOtherCopy() throws {
        let me = ProcessInfo.processInfo.processIdentifier
        let others = NSRunningApplication.runningApplications(withBundleIdentifier: Bundle.main.bundleIdentifier ?? "")
            .filter { $0.processIdentifier != me }
        for app in others { app.terminate() }
        let deadline = Date().addingTimeInterval(10)
        while others.contains(where: { !$0.isTerminated }) && Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        }
        if others.contains(where: { !$0.isTerminated }) {
            throw CocoaError(.fileWriteUnknown, userInfo: [NSLocalizedDescriptionKey: "The other copy of LANning Pad didn't quit."])
        }
    }
}
