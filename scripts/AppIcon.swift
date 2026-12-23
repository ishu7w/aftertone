import AppKit
import SwiftUI

// Echo: a bright tone, and what stays after it.
// Every size is drawn on its own. The smallest ones get fewer and bolder echoes, so they stay clear in lists and menus.
struct Echo {
    let shift: CGFloat, top: Int, bottom: Int
}

let space = CGColorSpace(name: CGColorSpace.sRGB)!

func color(_ value: Int, _ alpha: CGFloat = 1) -> CGColor {
    let red = CGFloat(value >> 16 & 255) / 255
    let green = CGFloat(value >> 8 & 255) / 255
    let blue = CGFloat(value & 255) / 255
    return CGColor(colorSpace: space, components: [red, green, blue, alpha])!
}

func gradient(_ stops: [(CGFloat, CGColor)]) -> CGGradient {
    CGGradient(colorsSpace: space, colors: stops.map(\.1) as CFArray, locations: stops.map(\.0))!
}

func drawIcon(_ context: CGContext, pixels: Int) {
    let scale = CGFloat(pixels) / 1024
    context.scaleBy(x: scale, y: scale)
    let whole: CGGradientDrawingOptions = [.drawsBeforeStartLocation, .drawsAfterEndLocation]
    let small = pixels <= 32
    // A tile without room for a shadow uses that room for itself.
    let inset: CGFloat = pixels <= 16 ? 64 : 100
    let box = CGRect(x: inset, y: inset, width: 1024 - inset * 2, height: 1024 - inset * 2)
    let tile = RoundedRectangle(cornerRadius: box.width * 0.2257, style: .continuous).path(in: box).cgPath

    if !small {
        context.saveGState()
        context.setShadow(offset: CGSize(width: 0, height: -10 * scale), blur: 22 * scale, color: color(0, 0.34))
        context.addPath(tile)
        context.setFillColor(color(0x1a0f22))
        context.fillPath()
        context.restoreGState()
    }

    context.saveGState()
    context.addPath(tile)
    context.clip()
    context.drawLinearGradient(gradient([(0, color(0x40204f)), (1, color(0x150b1e))]),
                               start: CGPoint(x: 300, y: 924), end: CGPoint(x: 700, y: 100), options: whole)
    // The tone warms the tile around it.
    let warmth: [(CGFloat, CGColor)] = (0...16).map { step in
        let distance = CGFloat(step) / 16
        let fall = pow(max(0, cos(distance * .pi / 2)), 3.2)
        return (distance, color(0xff7a50, 0.22 * fall))
    }
    context.setBlendMode(.screen)
    let middle = CGPoint(x: 420, y: 512)
    context.drawRadialGradient(gradient(warmth), startCenter: middle, startRadius: 0, endCenter: middle, endRadius: 560, options: [])
    context.setBlendMode(.normal)

    let radius: CGFloat
    let echoes: [Echo]
    if small {
        radius = pixels <= 16 ? 252 : 232
        echoes = [Echo(shift: 270, top: 0xc0487e, bottom: 0x9c3676), Echo(shift: 146, top: 0xff9d62, bottom: 0xf4684f),
                  Echo(shift: 0, top: 0xfffaf0, bottom: 0xffecd2)]
    } else {
        radius = 200
        echoes = [Echo(shift: 270, top: 0x6d3480, bottom: 0x4f2766), Echo(shift: 225, top: 0xb0407a, bottom: 0x8d3070),
                  Echo(shift: 164, top: 0xf4684f, bottom: 0xdb4a5f), Echo(shift: 91, top: 0xffb870, bottom: 0xff9257),
                  Echo(shift: 0, top: 0xfffaf0, bottom: 0xffe6c6)]
    }
    let first = 512 - echoes[0].shift / 2
    for echo in echoes {
        let center = CGPoint(x: first + echo.shift, y: 512)
        let disc = CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)
        context.saveGState()
        if !small { context.setShadow(offset: CGSize(width: 10 * scale, height: 0), blur: 38 * scale, color: color(0x1a0820, 0.42)) }
        context.setFillColor(color(echo.bottom))
        context.fillEllipse(in: disc)
        context.restoreGState()
        context.saveGState()
        context.addEllipse(in: disc)
        context.clip()
        context.drawLinearGradient(gradient([(0, color(echo.top)), (1, color(echo.bottom))]),
                                   start: CGPoint(x: center.x, y: disc.maxY), end: CGPoint(x: center.x, y: disc.minY), options: whole)
        context.restoreGState()
    }
    context.restoreGState()

    if !small {
        // A thin light along the upper edge.
        context.saveGState()
        context.addPath(tile)
        context.clip()
        context.addPath(tile)
        context.setLineWidth(7)
        context.replacePathWithStrokedPath()
        context.clip()
        context.drawLinearGradient(gradient([(0, color(0xffffff, 0.34)), (0.45, color(0xffffff, 0.05)), (1, color(0xffffff, 0.1))]),
                                   start: CGPoint(x: 512, y: box.maxY), end: CGPoint(x: 512, y: box.minY), options: whole)
        context.restoreGState()
    }
}

let folder = URL(fileURLWithPath: CommandLine.arguments[1])
for points in [16, 32, 128, 256, 512] {
    for density in 1...2 {
        let pixels = points * density
        let context = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        drawIcon(context, pixels: pixels)
        let name = "icon_\(points)x\(points)" + (density == 2 ? "@2x" : "") + ".png"
        let file = NSBitmapImageRep(cgImage: context.makeImage()!)
        try file.representation(using: .png, properties: [:])!.write(to: folder.appendingPathComponent(name))
    }
}
