import AppKit
import WebKit

/// The pad's web view, with Open Link and Copy Link in the right-click menu over a URL.
/// The page reports the link under the pointer as it moves, so it's known before the menu opens.
final class PadWebView: WKWebView {
    var hoveredLink: URL?
    var openLink: (URL) -> Void = { _ in }

    override func willOpenMenu(_ menu: NSMenu, with event: NSEvent) {
        super.willOpenMenu(menu, with: event)
        guard let url = hoveredLink else { return }
        let open = NSMenuItem(title: "Open Link", action: #selector(openFromMenu(_:)), keyEquivalent: "")
        let copy = NSMenuItem(title: "Copy Link", action: #selector(copyFromMenu(_:)), keyEquivalent: "")
        for item in [open, copy] {
            item.target = self
            item.representedObject = url
        }
        menu.insertItem(open, at: 0)
        menu.insertItem(copy, at: 1)
        if menu.items.count > 2 { menu.insertItem(.separator(), at: 2) }
    }

    @objc private func openFromMenu(_ item: NSMenuItem) {
        if let url = item.representedObject as? URL { openLink(url) }
    }

    @objc private func copyFromMenu(_ item: NSMenuItem) {
        guard let url = item.representedObject as? URL else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(url.absoluteString, forType: .string)
    }

    /// Only web links: the page finds http, https and www. addresses, and nothing else is opened.
    static func webLink(_ string: String) -> URL? {
        guard let url = URL(string: string), let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https", url.host?.isEmpty == false else { return nil }
        return url
    }
}

/// Receives the page's "lpLink" messages. Held weakly: the content controller retains its handlers.
final class HoveredLinkHandler: NSObject, WKScriptMessageHandler {
    weak var webView: PadWebView?

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        webView?.hoveredLink = (message.body as? String).flatMap(PadWebView.webLink)
    }
}
