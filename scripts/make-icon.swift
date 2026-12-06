// Renders Presence's app icon at 1024×1024 and writes every macOS size into the
// asset catalog. Run from the repository root:  swift scripts/make-icon.swift
import AppKit

let size = 1024
let space = CGColorSpace(name: CGColorSpace.sRGB)!
guard let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                          space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { fatalError() }

func rgb(_ hex: UInt32, _ a: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255, alpha: a)
}

// Body: Apple's macOS grid puts an 824 pt rounded square inside the 1024 canvas.
let body = CGRect(x: 100, y: 100, width: 824, height: 824)
let bodyPath = CGPath(roundedRect: body, cornerWidth: 186, cornerHeight: 186, transform: nil)

// Drop shadow.
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -14), blur: 34, color: rgb(0x000000, 0.45))
ctx.addPath(bodyPath)
ctx.setFillColor(rgb(0x16171A))
ctx.fillPath()
ctx.restoreGState()

// Graphite gradient.
ctx.saveGState()
ctx.addPath(bodyPath)
ctx.clip()
let bg = CGGradient(colorsSpace: space, colors: [rgb(0x2E3136), rgb(0x18191C), rgb(0x0F1012)] as CFArray, locations: [0, 0.55, 1])!
ctx.drawLinearGradient(bg, start: CGPoint(x: 512, y: 924), end: CGPoint(x: 512, y: 100), options: [])
// Faint green bloom behind the mark.
let bloom = CGGradient(colorsSpace: space, colors: [rgb(0x3CCB7F, 0.20), rgb(0x3CCB7F, 0)] as CFArray, locations: [0, 1])!
ctx.drawRadialGradient(bloom, startCenter: CGPoint(x: 512, y: 512), startRadius: 0,
                       endCenter: CGPoint(x: 512, y: 512), endRadius: 380, options: [])
ctx.restoreGState()

// Hairline highlight on the top edge.
ctx.saveGState()
ctx.addPath(CGPath(roundedRect: body.insetBy(dx: 1.5, dy: 1.5), cornerWidth: 184, cornerHeight: 184, transform: nil))
ctx.setStrokeColor(rgb(0xFFFFFF, 0.10))
ctx.setLineWidth(3)
ctx.strokePath()
ctx.restoreGState()

let center = CGPoint(x: 512, y: 512)
let green = rgb(0x3CCB7F)

// Sensing arcs either side: the "field" Presence watches.
ctx.saveGState()
ctx.setLineCap(.round)
ctx.setLineWidth(20)
for (start, alpha) in [(CGFloat.pi, 0.38), (0, 0.38)] as [(CGFloat, CGFloat)] {
    ctx.setStrokeColor(rgb(0x3CCB7F, alpha))
    ctx.addArc(center: center, radius: 312, startAngle: start - 0.46, endAngle: start + 0.46, clockwise: false)
    ctx.strokePath()
}
ctx.restoreGState()

// Ring with a soft glow.
ctx.saveGState()
ctx.setShadow(offset: .zero, blur: 40, color: rgb(0x3CCB7F, 0.55))
ctx.setStrokeColor(green)
ctx.setLineWidth(40)
ctx.addEllipse(in: CGRect(x: center.x - 214, y: center.y - 214, width: 428, height: 428))
ctx.strokePath()
ctx.restoreGState()

// Centre dot.
ctx.saveGState()
let dot = CGRect(x: center.x - 74, y: center.y - 74, width: 148, height: 148)
ctx.addEllipse(in: dot)
ctx.clip()
let dotGradient = CGGradient(colorsSpace: space, colors: [rgb(0x6FE8A6), rgb(0x2FB36D)] as CFArray, locations: [0, 1])!
ctx.drawLinearGradient(dotGradient, start: CGPoint(x: 512, y: 586), end: CGPoint(x: 512, y: 438), options: [])
ctx.restoreGState()

let image = ctx.makeImage()!
let master = NSBitmapImageRep(cgImage: image)
let iconset = URL(fileURLWithPath: "Presence/Resources/Assets.xcassets/AppIcon.appiconset")

func write(_ pixels: Int, to name: String) {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                               bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    NSGraphicsContext.current?.imageInterpolation = .high
    master.draw(in: NSRect(x: 0, y: 0, width: pixels, height: pixels))
    NSGraphicsContext.restoreGraphicsState()
    try! rep.representation(using: .png, properties: [:])!.write(to: iconset.appendingPathComponent(name))
}

var images: [[String: String]] = []
for points in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let name = "icon_\(points)x\(points)\(scale == 2 ? "@2x" : "").png"
        write(points * scale, to: name)
        images.append(["idiom": "mac", "scale": "\(scale)x", "size": "\(points)x\(points)", "filename": name])
    }
}
let contents: [String: Any] = ["images": images, "info": ["author": "xcode", "version": 1]]
let json = try! JSONSerialization.data(withJSONObject: contents, options: [.prettyPrinted, .sortedKeys])
try! json.write(to: iconset.appendingPathComponent("Contents.json"))
print("Wrote \(images.count) icon sizes")
