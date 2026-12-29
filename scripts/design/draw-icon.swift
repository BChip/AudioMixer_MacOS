// swift scripts/design/draw-icon.swift
// Draw each macOS icon representation with Core Graphics, then package it with iconutil.
import AppKit

let rgb = CGColorSpace(name: CGColorSpace.sRGB)!
func color(_ hex: Int, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(colorSpace: rgb, components: [
        CGFloat(hex >> 16 & 255) / 255, CGFloat(hex >> 8 & 255) / 255,
        CGFloat(hex & 255) / 255, alpha
    ])!
}

// Continuous corners and a transparent margin for traditional macOS ICNS files.
func housing(inset: CGFloat) -> CGPath {
    let p = CGMutablePath()
    let side = 512 - inset
    p.move(to: CGPoint(x: side, y: 0))
    for i in 0..<4 {
        let turn = CGAffineTransform(rotationAngle: CGFloat(i) * .pi/2)
        p.addLine(to: CGPoint(x: side, y: 0.35 * side), transform: turn)
        p.addCurve(to: CGPoint(x: 0.87 * side, y: 0.87 * side),
                   control1: CGPoint(x: side, y: 0.64 * side),
                   control2: CGPoint(x: 0.97 * side, y: 0.77 * side), transform: turn)
        p.addCurve(to: CGPoint(x: 0.35 * side, y: side),
                   control1: CGPoint(x: 0.77 * side, y: 0.97 * side),
                   control2: CGPoint(x: 0.64 * side, y: side), transform: turn)
    }
    p.closeSubpath()
    var move = CGAffineTransform(translationX: 512, y: 512)
    return p.copy(using: &move)!
}

extension CGContext {
    func isolated(_ body: () -> Void) {
        saveGState()
        body()
        restoreGState()
    }

    func paint(_ path: CGPath, _ ink: CGColor) {
        setFillColor(ink)
        addPath(path)
        fillPath()
    }

    func shade(_ path: CGPath, _ colors: [CGColor]) {
        isolated {
            addPath(path)
            clip()
            let r = path.boundingBoxOfPath
            let a = CGPoint(x: r.midX, y: r.maxY)
            let b = CGPoint(x: r.midX, y: r.minY)
            let gradient = CGGradient(colorsSpace: rgb, colors: colors as CFArray, locations: nil)!
            drawLinearGradient(gradient, start: a, end: b, options: [])
        }
    }
}

func draw(_ pixels: Int) -> Data {
    let c = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0,
                      space: rgb, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    let scale = CGFloat(pixels) / 1024
    let tiny = pixels <= 32
    c.scaleBy(x: scale, y: scale)
    c.isolated {
        c.setShadow(offset: CGSize(width: 0, height: -14 * scale), blur: 29 * scale, color: color(0, 0.25))
        c.paint(housing(inset: 100), color(0x007AFF))
    }
    c.shade(housing(inset: 100), [color(0x87CEF9), color(0x0074E9), color(0x005ECE)])
    c.shade(housing(inset: 104), [color(0x2BA4FF), color(0x087DF9), color(0x0068EB)])

    func fader(_ center: CGFloat, _ level: CGFloat) {
        // Increase the stroke weight and snap to the grid for Finder list sizes.
        let x = tiny ? (center / 32).rounded() * 32 : center
        let y = tiny ? (level * scale).rounded() / scale : level
        let width: CGFloat = tiny ? 64 : 46
        let radius: CGFloat = pixels == 16 ? 92 : tiny ? 85 : 77

        c.setLineWidth(width)
        c.setLineCap(.round)
        c.setStrokeColor(color(0xFFFFFF, 0.6))
        c.strokeLineSegments(between: [CGPoint(x: x, y: 755), CGPoint(x: x, y: y)])
        c.setStrokeColor(color(0xFFFFFF))
        c.strokeLineSegments(between: [CGPoint(x: x, y: 269), CGPoint(x: x, y: y)])
        let thumb = CGPath(ellipseIn: CGRect(x: x-radius, y: y-radius, width: radius * 2, height: radius * 2),
                           transform: nil)
        c.isolated {
            c.setShadow(offset: CGSize(width: 0, height: -6 * scale), blur: 11 * scale, color: color(0x003693, 0.32))
            c.paint(thumb, color(0xFFFFFF))
        }
    }
    fader(306, 516)
    fader(512, 646)
    fader(718, 378)
    let rep = NSBitmapImageRep(cgImage: c.makeImage()!)
    return rep.representation(using: .png, properties: [:])!
}

let files = FileManager.default
let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
let catalog = root.appendingPathComponent("Resources/Assets.xcassets")
let assets = catalog.appendingPathComponent("AppIcon.appiconset")
let docs = root.appendingPathComponent("docs/images")
let iconset = files.temporaryDirectory.appendingPathComponent("\(UUID()).iconset")
for folder in [assets, docs, iconset] {
    try files.createDirectory(at: folder, withIntermediateDirectories: true)
}
defer { try? files.removeItem(at: iconset) }

var images: [[String: String]] = []
for points in [16, 32, 128, 256, 512] {
    for factor in [1, 2] {
        let size = "\(points)x\(points)"
        let name = "icon_\(size)\(factor == 2 ? "@2x" : "").png"
        let png = draw(points * factor)
        try png.write(to: assets.appendingPathComponent(name))
        try png.write(to: iconset.appendingPathComponent(name))
        if points == 256 && factor == 1 { try png.write(to: docs.appendingPathComponent("icon.png")) }
        images.append(["filename": name, "idiom": "mac", "scale": "\(factor)x", "size": size])
    }
}
var index: [String: Any] = ["info": ["author": "xcode", "version": 1]]
for folder in [catalog, assets] {
    let data = try JSONSerialization.data(withJSONObject: index, options: [.prettyPrinted, .sortedKeys])
    try (data + Data([10])).write(to: folder.appendingPathComponent("Contents.json"))
    index["images"] = images
}

let icns = root.appendingPathComponent("Resources/AppIcon.icns")
let iconutil = Process()
iconutil.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
iconutil.arguments = ["-c", "icns", iconset.path, "-o", icns.path]
try iconutil.run()
iconutil.waitUntilExit()
if iconutil.terminationStatus != 0 {
    throw NSError(domain: "iconutil", code: Int(iconutil.terminationStatus))
}
