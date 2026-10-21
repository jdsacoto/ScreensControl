import AppKit

guard CommandLine.arguments.count == 2 else {
    fputs("Usage: swift make-icon.swift /path/AppIcon.iconset\n", stderr)
    exit(1)
}
let directory = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
var iconElements = Data()
// Modern ICNS elements embed lossless PNGs, including dedicated Retina types.
let elementTypes = [
    "16-1": "icp4", "16-2": "ic11", "32-1": "icp5", "32-2": "ic12",
    "128-1": "ic07", "128-2": "ic13", "256-1": "ic08", "256-2": "ic14",
    "512-1": "ic09", "512-2": "ic10"
]
func appendLength(_ value: Int, to data: inout Data) {
    var bigEndian = UInt32(value).bigEndian
    withUnsafeBytes(of: &bigEndian) { data.append(contentsOf: $0) }
}
for size in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let pixels = size * scale
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
            bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        let ctx = NSGraphicsContext.current!.cgContext
        ctx.scaleBy(x: CGFloat(pixels) / 1024, y: CGFloat(pixels) / 1024)
        NSColor(calibratedRed: 0.07, green: 0.085, blue: 0.11, alpha: 1).setFill()
        NSBezierPath(roundedRect: NSRect(x: 30, y: 30, width: 964, height: 964), xRadius: 210, yRadius: 210).fill()
        let amber = NSColor(calibratedRed: 1, green: 0.64, blue: 0.3, alpha: 1)
        amber.setStroke(); amber.setFill()
        let sun = NSBezierPath(ovalIn: NSRect(x: 348, y: 348, width: 328, height: 328))
        sun.lineWidth = 27; sun.stroke()
        for index in 0..<12 {
            let angle = CGFloat(index) * .pi / 6
            let ray = NSBezierPath()
            ray.move(to: NSPoint(x: 512 + cos(angle) * 230, y: 512 + sin(angle) * 230))
            ray.line(to: NSPoint(x: 512 + cos(angle) * 305, y: 512 + sin(angle) * 305))
            ray.lineWidth = 25; ray.lineCapStyle = .round; ray.stroke()
        }
        NSGraphicsContext.restoreGraphicsState()
        // An @2x representation has twice the pixels, but the same point size.
        // Keep the logical dimensions in the PNG resolution metadata as well.
        rep.size = NSSize(width: size, height: size)
        let suffix = scale == 2 ? "@2x" : ""
        let png = rep.representation(using: .png, properties: [:])!
        try png.write(to: directory.appendingPathComponent("icon_\(size)x\(size)\(suffix).png"))
        iconElements.append(contentsOf: elementTypes["\(size)-\(scale)"]!.utf8)
        appendLength(png.count + 8, to: &iconElements)
        iconElements.append(png)
    }
}
// Write the ICNS container directly: iconutil's encoder is unavailable on some
// macOS hosts even when the source iconset is valid. The iconset remains useful
// for inspection, and iconutil can decode this output for a round-trip check.
var icon = Data("icns".utf8)
appendLength(iconElements.count + 8, to: &icon)
icon.append(iconElements)
try icon.write(to: directory.deletingPathExtension().appendingPathExtension("icns"))
