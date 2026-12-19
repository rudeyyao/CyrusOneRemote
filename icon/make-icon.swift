// Draws the app icon (white remote on blue) and writes icon/AppIcon.icns.
// Run from the project folder: swiftc icon/make-icon.swift -o /tmp/make-icon && /tmp/make-icon
import AppKit

func rgb(_ hex: Int, _ a: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255,
            blue: CGFloat(hex & 255) / 255, alpha: a)
}
let space = CGColorSpace(name: CGColorSpace.sRGB)!

func render(_ px: Int) -> Data {
    let c = CGContext(data: nil, width: px, height: px, bitsPerComponent: 8, bytesPerRow: 0,
                      space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    c.scaleBy(x: CGFloat(px) / 1024, y: CGFloat(px) / 1024)   // draw on a 1024 grid, origin bottom-left
    let small = px <= 32                                      // fewer details at tiny sizes

    func rounded(_ r: CGRect, _ radius: CGFloat) -> CGPath {
        CGPath(roundedRect: r, cornerWidth: radius, cornerHeight: radius, transform: nil)
    }
    func fill(_ p: CGPath, _ color: CGColor) { c.addPath(p); c.setFillColor(color); c.fillPath() }
    func gradient(_ p: CGPath, _ top: Int, _ bottom: Int) {
        let b = p.boundingBox
        c.saveGState(); c.addPath(p); c.clip()
        let g = CGGradient(colorsSpace: space, colors: [rgb(top), rgb(bottom)] as CFArray, locations: [0, 1])!
        c.drawLinearGradient(g, start: CGPoint(x: b.midX, y: b.maxY), end: CGPoint(x: b.midX, y: b.minY), options: [])
        c.restoreGState()
    }
    func dot(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat, _ color: CGColor) {
        fill(CGPath(ellipseIn: CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r), transform: nil), color)
    }

    // Blue ground, on the standard macOS 824 pt tile
    gradient(rounded(CGRect(x: 100, y: 100, width: 824, height: 824), 185), 0x3D9BFF, 0x0A46C4)

    // Wireless arcs either side of the remote
    c.setStrokeColor(rgb(0xFFFFFF, 0.85)); c.setLineCap(.round); c.setLineWidth(small ? 48 : 30)
    for r: CGFloat in small ? [250] : [215, 290] {
        for mid in [CGFloat.zero, .pi] {
            c.addArc(center: CGPoint(x: 512, y: 600), radius: r, startAngle: mid - 0.55, endAngle: mid + 0.55, clockwise: false)
            c.strokePath()
        }
    }

    // Remote body
    let body = rounded(CGRect(x: 377, y: 192, width: 270, height: 640), 86)
    c.saveGState()
    c.setShadow(offset: CGSize(width: 0, height: -CGFloat(px) * 0.014), blur: CGFloat(px) * 0.035, color: rgb(0x04205E, 0.45))
    fill(body, rgb(0xFFFFFF))
    c.restoreGState()
    gradient(body, 0xFFFFFF, 0xE3ECFA)

    // Volume dial
    let blue = rgb(0x1259DB)
    dot(512, 690, 88, blue)
    fill(rounded(CGRect(x: 500, y: 706, width: 24, height: 54), 12), rgb(0xFFFFFF))

    // Buttons
    if small {
        for y: CGFloat in [500, 350] { fill(rounded(CGRect(x: 432, y: y - 34, width: 160, height: 68), 34), blue) }
    } else {
        for y: CGFloat in [522, 424, 326] { for x: CGFloat in [456, 568] { dot(x, y, 34, blue) } }
    }
    let rep = NSBitmapImageRep(cgImage: c.makeImage()!)
    return rep.representation(using: .png, properties: [:])!
}

let fm = FileManager.default
let set = fm.temporaryDirectory.appendingPathComponent("AppIcon.iconset")
try? fm.removeItem(at: set)
try fm.createDirectory(at: set, withIntermediateDirectories: true)
for s in [16, 32, 128, 256, 512] {
    try render(s).write(to: set.appendingPathComponent("icon_\(s)x\(s).png"))
    try render(s * 2).write(to: set.appendingPathComponent("icon_\(s)x\(s)@2x.png"))
}
let p = Process()
p.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
p.arguments = ["-c", "icns", set.path, "-o", "icon/AppIcon.icns"]
try p.run(); p.waitUntilExit()
print(p.terminationStatus == 0 ? "Wrote icon/AppIcon.icns" : "iconutil failed")
