// Az appikon kirajzolása: swift scripts/make-icon.swift <kimeneti .icns>
// Egy "n" betű, amelynek jobb szára letöltésnyíl.
import AppKit

func color(_ hex: UInt32, _ a: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: a)
}

func draw(_ px: Int) -> CGImage {
    let ctx = CGContext(data: nil, width: px, height: px, bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.scaleBy(x: CGFloat(px) / 1024, y: CGFloat(px) / 1024)

    // A macOS sablon: 1024-es vászon, 824-es lekerekített négyzet, alatta lágy árnyék.
    let body = CGPath(roundedRect: CGRect(x: 100, y: 100, width: 824, height: 824), cornerWidth: 185, cornerHeight: 185, transform: nil)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -10 * CGFloat(px) / 1024), blur: 24 * CGFloat(px) / 1024, color: color(0, 0.35))
    ctx.addPath(body); ctx.setFillColor(color(0x629A00)); ctx.fillPath()
    ctx.restoreGState()

    ctx.saveGState()
    ctx.addPath(body); ctx.clip()
    let gradient = CGGradient(colorsSpace: nil, colors: [color(0x86C61A), color(0x629A00), color(0x3F6400)] as CFArray, locations: [0, 0.5, 1])!
    ctx.drawLinearGradient(gradient, start: CGPoint(x: 512, y: 924), end: CGPoint(x: 512, y: 100), options: [])
    ctx.addPath(body); ctx.setStrokeColor(color(0xFFFFFF, 0.22)); ctx.setLineWidth(8); ctx.strokePath()
    ctx.restoreGState()

    // Kis méretben vastagabb vonal kell, hogy a betű olvasható maradjon.
    let w: CGFloat = px <= 32 ? 132 : 116
    let left: CGFloat = 312, right: CGFloat = 634, top: CGFloat = 742, base: CGFloat = 288
    let n = CGMutablePath()
    n.move(to: CGPoint(x: left, y: base)); n.addLine(to: CGPoint(x: left, y: top))
    n.move(to: CGPoint(x: left, y: 560))
    n.addCurve(to: CGPoint(x: right, y: 560), control1: CGPoint(x: left, y: 740), control2: CGPoint(x: right, y: 740))
    n.addLine(to: CGPoint(x: right, y: base + 110))
    let glyph = CGMutablePath()
    glyph.addPath(n.copy(strokingWithWidth: w, lineCap: .butt, lineJoin: .round, miterLimit: 4))
    let half: CGFloat = px <= 32 ? 158 : 142
    glyph.move(to: CGPoint(x: right - half, y: base + 128))
    glyph.addLine(to: CGPoint(x: right + half, y: base + 128))
    glyph.addLine(to: CGPoint(x: right, y: base - 22))
    glyph.closeSubpath()
    ctx.setShadow(offset: CGSize(width: 0, height: -6 * CGFloat(px) / 1024), blur: 14 * CGFloat(px) / 1024, color: color(0x1E3000, 0.45))
    ctx.beginTransparencyLayer(auxiliaryInfo: nil)
    ctx.setFillColor(color(0xFFFFFF))
    ctx.addPath(glyph); ctx.fillPath(using: .winding)
    ctx.endTransparencyLayer()
    return ctx.makeImage()!
}

let out = URL(fileURLWithPath: CommandLine.arguments[1])
let set = out.deletingPathExtension().appendingPathExtension("iconset")
try? FileManager.default.removeItem(at: set)
try FileManager.default.createDirectory(at: set, withIntermediateDirectories: true)
for size in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let png = NSBitmapImageRep(cgImage: draw(size * scale)).representation(using: .png, properties: [:])!
        try png.write(to: set.appendingPathComponent("icon_\(size)x\(size)\(scale == 2 ? "@2x" : "").png"))
    }
}
let p = Process()
p.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
p.arguments = ["-c", "icns", set.path, "-o", out.path]
try p.run(); p.waitUntilExit()
if CommandLine.arguments.count < 3 { try FileManager.default.removeItem(at: set) }
exit(p.terminationStatus)
