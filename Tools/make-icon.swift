// Draws Resources/AppIcon.icns. Run from the project folder: swift Tools/make-icon.swift
import AppKit

func draw(pixels: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                               bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let scale = NSAffineTransform()
    scale.scale(by: CGFloat(pixels) / 1024)
    scale.concat()

    // Background tile, on Apple's 1024 icon grid.
    let tile = NSBezierPath(roundedRect: CGRect(x: 100, y: 100, width: 824, height: 824), xRadius: 185, yRadius: 185)
    NSGradient(starting: NSColor(srgbRed: 0.16, green: 0.20, blue: 0.33, alpha: 1),
               ending: NSColor(srgbRed: 0.07, green: 0.09, blue: 0.17, alpha: 1))!.draw(in: tile, angle: -90)

    // Monitor.
    NSColor(white: 1, alpha: 0.95).setFill()
    NSBezierPath(rect: CGRect(x: 467, y: 262, width: 90, height: 90)).fill()
    NSBezierPath(roundedRect: CGRect(x: 382, y: 236, width: 260, height: 40), xRadius: 20, yRadius: 20).fill()
    NSBezierPath(roundedRect: CGRect(x: 202, y: 336, width: 620, height: 430), xRadius: 48, yRadius: 48).fill()
    NSColor(srgbRed: 0.20, green: 0.26, blue: 0.42, alpha: 1).setFill()
    NSBezierPath(roundedRect: CGRect(x: 236, y: 370, width: 552, height: 362), xRadius: 20, yRadius: 20).fill()

    // Shared region with its corner brackets.
    let region = CGRect(x: 366, y: 440, width: 352, height: 222)
    let red = NSColor(srgbRed: 1, green: 0.27, blue: 0.23, alpha: 1)
    red.withAlphaComponent(0.30).setFill()
    region.fill(using: .sourceOver)
    red.setStroke()
    let brackets = NSBezierPath()
    brackets.lineWidth = 32
    brackets.lineCapStyle = .round
    brackets.lineJoinStyle = .round
    for (x, dx) in [(region.minX, 74.0), (region.maxX, -74.0)] {
        for (y, dy) in [(region.minY, 60.0), (region.maxY, -60.0)] {
            brackets.move(to: CGPoint(x: x + dx, y: y))
            brackets.line(to: CGPoint(x: x, y: y))
            brackets.line(to: CGPoint(x: x, y: y + dy))
        }
    }
    brackets.stroke()
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

let iconset = FileManager.default.temporaryDirectory.appendingPathComponent("AppIcon-\(UUID().uuidString).iconset")
try FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)
for size in [16, 32, 128, 256, 512] {
    try draw(pixels: size).write(to: iconset.appendingPathComponent("icon_\(size)x\(size).png"))
    try draw(pixels: size * 2).write(to: iconset.appendingPathComponent("icon_\(size)x\(size)@2x.png"))
}
let iconutil = Process()
iconutil.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
iconutil.arguments = ["-c", "icns", iconset.path, "-o", "Resources/AppIcon.icns"]
try iconutil.run()
iconutil.waitUntilExit()
try FileManager.default.removeItem(at: iconset)
exit(iconutil.terminationStatus)
