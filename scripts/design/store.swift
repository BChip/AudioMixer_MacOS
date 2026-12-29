// Run swift scripts/design/store.swift after capturing both panel appearances.
import AppKit
import UniformTypeIdentifiers

let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
let rgb = CGColorSpace(name: CGColorSpace.sRGB)!
let canvas = CGRect(x: 0, y: 0, width: 2560, height: 1600)

func load(_ path: String) throws -> CGImage {
    let url = root.appendingPathComponent(path)
    guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
          let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
        throw CocoaError(.fileReadCorruptFile, userInfo: [NSURLErrorKey: url])
    }
    return image
}

func ink(_ hex: Int, alpha: CGFloat = 1) -> CGColor {
    CGColor(colorSpace: rgb, components: [
        CGFloat((hex >> 16) & 255) / 255, CGFloat((hex >> 8) & 255) / 255,
        CGFloat(hex & 255) / 255, alpha
    ])!
}

func compose(_ file: String, dark: Bool, title: String, subtitle: String) throws {
    let panel = try load("build/captures/\(dark ? "dark" : "light").png")
    let icon = try load("docs/images/icon.png")
    let c = CGContext(data: nil, width: Int(canvas.width), height: Int(canvas.height), bitsPerComponent: 8,
                      bytesPerRow: 0, space: rgb, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    c.interpolationQuality = .high

    let tones = dark ? [ink(0x303C4D), ink(0x151920), ink(0x0D0E11)] :
                       [ink(0xDAE5F3), ink(0xEFF3F8), ink(0xFBFCFD)]
    let gradient = CGGradient(colorsSpace: rgb, colors: tones as CFArray, locations: nil)!
    let center = CGPoint(x: 2010, y: 585)
    c.drawRadialGradient(gradient, startCenter: center, startRadius: 0,
                         endCenter: center, endRadius: 2240, options: .drawsAfterEndLocation)

    // Use the panel's own alpha mask to preserve the shape of the live SwiftUI view.
    let scale = min(920 / CGFloat(panel.width), 1270 / CGFloat(panel.height))
    let w = (CGFloat(panel.width) * scale).rounded()
    let h = (CGFloat(panel.height) * scale).rounded()
    let frame = CGRect(x: 1886 - w / 2, y: canvas.midY - h / 2, width: w, height: h).integral
    c.saveGState()
    c.setShadow(offset: CGSize(width: 0, height: -34), blur: 84,
                color: dark ? ink(0, alpha: 0.58) : ink(0x253650, alpha: 0.20))
    c.draw(panel, in: frame)
    c.restoreGState()

    func line(_ text: String, x: CGFloat, baseline: CGFloat, size: CGFloat, color: CGColor) {
        let string = NSAttributedString(string: text, attributes: [
            .font: NSFont.systemFont(ofSize: size, weight: .semibold),
            .foregroundColor: NSColor(cgColor: color)!,
            .kern: -size * 0.013
        ])
        let line = CTLineCreateWithAttributedString(string)
        let bounds = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
        precondition(x + bounds.width < frame.minX - 100, "Caption is too long for the layout.")
        c.textPosition = CGPoint(x: x - bounds.minX, y: baseline)
        CTLineDraw(line, c)
    }
    c.draw(icon, in: CGRect(x: 196, y: 938, width: 128, height: 128))
    line("Audio Mixer", x: 338, baseline: 979, size: 62, color: ink(dark ? 0xC9CDD4 : 0x505761))
    let heading = ink(dark ? 0xF9FAFD : 0x1B1D21)
    line(title, x: 208, baseline: 770, size: 154, color: heading)
    line(subtitle, x: 208, baseline: 605, size: 154, color: heading)

    let output = root.appendingPathComponent("docs/images/\(file).png")
    guard let writer = CGImageDestinationCreateWithURL(output as CFURL, UTType.png.identifier as CFString, 1, nil),
          let image = c.makeImage() else { throw CocoaError(.fileWriteUnknown) }
    CGImageDestinationAddImage(writer, image, nil)
    guard CGImageDestinationFinalize(writer) else { throw CocoaError(.fileWriteUnknown) }
}

try compose("mac-01", dark: false, title: "Set the volume", subtitle: "for each app.")
try compose("mac-02", dark: true, title: "Choose where", subtitle: "each app plays.")
