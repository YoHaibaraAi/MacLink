import AppKit

// Draw at each native size so the outline and the two arrows survive downsampling.
let target = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
func fillRect(_ rect: NSRect, _ radius: CGFloat, _ color: NSColor) {
    color.setFill()
    NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
}
func arrow(_ start: CGFloat, _ end: CGFloat, _ y: CGFloat) {
    let path = NSBezierPath()
    let delta: CGFloat = end > start ? -54 : 54
    path.move(to: NSPoint(x: start, y: y))
    path.line(to: NSPoint(x: end, y: y))
    path.move(to: NSPoint(x: end + delta, y: y + 54))
    path.line(to: NSPoint(x: end, y: y))
    path.line(to: NSPoint(x: end + delta, y: y - 54))
    path.lineWidth = 39
    path.lineCapStyle = .round
    path.lineJoinStyle = .round
    NSColor.white.setStroke()
    path.stroke()
}
for size in [16, 32, 128, 256, 512] {
    for factor in [1, 2] {
        let n = size * factor
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: n, pixelsHigh: n, bitsPerSample: 8,
                                   samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                   bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        let scale = CGFloat(n) / 1024
        NSGraphicsContext.current!.cgContext.scaleBy(x: scale, y: scale)
        let tile = NSBezierPath(roundedRect: NSRect(x: 82, y: 82, width: 860, height: 860), xRadius: 198, yRadius: 198)
        let sky = NSColor(srgbRed: 0.18, green: 0.75, blue: 0.99, alpha: 1)
        let blue = NSColor(srgbRed: 0.11, green: 0.19, blue: 0.80, alpha: 1)
        NSGradient(starting: sky, ending: blue)!.draw(in: tile, angle: -65)
        let pane = NSColor.white.withAlphaComponent(0.24)
        for x: CGFloat in [187, 551] {
            let rect = NSRect(x: x, y: 339, width: 286, height: 384)
            fillRect(rect, 44, pane)
            let stroke = NSBezierPath(roundedRect: rect, xRadius: 44, yRadius: 44)
            stroke.lineWidth = 29
            NSColor.white.withAlphaComponent(0.94).setStroke()
            stroke.stroke()
            fillRect(NSRect(x: x + 71, y: 262, width: 144, height: 30), 15, .white)
            fillRect(NSRect(x: x + 127, y: 279, width: 32, height: 59), 9, .white)
        }
        fillRect(NSRect(x: 320, y: 371, width: 384, height: 320), 90, NSColor(srgbRed: 0.09, green: 0.34, blue: 0.86, alpha: 1))
        arrow(402, 622, 594)
        arrow(622, 402, 468)
        NSGraphicsContext.restoreGraphicsState()
        let suffix = factor == 2 ? "@2x" : ""
        try rep.representation(using: .png, properties: [:])!.write(to: target.appendingPathComponent("icon_\(size)x\(size)\(suffix).png"))
    }
}
