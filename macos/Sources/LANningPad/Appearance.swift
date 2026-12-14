import AppKit
import SwiftUI

/// How this Mac's pad window looks. Other devices' browsers keep their own light/dark theme.
struct PadAppearance: Equatable {
    enum Mode: String, CaseIterable { case system, light, dark }

    var mode: Mode = .system
    var customBackground = false
    var background = "#1E3A5F"
    /// 0 (solid) to maxTransparency. Above 0 the desktop and other windows show through the pad.
    var transparency = 0.0
    /// 0 (a clear view of what's behind a see-through pad) to 1 (heavily frosted).
    var blur = 0.0
    static let maxTransparency = 0.9
    /// Blur radius in points at blur 1.
    static let maxBlurRadius = 40.0
    var customText = false
    var text = "#F2F2F7"
    var highContrast = false

    var isTranslucent: Bool { transparency > 0.001 }
    var isBlurred: Bool { isTranslucent && blur > 0.001 }

    var nsAppearance: NSAppearance? {
        switch mode {
        case .system: nil
        case .light: NSAppearance(named: .aqua)
        case .dark: NSAppearance(named: .darkAqua)
        }
    }

    /// CSS added after the page's own styles. The page defines --bg, --fg, --muted and --line.
    var css: String {
        var css = """
        :root { --lp-base: #ffffff; }
        @media (prefers-color-scheme: dark) { :root { --lp-base: #1c1c1e; } }

        """
        if customBackground {
            css += ":root { --lp-base: \(background); }\n"
            css += ":root { --btn: color-mix(in srgb, var(--lp-base) 86%, var(--fg)) !important; --line: color-mix(in srgb, var(--lp-base) 72%, var(--fg)) !important; }\n"
            // A chosen background with the theme's text color can be unreadable; pick whichever reads.
            if !customText {
                let dark = Self.luminance(background) < 0.4
                css += ":root { --fg: \(dark ? "#f5f5f7" : "#1d1d1f") !important; --muted: \(dark ? "#c7c7cc" : "#48484a") !important; }\n"
            }
        }
        let pct = Int(((1 - transparency) * 100).rounded())
        css += """
        :root { --bg: color-mix(in srgb, var(--lp-base) \(pct)%, transparent) !important; }
        html { background: transparent !important; }
        body { background: var(--bg) !important; }
        textarea { background: transparent !important; }

        """
        if customText {
            css += ":root { --fg: \(text) !important; } textarea { color: \(text) !important; }\n"
        }
        if highContrast {
            css += """
            :root { --muted: var(--fg) !important; --line: var(--fg) !important; }
            textarea { font-weight: 500; }
            button, a.btn { border-width: 2px !important; font-weight: 600; }

            """
            if !customText && !customBackground {
                css += """
                :root { --fg: #000 !important; }
                @media (prefers-color-scheme: dark) { :root { --fg: #fff !important; } }

                """
            }
        }
        return css
    }

    /// Relative luminance of a #RRGGBB color, 0 (black) to 1 (white).
    static func luminance(_ hex: String) -> Double {
        guard let c = NSColor(hex: hex) else { return 1 }
        func lin(_ v: CGFloat) -> Double {
            let v = Double(v)
            return v <= 0.03928 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * lin(c.redComponent) + 0.7152 * lin(c.greenComponent) + 0.0722 * lin(c.blueComponent)
    }
}

extension NSColor {
    convenience init?(hex: String) {
        var s = hex.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("#") { s.removeFirst() }
        guard s.count == 6, let v = UInt32(s, radix: 16) else { return nil }
        self.init(srgbRed: CGFloat((v >> 16) & 0xFF) / 255, green: CGFloat((v >> 8) & 0xFF) / 255,
                  blue: CGFloat(v & 0xFF) / 255, alpha: 1)
    }

    var hexString: String {
        let c = usingColorSpace(.sRGB) ?? self
        return String(format: "#%02X%02X%02X", Int((c.redComponent * 255).rounded()),
                      Int((c.greenComponent * 255).rounded()), Int((c.blueComponent * 255).rounded()))
    }
}

/// Settings › Appearance. Changes apply to the pad window as you make them.
struct AppearanceView: View {
    let model: AppModel
    @Bindable var settings: AppSettings

    var body: some View {
        Form {
            Section {
                Picker("Appearance", selection: $settings.appearanceMode) {
                    Text("System").tag("system")
                    Text("Light").tag("light")
                    Text("Dark").tag("dark")
                }
                .pickerStyle(.segmented)
                Toggle("High contrast", isOn: $settings.highContrast)
            } header: {
                Text("Pad Window")
            } footer: {
                Text("These change the pad window on this Mac. Other devices' browsers keep their own look.")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .multilineTextAlignment(.leading)
            }
            Section("Colors") {
                HStack {
                    Toggle("Background color", isOn: $settings.customBackground)
                    Spacer()
                    ColorPicker("Background color", selection: colorBinding(\.backgroundColor), supportsOpacity: false)
                        .labelsHidden()
                        .disabled(!settings.customBackground)
                }
                HStack {
                    Toggle("Text color", isOn: $settings.customText)
                    Spacer()
                    ColorPicker("Text color", selection: colorBinding(\.textColor), supportsOpacity: false)
                        .labelsHidden()
                        .disabled(!settings.customText)
                }
            }
            Section {
                LabeledContent("Transparency") {
                    HStack {
                        Slider(value: $settings.transparency, in: 0...PadAppearance.maxTransparency)
                        Text("\(Int((settings.transparency * 100).rounded()))%")
                            .monospacedDigit()
                            .frame(width: 40, alignment: .trailing)
                    }
                }
                LabeledContent("Blur") {
                    HStack {
                        Slider(value: $settings.blur, in: 0...1)
                        Text(settings.blur <= 0.001 ? "Off" : "\(Int((settings.blur * 100).rounded()))%")
                            .monospacedDigit()
                            .frame(width: 40, alignment: .trailing)
                    }
                }
                .disabled(settings.transparency <= 0.001)
            } header: {
                Text("See-Through")
            } footer: {
                Text("Above 0%, the desktop and other windows show through the pad's background; its text stays solid. Blur frosts what's behind, for easier reading.")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .multilineTextAlignment(.leading)
            }
            Section("Menu Bar Icon") {
                HStack(spacing: 18) {
                    ForEach(MenuBarIcon.State.allCases, id: \.self) { state in
                        VStack(spacing: 4) {
                            Image(nsImage: MenuBarIcon.image(state))
                            Text(state.title).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                .frame(maxWidth: .infinity)
                Toggle("Blink when a device connects", isOn: $settings.blinkOnConnect)
            }
            Section {
                HStack {
                    Spacer()
                    Button("Restore Defaults") { settings.resetAppearance() }
                }
            }
        }
        .formStyle(.grouped)
        .onChange(of: settings.padAppearance) { model.applyAppearance() }
    }

    private func colorBinding(_ key: ReferenceWritableKeyPath<AppSettings, String>) -> Binding<Color> {
        Binding(get: { Color(nsColor: NSColor(hex: settings[keyPath: key]) ?? .gray) },
                set: { settings[keyPath: key] = NSColor($0).hexString })
    }
}
