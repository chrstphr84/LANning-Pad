import AppKit

/// The menu bar icon: the app icon's compact computer with a network cable out each side,
/// simplified to read at menu bar size (the screen's ".txt" is left out; it blurs at 18 pt).
enum MenuBarIcon {
    enum State: CaseIterable {
        /// Not sharing: the cables are unplugged.
        case idle
        /// Sharing: the cables are plugged in.
        case connected
        /// The pad just changed: arrows over the cables.
        case syncing
        /// Sharing couldn't start: unplugged, with a red ✕ badge.
        case error

        var title: String {
            switch self {
            case .idle: "Not sharing"
            case .connected: "Sharing"
            case .syncing: "Syncing"
            case .error: "Error"
            }
        }
    }

    static let size = NSSize(width: 26, height: 18)
    private static var cache: [State: NSImage] = [:]

    static func image(_ state: State) -> NSImage {
        if let img = cache[state] { return img }
        let img = NSImage(size: size, flipped: true) { _ in
            // Template states are tinted by macOS, so their color doesn't matter. The error badge
            // has to stay red, so that image isn't a template and picks its own color.
            let ctx = NSGraphicsContext.current?.cgContext
            if state == .error {
                // Approximates how macOS tints template icons: solid on a dark menu bar, softer on a
                // light one. Drawn in one transparency layer so overlapping strokes don't darken.
                let dark = NSAppearance.currentDrawing().bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
                ctx?.setAlpha(dark ? 1 : 0.6)
                ctx?.beginTransparencyLayer(auxiliaryInfo: nil)
                (dark ? NSColor.white : NSColor.black).set()
            } else {
                NSColor.black.set()
            }
            drawComputer()
            switch state {
            case .idle: drawCables(plugged: false)
            case .connected: drawCables(plugged: true)
            case .syncing:
                drawCables(plugged: true)
                drawArrows()
            case .error:
                drawCables(plugged: false)
                ctx?.endTransparencyLayer()
                ctx?.setAlpha(1)
                drawErrorBadge()
            }
            return true
        }
        img.isTemplate = state != .error
        img.accessibilityDescription = state.title
        cache[state] = img
        return img
    }

    private static let body = NSRect(x: 7, y: 0.75, width: 12, height: 13)
    private static let cableY: CGFloat = 10.9

    private static func drawComputer() {
        let outline = NSBezierPath(roundedRect: body.insetBy(dx: 0.65, dy: 0.65), xRadius: 2, yRadius: 2)
        outline.lineWidth = 1.3
        outline.stroke()

        // Black bezel with the curved CRT cut out of it.
        let bezel = NSRect(x: body.minX + 1.9, y: body.minY + 1.6, width: body.width - 3.8, height: 5.8)
        NSBezierPath(roundedRect: bezel, xRadius: 1.2, yRadius: 1.2).fill()
        knockOut { NSBezierPath(roundedRect: bezel.insetBy(dx: 1.05, dy: 1.05), xRadius: 0.9, yRadius: 0.9).fill() }

        // Floppy slot and the small dash beside it.
        NSBezierPath(roundedRect: NSRect(x: body.minX + 1.9, y: 9.7, width: 1.5, height: 1), xRadius: 0.5, yRadius: 0.5).fill()
        NSBezierPath(roundedRect: NSRect(x: body.minX + 4.6, y: 9.5, width: 3.5, height: 1.4), xRadius: 0.5, yRadius: 0.5).fill()

        // The base under the computer.
        NSBezierPath(roundedRect: NSRect(x: body.minX + 0.9, y: body.maxY + 0.6, width: body.width - 1.8, height: 2.6),
                     xRadius: 0.8, yRadius: 0.8).fill()
        knockOut { NSRect(x: body.minX + 2.0, y: body.maxY + 1.5, width: body.width - 4, height: 0.9).fill() }
    }

    /// A cable out each side. Plugged in, the plugs sit against the computer; unplugged, they're
    /// pulled away with their prongs showing.
    private static func drawCables(plugged: Bool) {
        for side in [-1.0, 1.0] {
            let edge = side < 0 ? body.minX : body.maxX
            let gap: CGFloat = plugged ? 0 : 1.6
            let plugW: CGFloat = 2.4
            let plugNear = edge + side * gap
            let plugFar = plugNear + side * plugW
            NSBezierPath(roundedRect: NSRect(x: min(plugNear, plugFar), y: cableY - 1.5, width: plugW, height: 3),
                         xRadius: 0.6, yRadius: 0.6).fill()
            let cable = NSBezierPath()
            cable.move(to: NSPoint(x: plugFar, y: cableY))
            cable.line(to: NSPoint(x: side < 0 ? 0.4 : size.width - 0.4, y: cableY))
            cable.lineWidth = 1.2
            cable.stroke()
            if !plugged {
                for dy in [-0.75, 0.75] {
                    let prong = NSBezierPath()
                    prong.move(to: NSPoint(x: plugNear, y: cableY + dy))
                    prong.line(to: NSPoint(x: plugNear - side * 1.3, y: cableY + dy))
                    prong.lineWidth = 0.6
                    prong.stroke()
                }
            }
        }
    }

    /// « on the left and » on the right, above the cables.
    private static func drawArrows() {
        for side in [-1.0, 1.0] {
            for i in 0..<2 {
                let tipX = side < 0 ? 0.9 + CGFloat(i) * 2.6 : size.width - 0.9 - CGFloat(i) * 2.6
                let p = NSBezierPath()
                p.move(to: NSPoint(x: tipX - side * 1.8, y: 4.3))
                p.line(to: NSPoint(x: tipX, y: 6.3))
                p.line(to: NSPoint(x: tipX - side * 1.8, y: 8.3))
                p.lineWidth = 1.1
                p.lineCapStyle = .round
                p.lineJoinStyle = .round
                p.stroke()
            }
        }
    }

    /// A red circle with a white ✕ over the computer's lower-right corner.
    private static func drawErrorBadge() {
        let c = NSPoint(x: body.maxX - 1.2, y: 7.6)
        knockOut { NSBezierPath(ovalIn: NSRect(x: c.x - 3.8, y: c.y - 3.8, width: 7.6, height: 7.6)).fill() }
        NSColor.systemRed.set()
        NSBezierPath(ovalIn: NSRect(x: c.x - 3.1, y: c.y - 3.1, width: 6.2, height: 6.2)).fill()
        NSColor.white.set()
        let x = NSBezierPath()
        for (dx, dy) in [(1.0, 1.0), (1.0, -1.0)] {
            x.move(to: NSPoint(x: c.x - 1.35 * dx, y: c.y - 1.35 * dy))
            x.line(to: NSPoint(x: c.x + 1.35 * dx, y: c.y + 1.35 * dy))
        }
        x.lineWidth = 1.2
        x.lineCapStyle = .round
        x.stroke()
    }

    private static func knockOut(_ draw: () -> Void) {
        NSGraphicsContext.current?.compositingOperation = .destinationOut
        draw()
        NSGraphicsContext.current?.compositingOperation = .sourceOver
    }
}
