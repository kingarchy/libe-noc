import AppKit

// Reuse the dashboard's 32-point pulse, drawing each icon at its final resolution.
func icon(pixels: Int) throws -> Data {
    guard let bitmap = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
        colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
    ), let context = NSGraphicsContext(bitmapImageRep: bitmap) else {
        throw CocoaError(.fileWriteUnknown)
    }

    NSGraphicsContext.saveGraphicsState()
    defer { NSGraphicsContext.restoreGraphicsState() }
    NSGraphicsContext.current = context
    let scale = CGFloat(pixels) / 1024
    context.cgContext.scaleBy(x: scale, y: scale)
    context.cgContext.clear(CGRect(x: 0, y: 0, width: 1024, height: 1024))

    let tile = NSBezierPath(
        roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824),
        xRadius: 185, yRadius: 185
    )
    let mint = NSColor(srgbRed: 0.26, green: 0.91, blue: 0.67, alpha: 1)
    let top = NSColor(srgbRed: 0.06, green: 0.30, blue: 0.24, alpha: 1)
    let bottom = NSColor(srgbRed: 0.02, green: 0.08, blue: 0.10, alpha: 1)
    NSGradient(starting: top, ending: bottom)?.draw(in: tile, angle: -55)
    if pixels >= 64 {
        mint.withAlphaComponent(0.35).setStroke()
        tile.lineWidth = 6
        tile.stroke()
    }

    func point(_ x: CGFloat, _ y: CGFloat) -> NSPoint {
        NSPoint(x: 512 + (x - 16) * 24, y: 512 + (16 - y) * 24)
    }
    let pulse = NSBezierPath()
    pulse.move(to: point(3, 17))
    for p in [point(9, 17), point(13, 8), point(18, 25), point(22, 15), point(29, 15)] {
        pulse.line(to: p)
    }
    pulse.lineJoinStyle = .round
    pulse.lineCapStyle = .round
    if pixels >= 64 {
        for width: CGFloat in [160, 112, 80] {
            pulse.lineWidth = width
            mint.withAlphaComponent(0.055).setStroke()
            pulse.stroke()
        }
    }
    pulse.lineWidth = max(60, 1.4 / scale)
    mint.setStroke()
    pulse.stroke()

    let highlight = NSBezierPath()
    highlight.move(to: point(9, 17))
    highlight.line(to: point(13, 8))
    highlight.line(to: point(15.6, 16.84))
    highlight.lineWidth = pulse.lineWidth
    highlight.lineJoinStyle = .round
    highlight.lineCapStyle = .round
    NSColor(srgbRed: 0.88, green: 1, blue: 0.96, alpha: 1).setStroke()
    highlight.stroke()

    guard let png = bitmap.representation(using: .png, properties: [:]) else {
        throw CocoaError(.fileWriteUnknown)
    }
    return png
}

let output = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
for points in [16, 32, 128, 256, 512] {
    for multiplier in [1, 2] {
        let suffix = multiplier == 1 ? "" : "@2x"
        let name = "icon_\(points)x\(points)\(suffix).png"
        try icon(pixels: points * multiplier).write(to: output.appendingPathComponent(name))
    }
}
