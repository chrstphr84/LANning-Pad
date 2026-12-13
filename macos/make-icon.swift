// Usage: swift make-icon.swift <square image> <out.png>
// Renders a 1024px macOS-style icon: the image clipped to a rounded square
// (824px body, 185px corner radius) centered on a transparent canvas.
import AppKit

let args = CommandLine.arguments
guard args.count == 3, let src = NSImage(contentsOfFile: args[1]),
      let cgSrc = src.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
    FileHandle.standardError.write("usage: make-icon.swift <image> <out.png>\n".data(using: .utf8)!)
    exit(1)
}
let size = 1024, body = CGFloat(824), radius = CGFloat(185)
let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                    space: CGColorSpace(name: CGColorSpace.sRGB)!,
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
let inset = (CGFloat(size) - body) / 2
let rect = CGRect(x: inset, y: inset, width: body, height: body)
ctx.interpolationQuality = .high
ctx.addPath(CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil))
ctx.clip()
ctx.draw(cgSrc, in: rect)
let rep = NSBitmapImageRep(cgImage: ctx.makeImage()!)
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: args[2]))
