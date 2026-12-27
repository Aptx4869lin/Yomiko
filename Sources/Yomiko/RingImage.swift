import AppKit

extension NSImage {
    /// A small progress ring: blue, orange from 80 %, red from 95 %.
    static func ring(_ fraction: Double, size: CGFloat = 16) -> NSImage {
        let image = NSImage(size: NSSize(width: size, height: size), flipped: false) { rect in
            let width = size * 0.19, center = NSPoint(x: rect.midX, y: rect.midY), radius = (size - width) / 2 - 0.5
            let track = NSBezierPath()
            track.appendArc(withCenter: center, radius: radius, startAngle: 0, endAngle: 360)
            track.lineWidth = width
            NSColor.tertiaryLabelColor.setStroke()
            track.stroke()
            let f = min(max(fraction, 0), 1)
            guard f > 0 else { return true }
            let arc = NSBezierPath()
            arc.appendArc(withCenter: center, radius: radius, startAngle: 90, endAngle: 90 - 360 * max(f, 0.02), clockwise: true)
            arc.lineWidth = width
            (f >= Usage.stopAt ? NSColor.systemRed : f >= Usage.warnAt ? .systemOrange : .systemBlue).setStroke()
            arc.stroke()
            return true
        }
        image.accessibilityDescription = tr("已用 \(Int(fraction * 100))%", "\(Int(fraction * 100))% used", "\(Int(fraction * 100))% 使用済み")
        return image
    }
}
