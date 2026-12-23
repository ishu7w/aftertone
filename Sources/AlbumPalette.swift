import AppKit

final class AlbumPalette {
    let primary: NSColor
    let companion: NSColor
    init(primary: NSColor, companion: NSColor) {
        self.primary = primary
        self.companion = companion
    }
}

private let albumPalettes = NSMapTable<NSImage, AlbumPalette>(
    keyOptions: [.weakMemory, .objectPointerPersonality], valueOptions: .strongMemory
)

@MainActor
func albumPalette(_ image: NSImage?) -> AlbumPalette? {
    guard let image else { return nil }
    if let saved = albumPalettes.object(forKey: image) { return saved }
    guard let picture = image.cgImage(forProposedRect: nil, context: nil, hints: nil),
          let palette = AlbumPalette.find(in: picture) else { return nil }
    albumPalettes.setObject(palette, forKey: image)
    return palette
}

@MainActor
func rememberPalette(_ palette: AlbumPalette?, for image: NSImage) {
    if let palette { albumPalettes.setObject(palette, forKey: image) }
}

extension AlbumPalette {
    // Finds the two strongest colors in a cover. Averaging the whole image turns bright covers brown.
    static func find(in picture: CGImage) -> AlbumPalette? {
        let side = 40
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let space = CGColorSpace(name: CGColorSpace.sRGB),
                  let context = CGContext(data: buffer.baseAddress, width: side, height: side, bitsPerComponent: 8,
                                          bytesPerRow: side * 4, space: space,
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.interpolationQuality = .medium
            context.draw(picture, in: CGRect(x: 0, y: 0, width: side, height: side))
            return true
        }
        guard drawn else { return nil }

        let count = 24
        var bins = [(weight: Double, x: Double, y: Double, saturation: Double, brightness: Double)](
            repeating: (0, 0, 0, 0, 0), count: count)
        for pixel in stride(from: 0, to: pixels.count, by: 4) {
            let red = Double(pixels[pixel]) / 255, green = Double(pixels[pixel + 1]) / 255, blue = Double(pixels[pixel + 2]) / 255
            let high = max(red, green, blue), low = min(red, green, blue)
            let saturation = high > 0 ? (high - low) / high : 0
            guard saturation > 0.18, high > 0.15 else { continue }
            let sector = high == red ? (green - blue) / (high - low)
                : (high == green ? 2 + (blue - red) / (high - low) : 4 + (red - green) / (high - low))
            let hue = (sector / 6 + 1).truncatingRemainder(dividingBy: 1)
            let weight = saturation * saturation * high
            let bin = min(count - 1, Int(hue * Double(count)))
            bins[bin].weight += weight
            bins[bin].x += cos(hue * 2 * .pi) * weight
            bins[bin].y += sin(hue * 2 * .pi) * weight
            bins[bin].saturation += saturation * weight
            bins[bin].brightness += high * weight
        }

        // Neighboring hues belong together, even when they fall on both sides of a bin edge.
        let groups = bins.indices.map { index -> (weight: Double, color: NSColor) in
            let near = [bins[(index + count - 1) % count], bins[index], bins[(index + 1) % count]]
            let weight = near.reduce(0) { $0 + $1.weight }
            guard weight > 0 else { return (0, .white) }
            let hue = atan2(near.reduce(0) { $0 + $1.y }, near.reduce(0) { $0 + $1.x }) / (2 * .pi)
            return (weight, NSColor(hue: hue < 0 ? hue + 1 : hue,
                                    saturation: near.reduce(0) { $0 + $1.saturation } / weight,
                                    brightness: near.reduce(0) { $0 + $1.brightness } / weight, alpha: 1).inRGB)
        }
        let first = groups.indices.max { groups[$0].weight < groups[$1].weight }!
        if groups[first].weight < Double(side * side) * 0.004 {
            let neutral = NSColor(srgbRed: 0.92, green: 0.92, blue: 0.92, alpha: 1)
            return AlbumPalette(primary: neutral, companion: neutral)
        }
        let second = groups.indices.filter {
            let distance = abs($0 - first)
            return min(distance, count - distance) >= 3 && groups[$0].weight > groups[first].weight * 0.12
        }.max { groups[$0].weight < groups[$1].weight }
        let primary = groups[first].color
        return AlbumPalette(primary: primary, companion: second.map { groups[$0].color } ?? primary.neighbor)
    }
}

extension NSColor {
    var inRGB: NSColor { usingColorSpace(.sRGB) ?? self }

    // A nearby hue keeps two-color lighting when only one color is available.
    var neighbor: NSColor {
        let color = inRGB
        return NSColor(hue: (color.hueComponent + 0.10).truncatingRemainder(dividingBy: 1),
                       saturation: color.saturationComponent, brightness: color.brightnessComponent, alpha: 1).inRGB
    }

    // Deep blues and purples need some white to stay readable on black.
    var onBlack: NSColor {
        let light = asLight()
        let luminance = 0.2126 * light.redComponent + 0.7152 * light.greenComponent + 0.0722 * light.blueComponent
        return light.blended(withFraction: max(0, 0.6 - luminance), of: .white)?.inRGB ?? light
    }

    // Light needs full brightness. Gray covers stay white instead of picking up a false color.
    func asLight(brightness: CGFloat = 1) -> NSColor {
        let color = inRGB
        let saturation = color.saturationComponent < 0.08 ? 0 : max(0.38, color.saturationComponent)
        return NSColor(hue: color.hueComponent, saturation: saturation, brightness: brightness, alpha: 1).inRGB
    }
}
