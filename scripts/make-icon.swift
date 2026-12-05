// Renders the Eko app icon as PNG at the given size: the Library's studio-mic mark (EkoMark in
// Sources/EkoApp/Library/Theme.swift) in newsprint ink on a cream paper square, with an oxblood recording light.
// usage: swift make-icon.swift <size> <output.png>
import AppKit

let size = Int(CommandLine.arguments[1])!
let output = CommandLine.arguments[2]
let s = CGFloat(size)

func rgb(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat(hex >> 16 & 0xff) / 255, green: CGFloat(hex >> 8 & 0xff) / 255,
            blue: CGFloat(hex & 0xff) / 255, alpha: alpha)
}
let paper = rgb(0xf8f4e8), rule = rgb(0x201e19, 0.18), ink = rgb(0x1b1a17), accent = rgb(0x8a1f11)

let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                    space: CGColorSpace(name: CGColorSpace.sRGB)!,
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
// Draw top-down, like the 64-point grid EkoMark uses.
ctx.translateBy(x: 0, y: s); ctx.scaleBy(x: 1, y: -1)

// Paper square (macOS icon grid: ~10% margin, ~22% corner radius) with a faint rule.
let tile = CGRect(x: 0, y: 0, width: s, height: s).insetBy(dx: s * 0.1, dy: s * 0.1)
let tilePath = CGPath(roundedRect: tile, cornerWidth: tile.width * 0.225, cornerHeight: tile.width * 0.225, transform: nil)
ctx.addPath(tilePath); ctx.setFillColor(paper); ctx.fillPath()
ctx.addPath(tilePath); ctx.setStrokeColor(rule); ctx.setLineWidth(max(1, s / 256)); ctx.strokePath()

// The mic: its 64-grid drawing (x 13…55, y 4…59) centred in the tile at ~60% of its width.
let k = tile.width * 0.6 / 64
ctx.translateBy(x: tile.midX - 33 * k, y: tile.midY - 31.5 * k)
func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x * k, y: y * k) }
ctx.setStrokeColor(ink); ctx.setLineCap(.round)

ctx.setLineWidth(4 * k)
ctx.addPath(CGPath(roundedRect: CGRect(x: 21 * k, y: 4 * k, width: 22 * k, height: 34 * k),
                   cornerWidth: 11 * k, cornerHeight: 11 * k, transform: nil))
ctx.strokePath()
ctx.setLineWidth(2.5 * k)
for (y, x0, x1): (CGFloat, CGFloat, CGFloat) in [(15, 26, 38), (21, 25, 39), (27, 26, 38)] {
    ctx.move(to: p(x0, y)); ctx.addLine(to: p(x1, y))
}
ctx.strokePath()
ctx.setLineWidth(4 * k)
ctx.addArc(center: p(32, 30), radius: 19 * k, startAngle: .pi, endAngle: 0, clockwise: true)
ctx.strokePath()
ctx.move(to: p(32, 49)); ctx.addLine(to: p(32, 58))
ctx.move(to: p(22, 59)); ctx.addLine(to: p(42, 59))
ctx.strokePath()
ctx.setFillColor(accent)
ctx.fillEllipse(in: CGRect(x: 45 * k, y: 5 * k, width: 10 * k, height: 10 * k))

let rep = NSBitmapImageRep(cgImage: ctx.makeImage()!)
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: output))
