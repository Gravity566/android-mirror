// Usage: swift tools/make_icon.swift <output folder>
// Draws the Android Mirror logo at every macOS icon size.
import AppKit

func render(_ px: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let s = CGFloat(px)
    let m = s * 0.0977
    let rect = CGRect(x: m, y: m, width: s - 2 * m, height: s - 2 * m)

    // Background: blue to teal
    let bg = NSBezierPath(roundedRect: rect, xRadius: rect.width * 0.2237, yRadius: rect.width * 0.2237)
    NSGraphicsContext.current!.cgContext.saveGState()
    bg.addClip()
    NSGradient(colors: [NSColor(red: 0.145, green: 0.388, blue: 0.922, alpha: 1),
                        NSColor(red: 0.024, green: 0.714, blue: 0.831, alpha: 1)])!
        .draw(in: rect, angle: -45)
    NSGraphicsContext.current!.cgContext.restoreGState()

    // Phone
    let pw = rect.width * 0.38, ph = rect.width * 0.64
    let phone = CGRect(x: rect.midX - pw / 2, y: rect.midY - ph / 2, width: pw, height: ph)
    NSColor.white.setFill()
    NSBezierPath(roundedRect: phone, xRadius: pw * 0.16, yRadius: pw * 0.16).fill()
    let inset = pw * 0.09
    let screen = CGRect(x: phone.minX + inset, y: phone.minY + inset * 1.6,
                        width: pw - 2 * inset, height: ph - inset * 3.2)
    NSColor(red: 0.114, green: 0.306, blue: 0.847, alpha: 1).setFill()
    NSBezierPath(roundedRect: screen, xRadius: pw * 0.08, yRadius: pw * 0.08).fill()

    // Signal arcs (mirroring)
    let c = CGPoint(x: screen.midX, y: screen.minY + ph * 0.2)
    NSColor.white.setStroke()
    for r in [ph * 0.09, ph * 0.18, ph * 0.27] {
        let a = NSBezierPath()
        a.appendArc(withCenter: c, radius: r, startAngle: 45, endAngle: 135)
        a.lineWidth = ph * 0.04
        a.lineCapStyle = .round
        a.stroke()
    }
    NSColor.white.setFill()
    NSBezierPath(ovalIn: CGRect(x: c.x - ph * 0.03, y: c.y - ph * 0.03, width: ph * 0.06, height: ph * 0.06)).fill()

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

let out = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "AppIcon.iconset"
try FileManager.default.createDirectory(atPath: out, withIntermediateDirectories: true)
let sizes: [(String, Int)] = [
    ("icon_16x16", 16), ("icon_16x16@2x", 32), ("icon_32x32", 32), ("icon_32x32@2x", 64),
    ("icon_128x128", 128), ("icon_128x128@2x", 256), ("icon_256x256", 256), ("icon_256x256@2x", 512),
    ("icon_512x512", 512), ("icon_512x512@2x", 1024),
]
for (name, px) in sizes { try render(px).write(to: URL(fileURLWithPath: "\(out)/\(name).png")) }
print("wrote \(sizes.count) icons to \(out)")
