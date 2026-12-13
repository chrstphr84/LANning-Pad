import AppKit
import CoreImage.CIFilterBuiltins
import SwiftUI

enum QRCode {
    /// A crisp QR image of `text`, generated locally with Core Image.
    static func image(for text: String, size: CGFloat) -> NSImage? {
        let f = CIFilter.qrCodeGenerator()
        f.message = Data(text.utf8)
        f.correctionLevel = "M"
        guard let out = f.outputImage else { return nil }
        let scale = (size / out.extent.width).rounded(.down)
        let scaled = out.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        guard let cg = CIContext().createCGImage(scaled, from: scaled.extent) else { return nil }
        return NSImage(cgImage: cg, size: NSSize(width: scaled.extent.width, height: scaled.extent.height))
    }
}

struct QRView: View {
    @Bindable var model: AppModel

    var body: some View {
        VStack(spacing: 14) {
            if let url = model.lanURL {
                if let img = QRCode.image(for: url, size: 240) {
                    Image(nsImage: img)
                        .interpolation(.none)
                        .padding(12)
                        .background(Color.white)
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                        .accessibilityLabel("QR code for \(url)")
                }
                Text(url).font(.system(.body, design: .monospaced)).textSelection(.enabled)
                if model.network.addresses.count > 1 {
                    Picker("Network", selection: model.preferredInterfaceBinding) {
                        ForEach(model.network.addresses) { a in Text(a.label).tag(Optional(a.interface)) }
                    }
                    .frame(maxWidth: 300)
                }
                Button("Copy Link") { model.copyLANLink() }
                if model.passwordInUse {
                    Text("The password isn't in the link. The other device will ask for it.")
                        .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
                }
            } else {
                Image(systemName: "qrcode").font(.system(size: 64)).foregroundStyle(.tertiary)
                Text(model.lanUnavailableReason).multilineTextAlignment(.center).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(24)
        .frame(width: 340)
    }
}
