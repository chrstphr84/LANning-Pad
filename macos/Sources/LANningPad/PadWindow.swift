import AppKit
import WebKit

/// The pad in its own window: the same web page other devices use, loaded from
/// the local server in the system WebKit (no bundled browser).
@MainActor
final class PadWindowController: NSObject, WKNavigationDelegate, WKUIDelegate, WKDownloadDelegate, NSWindowDelegate {
    private let window: NSWindow
    private let web: PadWebView
    private let linkHandler = HoveredLinkHandler()
    private let passwordProvider: () -> String
    private var loadedPort: Int?
    private var downloadURLs: [ObjectIdentifier: URL] = [:]
    private let blurView = NSVisualEffectView()

    init(toolbar: NSView, passwordProvider: @escaping () -> String, openLink: @escaping (URL) -> Void) {
        self.passwordProvider = passwordProvider
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.userContentController.add(linkHandler, name: "lpLink")
        web = PadWebView(frame: .zero, configuration: config)
        web.openLink = openLink
        linkHandler.webView = web
        window = EditingWindow(
            contentRect: NSRect(x: 0, y: 0, width: 560, height: 420),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered, defer: false)
        super.init()
        window.title = "LANning Pad"
        blurView.material = .underWindowBackground
        blurView.blendingMode = .behindWindow
        blurView.state = .active
        blurView.isHidden = true
        window.contentView = Self.stack(toolbar: toolbar, below: web, backdrop: blurView)
        window.minSize = NSSize(width: 320, height: 200)
        window.isReleasedWhenClosed = false // closing only hides it; sharing continues
        window.delegate = self
        if !window.setFrameUsingName("PadWindow") { window.center() }
        window.setFrameAutosaveName("PadWindow")
        web.navigationDelegate = self
        web.uiDelegate = self
    }

    var isVisible: Bool { window.isVisible }

    /// Keep the pad above other apps' windows, and on every Space, for quick access.
    func setFloating(_ on: Bool) {
        window.level = on ? .floating : .normal
        window.collectionBehavior = on ? [.canJoinAllSpaces, .fullScreenAuxiliary] : []
        // A floating window shouldn't vanish when another app becomes active.
        window.hidesOnDeactivate = false
    }

    /// Theme, colors, transparency and contrast for this Mac's pad. The page's own styles
    /// stay as they are for other devices; this adds a style sheet in this window only.
    func apply(_ a: PadAppearance) {
        window.appearance = a.nsAppearance
        let clear = a.isTranslucent
        window.isOpaque = !clear
        window.backgroundColor = clear ? .clear : .windowBackgroundColor
        // Without this the web view paints an opaque white or black layer under the page.
        web.setValue(!clear, forKey: "drawsBackground")
        applyBlur(a)

        let script = Self.styleScript(a.css)
        let ucc = web.configuration.userContentController
        ucc.removeAllUserScripts()
        ucc.addUserScript(WKUserScript(source: script, injectionTime: .atDocumentEnd, forMainFrameOnly: true))
        web.evaluateJavaScript(script)
    }

    /// A real blur radius from the window server, the way Terminal-style apps do it;
    /// NSVisualEffectView has only one strength. Without that call, fade that view instead.
    private func applyBlur(_ a: PadAppearance) {
        let amount = a.isBlurred ? a.blur : 0
        if let set = WindowBlur.setRadius {
            blurView.isHidden = true
            _ = set(WindowBlur.connection!(), Int32(window.windowNumber), Int32((amount * PadAppearance.maxBlurRadius).rounded()))
        } else {
            blurView.isHidden = amount == 0
            blurView.alphaValue = amount
        }
    }

    private static func styleScript(_ css: String) -> String {
        let json = String(data: try! JSONEncoder().encode(css), encoding: .utf8)!
        return "(() => { let s = document.getElementById('lp-appearance');"
            + " if (!s) { s = document.createElement('style'); s.id = 'lp-appearance'; document.head.appendChild(s); }"
            + " s.textContent = \(json); })();"
    }

    private static func stack(toolbar: NSView, below web: NSView, backdrop: NSView) -> NSView {
        let root = NSView()
        for v in [backdrop, toolbar, web] {
            v.translatesAutoresizingMaskIntoConstraints = false
            root.addSubview(v)
        }
        NSLayoutConstraint.activate([
            toolbar.topAnchor.constraint(equalTo: root.topAnchor),
            toolbar.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            toolbar.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            web.topAnchor.constraint(equalTo: toolbar.bottomAnchor),
            web.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            web.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            web.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            backdrop.topAnchor.constraint(equalTo: root.topAnchor),
            backdrop.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            backdrop.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            backdrop.bottomAnchor.constraint(equalTo: root.bottomAnchor),
        ])
        return root
    }

    func show(port: Int?, message: String?) {
        update(port: port, message: message)
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }

    /// Point the window at the server (or explain why it can't) without bringing it forward.
    func update(port: Int?, message: String?) {
        web.hoveredLink = nil
        if let port {
            guard port != loadedPort else { return }
            loadedPort = port
            web.load(URLRequest(url: URL(string: "http://127.0.0.1:\(port)/")!))
        } else {
            loadedPort = nil
            showMessage(message ?? "Not sharing.")
        }
    }

    /// Load even if the port is unchanged: a restart may have changed the password.
    func reload(port: Int) {
        loadedPort = nil
        update(port: port, message: nil)
    }

    private func showMessage(_ text: String) {
        let esc = text.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
        web.loadHTMLString("""
            <meta name="color-scheme" content="light dark">
            <body style="font: 13px -apple-system; color: #888; display: grid; place-items: center; height: 90vh; margin: 0; text-align: center; padding: 0 24px">
            <p>\(esc)<br><br>Use the buttons above.</p>
            """, baseURL: nil)
    }

    // The app knows the password it gave the server, so answer the Basic Auth challenge itself.
    func webView(_ webView: WKWebView, didReceive challenge: URLAuthenticationChallenge,
                 completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        let (disposition, credential) = answer(challenge)
        completionHandler(disposition, credential)
    }

    private func answer(_ challenge: URLAuthenticationChallenge) -> (URLSession.AuthChallengeDisposition, URLCredential?) {
        let space = challenge.protectionSpace
        if space.authenticationMethod == NSURLAuthenticationMethodHTTPBasic,
           space.host == "127.0.0.1", challenge.previousFailureCount == 0 {
            return (.useCredential, URLCredential(user: "lanpad", password: passwordProvider(), persistence: .forSession))
        }
        return (.performDefaultHandling, nil)
    }

    // MARK: Shared files

    /// The page's Add files… button.
    func webView(_ webView: WKWebView, runOpenPanelWith parameters: WKOpenPanelParameters,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping ([URL]?) -> Void) {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = parameters.allowsMultipleSelection
        panel.canChooseDirectories = false
        panel.prompt = "Share"
        panel.beginSheetModal(for: window) { completionHandler($0 == .OK ? panel.urls : nil) }
    }

    // ⌘-click on a link in the pad calls window.open: send it to the chosen browser, not a new web view.
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if let s = action.request.url?.absoluteString, let url = PadWebView.webLink(s) { web.openLink(url) }
        return nil
    }

    // Shared files are served as attachments; save them instead of navigating away from the pad.
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        action.shouldPerformDownload ? .download : .allow
    }

    func webView(_ webView: WKWebView, decidePolicyFor response: WKNavigationResponse) async -> WKNavigationResponsePolicy {
        let attachment = (response.response as? HTTPURLResponse)?
            .value(forHTTPHeaderField: "Content-Disposition")?.lowercased().hasPrefix("attachment") ?? false
        return attachment || !response.canShowMIMEType ? .download : .allow
    }

    func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) {
        download.delegate = self
    }

    func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) {
        download.delegate = self
    }

    func download(_ download: WKDownload, decideDestinationUsing response: URLResponse,
                  suggestedFilename: String) async -> URL? {
        let dir = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)[0]
        // Off the main thread: the first touch of ~/Downloads waits on macOS's privacy
        // prompt, and the window should stay usable while it's up.
        let url = await Task.detached { Self.unusedURL(in: dir, for: suggestedFilename) }.value
        downloadURLs[ObjectIdentifier(download)] = url
        return url
    }

    func download(_ download: WKDownload, didReceive challenge: URLAuthenticationChallenge) async
        -> (URLSession.AuthChallengeDisposition, URLCredential?) {
        answer(challenge)
    }

    func downloadDidFinish(_ download: WKDownload) {
        guard let url = downloadURLs.removeValue(forKey: ObjectIdentifier(download)) else { return }
        // Same signal Safari sends: bounces the Downloads stack in the Dock.
        DistributedNotificationCenter.default().post(name: .init("com.apple.DownloadFileFinished"), object: url.path)
    }

    func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?) {
        downloadURLs.removeValue(forKey: ObjectIdentifier(download))
        let a = NSAlert()
        a.messageText = "Couldn't download the file"
        a.informativeText = error.localizedDescription
        a.beginSheetModal(for: window)
    }

    /// "name.txt", then "name 2.txt", "name 3.txt"… like Safari and Finder.
    nonisolated static func unusedURL(in dir: URL, for filename: String) -> URL {
        let name = filename.isEmpty ? "file" : filename
        let ext = (name as NSString).pathExtension, stem = (name as NSString).deletingPathExtension
        var url = dir.appendingPathComponent(name)
        var n = 2
        while FileManager.default.fileExists(atPath: url.path) {
            url = dir.appendingPathComponent(ext.isEmpty ? "\(stem) \(n)" : "\(stem) \(n).\(ext)")
            n += 1
        }
        return url
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        loadedPort = nil
        showMessage("Couldn't load the pad: \(error.localizedDescription)")
    }
}

/// Private CoreGraphics calls, looked up at run time so a macOS without them still runs.
private enum WindowBlur {
    typealias Connection = @convention(c) () -> Int32
    typealias SetRadius = @convention(c) (Int32, Int32, Int32) -> Int32
    private static let handle = dlopen(nil, RTLD_NOW)
    static let connection: Connection? = dlsym(handle, "CGSMainConnectionID").map { unsafeBitCast($0, to: Connection.self) }
    static let setRadius: SetRadius? = connection == nil ? nil
        : dlsym(handle, "CGSSetWindowBackgroundBlurRadius").map { unsafeBitCast($0, to: SetRadius.self) }
}
