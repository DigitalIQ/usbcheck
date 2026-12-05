import AppKit
// Zeichnet das App-Icon: Verlauf, Kabelstecker, grüner Haken.
let out = CommandLine.arguments[1]
func render(_ px: Int) -> Data {
    let s = CGFloat(px)
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let inset = s * 0.1
    let r = NSRect(x: inset, y: inset, width: s - 2 * inset, height: s - 2 * inset)
    let path = NSBezierPath(roundedRect: r, xRadius: r.width * 0.225, yRadius: r.width * 0.225)
    NSGradient(colors: [NSColor(red: 0.12, green: 0.16, blue: 0.24, alpha: 1), NSColor(red: 0.05, green: 0.07, blue: 0.11, alpha: 1)])!
        .draw(in: path, angle: -90)
    NSColor.white.withAlphaComponent(0.08).setStroke(); path.lineWidth = s * 0.006; path.stroke()
    let cfg = NSImage.SymbolConfiguration(pointSize: s * 0.42, weight: .medium)
        .applying(.init(paletteColors: [NSColor(red: 0.85, green: 0.9, blue: 1, alpha: 1)]))
    if let sym = NSImage(systemSymbolName: "cable.connector", accessibilityDescription: nil)?.withSymbolConfiguration(cfg) {
        let sz = sym.size
        sym.draw(in: NSRect(x: (s - sz.width) / 2 - s * 0.04, y: (s - sz.height) / 2 + s * 0.02, width: sz.width, height: sz.height))
    }
    let d = s * 0.26
    let dot = NSRect(x: r.maxX - d - s * 0.05, y: r.minY + s * 0.05, width: d, height: d)
    NSColor(red: 0.2, green: 0.8, blue: 0.4, alpha: 1).setFill(); NSBezierPath(ovalIn: dot).fill()
    let ck = NSImage.SymbolConfiguration(pointSize: d * 0.55, weight: .heavy).applying(.init(paletteColors: [.white]))
    if let c = NSImage(systemSymbolName: "checkmark", accessibilityDescription: nil)?.withSymbolConfiguration(ck) {
        c.draw(in: NSRect(x: dot.midX - c.size.width / 2, y: dot.midY - c.size.height / 2, width: c.size.width, height: c.size.height))
    }
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}
var images: [[String: String]] = []
for (pt, scales) in [(16, [1, 2]), (32, [1, 2]), (128, [1, 2]), (256, [1, 2]), (512, [1, 2])] {
    for sc in scales {
        let name = "icon_\(pt)x\(pt)@\(sc)x.png"
        try! render(pt * sc).write(to: URL(fileURLWithPath: out).appendingPathComponent(name))
        images.append(["idiom": "mac", "size": "\(pt)x\(pt)", "scale": "\(sc)x", "filename": name])
    }
}
let json: [String: Any] = ["images": images, "info": ["author": "xcode", "version": 1]]
try! JSONSerialization.data(withJSONObject: json, options: .prettyPrinted).write(to: URL(fileURLWithPath: out).appendingPathComponent("Contents.json"))
