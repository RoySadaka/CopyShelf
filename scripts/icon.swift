// Regenerate the original CopyShelf icon with: swift scripts/icon.swift
import AppKit

let directory = URL(fileURLWithPath: "build/AppIcon.iconset")
try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
for size in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let pixels = size * scale
        let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        let transform = NSAffineTransform()
        transform.scale(by: CGFloat(pixels) / 1024)
        transform.concat()
        func rgb(_ hex: Int, _ opacity: CGFloat = 1) -> NSColor {
            NSColor(srgbRed: CGFloat(hex >> 16) / 255, green: CGFloat((hex >> 8) & 255) / 255,
                    blue: CGFloat(hex & 255) / 255, alpha: opacity)
        }
        func gradient(_ path: NSBezierPath, _ colors: [NSColor], _ angle: CGFloat = -90) {
            NSGradient(colors: colors)?.draw(in: path, angle: angle)
        }
        func edge(_ path: NSBezierPath, _ width: CGFloat, _ color: NSColor) {
            path.lineWidth = width
            color.setStroke()
            path.stroke()
        }
        func shadow(_ path: NSBezierPath, blur: CGFloat, drop: CGFloat) {
            NSGraphicsContext.saveGraphicsState()
            let shadow = NSShadow()
            shadow.shadowColor = rgb(0x001449, 0.32)
            shadow.shadowBlurRadius = blur * CGFloat(pixels) / 1024
            shadow.shadowOffset = NSSize(width: 0, height: -drop * CGFloat(pixels) / 1024)
            shadow.set()
            rgb(0x1246b5).setFill()
            path.fill()
            NSGraphicsContext.restoreGraphicsState()
        }
        let base = NSBezierPath(roundedRect: NSRect(x: 92, y: 92, width: 840, height: 840),
                                xRadius: 194, yRadius: 194)
        shadow(base, blur: 24, drop: 14)
        gradient(base, [rgb(0x86e5ff), rgb(0x238dff), rgb(0x224fe9), rgb(0x3925be)], -65)
        edge(base, 6, rgb(0xffffff, 0.33))
        // Three individually lit glass sheets, drawn back to front.
        for layer in 0...2 {
            let y = CGFloat(368 + layer * 143)
            let sheet = NSBezierPath()
            sheet.move(to: NSPoint(x: 471, y: y + 153))
            sheet.curve(to: NSPoint(x: 553, y: y + 153),
                        controlPoint1: NSPoint(x: 498, y: y + 167), controlPoint2: NSPoint(x: 526, y: y + 167))
            sheet.line(to: NSPoint(x: 781, y: y + 34))
            sheet.curve(to: NSPoint(x: 781, y: y - 34),
                        controlPoint1: NSPoint(x: 826, y: y + 11), controlPoint2: NSPoint(x: 826, y: y - 11))
            sheet.line(to: NSPoint(x: 553, y: y - 153))
            sheet.curve(to: NSPoint(x: 471, y: y - 153),
                        controlPoint1: NSPoint(x: 526, y: y - 167), controlPoint2: NSPoint(x: 498, y: y - 167))
            sheet.line(to: NSPoint(x: 243, y: y - 34))
            sheet.curve(to: NSPoint(x: 243, y: y + 34),
                        controlPoint1: NSPoint(x: 198, y: y - 11), controlPoint2: NSPoint(x: 198, y: y + 11))
            sheet.close()
            shadow(sheet, blur: 30, drop: 21)
            let colors = [[0x1784f4, 0x5395ff, 0xb9ccff], [0x279ffa, 0x62ddff, 0xd6faff],
                          [0xffffff, 0xf3fbff, 0xbde5ff]][layer]
            gradient(sheet, colors.map { rgb($0) }, layer == 2 ? -63 : -98)
            edge(sheet, 9, rgb(0xffffff, 0.74))
        }
        NSGraphicsContext.restoreGraphicsState()
        let suffix = scale == 2 ? "@2x" : ""
        let data = bitmap.representation(using: .png, properties: [:])!
        try data.write(to: directory.appendingPathComponent("icon_\(size)x\(size)\(suffix).png"))
        if pixels == 1024 { try data.write(to: URL(fileURLWithPath: "assets/icon.png")) }
    }
}
let process = Process()
process.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
process.arguments = ["-c", "icns", directory.path, "-o", "assets/AppIcon.icns"]
try process.run()
process.waitUntilExit()
precondition(process.terminationStatus == 0)
