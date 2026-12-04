// Draws the app icon: two eyes looking down from under a gray notch on a black tile.
// Run from the repository root: swift icon/make-icon.swift
import AppKit

func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CGColor { CGColor(srgbRed: r / 255, green: g / 255, blue: b / 255, alpha: a) }

// Everything is laid out on a 1024 canvas with the origin at the top left.
func render(_ pixels: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    defer { NSGraphicsContext.restoreGraphicsState() }
    let graphics = NSGraphicsContext(bitmapImageRep: rep)!
    NSGraphicsContext.current = graphics
    let c = graphics.cgContext
    let scale = CGFloat(pixels) / 1024
    c.translateBy(x: 0, y: CGFloat(pixels)); c.scaleBy(x: scale, y: -scale)

    // Shadows ignore the transform, so they are scaled by hand; a positive drop points down the canvas.
    func shadowed(_ drop: CGFloat, _ blur: CGFloat, _ alpha: CGFloat, _ draw: () -> Void) {
        c.saveGState(); c.setShadow(offset: CGSize(width: 0, height: -drop * scale), blur: blur * scale, color: rgb(0, 0, 0, alpha)); draw(); c.restoreGState()
    }
    func gradient(_ path: CGPath, _ top: CGColor, _ bottom: CGColor, from: CGFloat, to: CGFloat) {
        c.saveGState(); c.addPath(path); c.clip()
        let colors = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: [top, bottom] as CFArray, locations: [0, 1])!
        c.drawLinearGradient(colors, start: CGPoint(x: 512, y: from), end: CGPoint(x: 512, y: to), options: [])
        c.restoreGState()
    }
    func eye(_ x: CGFloat) {
        let y: CGFloat = 542, width: CGFloat = 226, height: CGFloat = 322
        shadowed(8, 18, 0.25) { c.setFillColor(rgb(255, 255, 255)); c.fillEllipse(in: CGRect(x: x - width / 2, y: y - height / 2, width: width, height: height)) }
        // The pupil rests low in the eye: looking down.
        let r = width * 0.30, center = y + height / 2 - r - height * 0.075
        c.setFillColor(rgb(14, 14, 18)); c.fillEllipse(in: CGRect(x: x - r, y: center - r, width: 2 * r, height: 2 * r))
        c.setFillColor(rgb(255, 255, 255)); c.fillEllipse(in: CGRect(x: x + r * 0.18, y: center - r * 0.62, width: r * 0.42, height: r * 0.42))
    }

    let tile = CGPath(roundedRect: CGRect(x: 100, y: 100, width: 824, height: 824), cornerWidth: 186, cornerHeight: 186, transform: nil)
    shadowed(12, 28, 0.30) { c.addPath(tile); c.setFillColor(rgb(4, 4, 6)); c.fillPath() }
    c.addPath(tile); c.clip()
    gradient(tile, rgb(30, 31, 37), rgb(4, 4, 6), from: 100, to: 924)
    eye(384); eye(640)

    let notch = CGMutablePath()
    notch.move(to: CGPoint(x: 100, y: 100)); notch.addLine(to: CGPoint(x: 924, y: 100))
    notch.addCurve(to: CGPoint(x: 800, y: 310), control1: CGPoint(x: 842, y: 100), control2: CGPoint(x: 812, y: 184))
    notch.addQuadCurve(to: CGPoint(x: 710, y: 386), control: CGPoint(x: 786, y: 386))
    notch.addLine(to: CGPoint(x: 314, y: 386))
    notch.addQuadCurve(to: CGPoint(x: 224, y: 310), control: CGPoint(x: 238, y: 386))
    notch.addCurve(to: CGPoint(x: 100, y: 100), control1: CGPoint(x: 212, y: 184), control2: CGPoint(x: 182, y: 100))
    notch.closeSubpath()
    shadowed(18, 34, 0.75) { c.addPath(notch); c.setFillColor(rgb(98, 100, 110)); c.fillPath() }
    gradient(notch, rgb(150, 152, 162), rgb(98, 100, 110), from: 100, to: 386)

    graphics.flushGraphics()
    return rep.representation(using: .png, properties: [:])!
}

let files = FileManager.default
let set = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("AppIcon.iconset")
try? files.removeItem(at: set)
try files.createDirectory(at: set, withIntermediateDirectories: true)
for points in [16, 32, 128, 256, 512] {
    try render(points).write(to: set.appendingPathComponent("icon_\(points)x\(points).png"))
    try render(points * 2).write(to: set.appendingPathComponent("icon_\(points)x\(points)@2x.png"))
}
let pack = Process()
pack.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
pack.arguments = ["-c", "icns", set.path, "-o", "icon/AppIcon.icns"]
try pack.run(); pack.waitUntilExit()
guard pack.terminationStatus == 0 else { exit(1) }
try render(256).write(to: URL(fileURLWithPath: "docs/icon.png"))
try files.removeItem(at: set)
print("Wrote icon/AppIcon.icns and docs/icon.png")
