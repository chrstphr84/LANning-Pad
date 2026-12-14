import AppKit

/// The menu bar icon: a simplified, single-color take on the app icon's CRT computer.
/// Template images, so macOS tints them for light and dark menu bars.
enum MenuBarIcon {
    enum Style: String, CaseIterable {
        /// The CRT alone. Sharing: lit screen with lines of text. Stopped: dark, empty screen.
        case monitor
        /// The CRT with network cables, like the app icon. Stopped: the cables are unplugged.
        case cabled
        /// The radio antenna from earlier versions.
        case antenna

        var title: String {
            switch self {
            case .monitor: "Computer"
            case .cabled: "Computer with cables"
            case .antenna: "Antenna (classic)"
            }
        }
    }

    private static var cache: [String: NSImage] = [:]

    static func image(style: Style, sharing: Bool) -> NSImage {
        let key = "\(style.rawValue)-\(sharing)"
        if let img = cache[key] { return img }
        let img: NSImage
        switch style {
        case .antenna:
            img = NSImage(systemSymbolName: sharing ? "antenna.radiowaves.left.and.right"
                                                    : "antenna.radiowaves.left.and.right.slash",
                          accessibilityDescription: nil)!
        case .monitor:
            img = draw { drawMonitor(body: NSRect(x: 2, y: 1.5, width: 14, height: 11), sharing: sharing, stand: true) }
        case .cabled:
            img = draw { drawCabled(sharing: sharing) }
        }
        img.isTemplate = true
        cache[key] = img
        return img
    }

    /// 18×18 pt, drawn top-down.
    private static func draw(_ body: @escaping () -> Void) -> NSImage {
        NSImage(size: NSSize(width: 18, height: 18), flipped: true) { _ in
            NSColor.black.set()
            body()
            return true
        }
    }

    private static func drawMonitor(body: NSRect, sharing: Bool, stand: Bool) {
        let case_ = NSBezierPath(roundedRect: body.insetBy(dx: 0.75, dy: 0.75), xRadius: 2.2, yRadius: 2.2)
        case_.lineWidth = 1.5
        case_.stroke()

        let screen = NSRect(x: body.minX + 2.5, y: body.minY + 2.4, width: body.width - 5, height: body.height - 5.2)
        if sharing {
            NSBezierPath(roundedRect: screen, xRadius: 1, yRadius: 1).fill()
            // Lines of text, cut out of the lit screen.
            NSGraphicsContext.current?.compositingOperation = .destinationOut
            let w = screen.width
            NSRect(x: screen.minX + 1.3, y: screen.minY + 1.3, width: w * 0.62, height: 1.1).fill()
            NSRect(x: screen.minX + 1.3, y: screen.minY + 3.3, width: w * 0.40, height: 1.1).fill()
            NSGraphicsContext.current?.compositingOperation = .sourceOver
        } else {
            let p = NSBezierPath(roundedRect: screen.insetBy(dx: 0.5, dy: 0.5), xRadius: 0.8, yRadius: 0.8)
            p.lineWidth = 1
            p.stroke()
        }

        if stand {
            NSRect(x: body.midX - 2, y: body.maxY, width: 4, height: 1.5).fill()
            NSBezierPath(roundedRect: NSRect(x: body.midX - 4.5, y: body.maxY + 1.5, width: 9, height: 2),
                         xRadius: 0.8, yRadius: 0.8).fill()
        }
    }

    private static func drawCabled(sharing: Bool) {
        let body = NSRect(x: 4, y: 1, width: 10, height: 10)
        drawMonitor(body: body, sharing: sharing, stand: false)
        // The base unit under the screen, with cables out of each side.
        NSBezierPath(roundedRect: NSRect(x: 4.5, y: 12, width: 9, height: 2.6), xRadius: 0.8, yRadius: 0.8).fill()
        let y = 13.3
        for (from, to, plug) in [(4.5, 1.6, 0.0), (13.5, 16.4, 16.0)] {
            let line = NSBezierPath()
            line.move(to: NSPoint(x: from, y: y))
            line.line(to: NSPoint(x: to, y: y))
            line.lineWidth = 1.2
            line.stroke()
            NSRect(x: plug, y: y - 1.4, width: 2, height: 2.8).fill()
        }
        if !sharing {
            // Unplugged: a break in each cable next to the computer.
            NSGraphicsContext.current?.compositingOperation = .destinationOut
            NSRect(x: 2.1, y: y - 1, width: 2.4, height: 2).fill()
            NSRect(x: 13.5, y: y - 1, width: 2.4, height: 2).fill()
            NSGraphicsContext.current?.compositingOperation = .sourceOver
        }
    }
}
