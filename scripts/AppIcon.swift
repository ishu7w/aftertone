import AppKit

// Render at each resolution so Finder and System Settings can select a native size.
let folder = URL(fileURLWithPath: CommandLine.arguments[1])
for points in [16, 32, 128, 256, 512] {
    for scale in 1...2 {
        let pixels = points * scale
        let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
                                      bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                      isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        let context = NSGraphicsContext(bitmapImageRep: bitmap)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        let factor = CGFloat(pixels) / 1024
        context.cgContext.scaleBy(x: factor, y: factor)
        let tile = NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824),
                                xRadius: 182, yRadius: 182)
        NSGradient(starting: .init(srgbRed: 0.25, green: 0.18, blue: 0.27, alpha: 1),
                   ending: .init(srgbRed: 0.055, green: 0.045, blue: 0.095, alpha: 1))!.draw(in: tile, angle: -65)
        let ring = NSBezierPath(ovalIn: NSRect(x: 206, y: 206, width: 612, height: 612))
        ring.lineWidth = 44
        NSColor(srgbRed: 1, green: 0.53, blue: 0.36, alpha: 1).setStroke()
        ring.stroke()
        for (index, height) in [110, 238, 386, 194, 96].enumerated() {
            let bar = NSRect(x: 316 + index * 84, y: 512 - height / 2, width: 56, height: height)
            NSColor(srgbRed: 1, green: 0.93, blue: 0.83, alpha: 1).setFill()
            NSBezierPath(roundedRect: bar, xRadius: 28, yRadius: 28).fill()
        }
        NSGraphicsContext.restoreGraphicsState()
        let suffix = scale == 2 ? "@2x" : ""
        let file = folder.appendingPathComponent("icon_\(points)x\(points)\(suffix).png")
        try bitmap.representation(using: .png, properties: [:])!.write(to: file)
    }
}
