// Draws the app icon: xcrun swift MakeIcon.swift out.png (1024 × 1024). build.sh makes the other sizes.
import AppKit

let out = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "icon-1024.png"
let size = 1024
let space = CGColorSpace(name: CGColorSpace.sRGB)!
let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!

func color(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
}

// The tile: macOS's grid, 824 pt with a soft shadow.
let tile = CGRect(x: 100, y: 100, width: 824, height: 824)
let tilePath = CGPath(roundedRect: tile, cornerWidth: 185, cornerHeight: 185, transform: nil)
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -10), blur: 24, color: color(0x000000, 0.35))
ctx.addPath(tilePath)
ctx.setFillColor(color(0x1B1E4B))
ctx.fillPath()
ctx.restoreGState()

ctx.saveGState()
ctx.addPath(tilePath)
ctx.clip()
let gradient = CGGradient(colorsSpace: space, colors: [color(0x3A3F9E), color(0x15173A)] as CFArray, locations: [0, 1])!
ctx.drawLinearGradient(gradient, start: CGPoint(x: 300, y: 924), end: CGPoint(x: 724, y: 100), options: [])
ctx.restoreGState()

// Viewfinder corners.
ctx.setStrokeColor(color(0xFFFFFF, 0.95))
ctx.setLineWidth(42)
ctx.setLineCap(.round)
ctx.setLineJoin(.round)
let frame = CGRect(x: 240, y: 240, width: 544, height: 544), arm: CGFloat = 130
for (corner, dx, dy) in [(CGPoint(x: frame.minX, y: frame.minY), 1.0, 1.0), (CGPoint(x: frame.maxX, y: frame.minY), -1.0, 1.0),
                         (CGPoint(x: frame.minX, y: frame.maxY), 1.0, -1.0), (CGPoint(x: frame.maxX, y: frame.maxY), -1.0, -1.0)] {
    ctx.move(to: CGPoint(x: corner.x, y: corner.y + dy * arm))
    ctx.addLine(to: corner)
    ctx.addLine(to: CGPoint(x: corner.x + dx * arm, y: corner.y))
    ctx.strokePath()
}

// The arrow, same shape as the app draws.
let from = CGPoint(x: 345, y: 345), to = CGPoint(x: 690, y: 690)
let length = hypot(to.x - from.x, to.y - from.y)
let ux = (to.x - from.x) / length, uy = (to.y - from.y) / length, nx = -uy, ny = ux
let headLength: CGFloat = 210, headHalf: CGFloat = 110, shaftHalf: CGFloat = 36, tailHalf: CGFloat = 16
let bx = to.x - ux * headLength, by = to.y - uy * headLength
let arrow = CGMutablePath()
arrow.move(to: CGPoint(x: from.x + nx * tailHalf, y: from.y + ny * tailHalf))
arrow.addLine(to: CGPoint(x: bx + nx * shaftHalf, y: by + ny * shaftHalf))
arrow.addLine(to: CGPoint(x: bx + nx * headHalf, y: by + ny * headHalf))
arrow.addLine(to: to)
arrow.addLine(to: CGPoint(x: bx - nx * headHalf, y: by - ny * headHalf))
arrow.addLine(to: CGPoint(x: bx - nx * shaftHalf, y: by - ny * shaftHalf))
arrow.addLine(to: CGPoint(x: from.x - nx * tailHalf, y: from.y - ny * tailHalf))
arrow.closeSubpath()
ctx.addPath(arrow)
ctx.setLineWidth(26)
ctx.setStrokeColor(color(0xFFFFFF))
ctx.strokePath()
ctx.addPath(arrow)
ctx.setFillColor(color(0xFF3B30))
ctx.fillPath()

let rep = NSBitmapImageRep(cgImage: ctx.makeImage()!)
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
