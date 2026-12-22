// Draws the app icon: a usage gauge around three bars. After changing it, run from the project folder:
//   swift Icon/make-icon.swift && iconutil -c icns Icon/AppIcon.iconset -o Icon/AppIcon.icns
import AppKit

func draw(_ pixels: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let c = NSGraphicsContext.current!.cgContext
    c.scaleBy(x: CGFloat(pixels) / 1024, y: CGFloat(pixels) / 1024) // drawn on Apple's 1024-point grid

    let tile = NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824), xRadius: 186, yRadius: 186)
    NSGradient(starting: NSColor(srgbRed: 0.16, green: 0.20, blue: 0.42, alpha: 1),
               ending: NSColor(srgbRed: 0.07, green: 0.09, blue: 0.20, alpha: 1))!.draw(in: tile, angle: -90)

    // The gauge: open at the bottom, about two thirds full.
    func arc(to end: CGFloat, _ color: NSColor) {
        let path = NSBezierPath()
        path.appendArc(withCenter: NSPoint(x: 512, y: 500), radius: 275, startAngle: 225, endAngle: end, clockwise: true)
        path.lineWidth = 78
        path.lineCapStyle = .round
        color.setStroke()
        path.stroke()
    }
    arc(to: -45, NSColor(white: 1, alpha: 0.16))
    arc(to: 40, NSColor(srgbRed: 0.33, green: 0.80, blue: 0.74, alpha: 1))

    NSColor.white.setFill()
    for (x, height) in [(388.0, 110.0), (477, 175), (566, 250)] {
        NSBezierPath(roundedRect: NSRect(x: x, y: 385, width: 70, height: height), xRadius: 20, yRadius: 20).fill()
    }
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

let folder = URL(fileURLWithPath: "Icon/AppIcon.iconset")
try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
for size in [16, 32, 128, 256, 512] {
    try draw(size).write(to: folder.appendingPathComponent("icon_\(size)x\(size).png"))
    try draw(size * 2).write(to: folder.appendingPathComponent("icon_\(size)x\(size)@2x.png"))
}
