// Regenerates Resources/AppIcon.icns: swift scripts/make_icon.swift
import AppKit

let set = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("AppIcon.iconset")
try? FileManager.default.removeItem(at: set)
try FileManager.default.createDirectory(at: set, withIntermediateDirectories: true)

func draw(_ px: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let s = CGFloat(px)
    let tile = NSRect(x: s * 0.098, y: s * 0.098, width: s * 0.804, height: s * 0.804)
    NSGradient(starting: NSColor(red: 0.98, green: 0.47, blue: 0.42, alpha: 1),
               ending: NSColor(red: 0.78, green: 0.22, blue: 0.42, alpha: 1))!
        .draw(in: NSBezierPath(roundedRect: tile, xRadius: s * 0.18, yRadius: s * 0.18), angle: -90)
    NSColor.white.setFill()
    let heights: [CGFloat] = [0.14, 0.30, 0.46, 0.24, 0.36, 0.14]
    let w = s * 0.056, gap = s * 0.042
    var x = (s - w * 6 - gap * 5) / 2
    for h in heights {
        NSBezierPath(roundedRect: NSRect(x: x, y: (s - h * s) / 2, width: w, height: h * s),
                     xRadius: w / 2, yRadius: w / 2).fill()
        x += w + gap
    }
    return rep.representation(using: .png, properties: [:])!
}

for size in [16, 32, 128, 256, 512] {
    try draw(size).write(to: set.appendingPathComponent("icon_\(size)x\(size).png"))
    try draw(size * 2).write(to: set.appendingPathComponent("icon_\(size)x\(size)@2x.png"))
}
let p = Process()
p.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
p.arguments = ["-c", "icns", set.path, "-o", "Resources/AppIcon.icns"]
try p.run()
p.waitUntilExit()
exit(p.terminationStatus)
