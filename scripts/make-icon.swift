// Draws the 1024×1024 app icon master and writes it to the path given as the first argument.
// Regenerate the asset catalog with: scripts/make-icon.sh
import AppKit

let size: CGFloat = 1024
let out = CommandLine.arguments.dropFirst().first ?? "icon_1024.png"

let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size), pixelsHigh: Int(size),
                           bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                           colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
let ctx = NSGraphicsContext.current!.cgContext
let rgb = CGColorSpaceCreateDeviceRGB()
func color(_ hex: UInt32, _ a: CGFloat = 1) -> CGColor {
    CGColor(red: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255, alpha: a)
}

// macOS icon grid: 824×824 body centred on the 1024 canvas, ~185 pt corner radius.
let body = CGRect(x: 100, y: 100, width: 824, height: 824)
let bodyPath = CGPath(roundedRect: body, cornerWidth: 185, cornerHeight: 185, transform: nil)

// Drop shadow under the body.
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -12), blur: 28, color: color(0x000000, 0.35))
ctx.addPath(bodyPath); ctx.setFillColor(color(0x1B1446)); ctx.fillPath()
ctx.restoreGState()

// Body: deep indigo → violet → magenta gradient.
ctx.saveGState()
ctx.addPath(bodyPath); ctx.clip()
let bg = CGGradient(colorsSpace: rgb, colors: [color(0x120E3A), color(0x4B1FA8), color(0xD13C8F)] as CFArray,
                    locations: [0, 0.55, 1])!
ctx.drawLinearGradient(bg, start: CGPoint(x: body.minX, y: body.minY),
                       end: CGPoint(x: body.maxX, y: body.maxY), options: [])

// Soft glow behind the play button.
let glow = CGGradient(colorsSpace: rgb, colors: [color(0xFFFFFF, 0.28), color(0xFFFFFF, 0)] as CFArray,
                      locations: [0, 1])!
ctx.drawRadialGradient(glow, startCenter: CGPoint(x: 512, y: 512), startRadius: 0,
                       endCenter: CGPoint(x: 512, y: 512), endRadius: 400, options: [])

// Film-strip sprocket holes along the top and bottom edges.
for row in [body.minY + 38, body.maxY - 38 - 34] {
    var x = body.minX + 78
    while x + 44 <= body.maxX - 70 {
        let hole = CGPath(roundedRect: CGRect(x: x, y: row, width: 44, height: 34),
                          cornerWidth: 9, cornerHeight: 9, transform: nil)
        ctx.addPath(hole); ctx.setFillColor(color(0xFFFFFF, 0.16)); ctx.fillPath()
        x += 78
    }
}

// Top highlight for a glassy sheen.
let sheen = CGGradient(colorsSpace: rgb, colors: [color(0xFFFFFF, 0.18), color(0xFFFFFF, 0)] as CFArray,
                       locations: [0, 1])!
ctx.drawLinearGradient(sheen, start: CGPoint(x: 512, y: body.maxY),
                       end: CGPoint(x: 512, y: body.midY + 60), options: [])
ctx.restoreGState()

// Translucent disc.
let disc = CGRect(x: 512 - 250, y: 512 - 250, width: 500, height: 500)
ctx.addEllipse(in: disc); ctx.setFillColor(color(0xFFFFFF, 0.14)); ctx.fillPath()
ctx.addEllipse(in: disc.insetBy(dx: 6, dy: 6)); ctx.setStrokeColor(color(0xFFFFFF, 0.55))
ctx.setLineWidth(12); ctx.strokePath()

// Play triangle with rounded corners, optically centred (nudged right).
let r: CGFloat = 190, cx: CGFloat = 512 + 28, cy: CGFloat = 512
let pts = (0..<3).map { i -> CGPoint in
    let a = CGFloat(i) * 2 * .pi / 3
    return CGPoint(x: cx + r * cos(a), y: cy + r * sin(a))
}
let tri = CGMutablePath()
tri.move(to: CGPoint(x: (pts[0].x + pts[1].x) / 2, y: (pts[0].y + pts[1].y) / 2))
for i in 1...3 {
    tri.addArc(tangent1End: pts[i % 3], tangent2End: pts[(i + 1) % 3], radius: 36)
}
tri.closeSubpath()
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -8), blur: 20, color: color(0x1B0F4A, 0.45))
ctx.addPath(tri); ctx.setFillColor(color(0xFFFFFF)); ctx.fillPath()
ctx.restoreGState()

NSGraphicsContext.current = nil
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
print("Wrote \(out)")
