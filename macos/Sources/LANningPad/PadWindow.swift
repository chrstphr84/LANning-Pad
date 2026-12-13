import AppKit
import WebKit

/// The pad in its own window: the same web page other devices use, loaded from
/// the local server in the system WebKit (no bundled browser).
@MainActor
final class PadWindowController: NSObject, WKNavigationDelegate, NSWindowDelegate {
    private let window: NSWindow
    private let web: WKWebView
    private let passwordProvider: () -> String
    private var loadedPort: Int?

    init(toolbar: NSView, passwordProvider: @escaping () -> String) {
        self.passwordProvider = passwordProvider
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        web = WKWebView(frame: .zero, configuration: config)
        window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 560, height: 420),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered, defer: false)
        super.init()
        window.title = "LANning Pad"
        window.contentView = Self.stack(toolbar: toolbar, below: web)
        window.minSize = NSSize(width: 320, height: 200)
        window.isReleasedWhenClosed = false // closing only hides it; sharing continues
        window.delegate = self
        if !window.setFrameUsingName("PadWindow") { window.center() }
        window.setFrameAutosaveName("PadWindow")
        web.navigationDelegate = self
    }

    var isVisible: Bool { window.isVisible }

    private static func stack(toolbar: NSView, below web: NSView) -> NSView {
        let root = NSView()
        for v in [toolbar, web] {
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
            <p>\(esc)<br><br>Use <b>Start Sharing</b> above.</p>
            """, baseURL: nil)
    }

    // The app knows the password it gave the server, so answer the Basic Auth challenge itself.
    func webView(_ webView: WKWebView, didReceive challenge: URLAuthenticationChallenge,
                 completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        let space = challenge.protectionSpace
        if space.authenticationMethod == NSURLAuthenticationMethodHTTPBasic,
           space.host == "127.0.0.1", challenge.previousFailureCount == 0 {
            completionHandler(.useCredential, URLCredential(user: "lanpad", password: passwordProvider(), persistence: .forSession))
        } else {
            completionHandler(.performDefaultHandling, nil)
        }
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        loadedPort = nil
        showMessage("Couldn't load the pad: \(error.localizedDescription)")
    }
}
