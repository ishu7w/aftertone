import AppKit

// The color space of the display that shows the player. Pictures drawn in it go straight to the screen. macOS converts all
// others on the main thread when they first appear, and that takes several milliseconds for one large word.
enum DisplayColors {
    static let standard = CGColorSpace(name: CGColorSpace.sRGB)!
    private static let lock = NSLock()
    nonisolated(unsafe) private static var current = standard

    static var space: CGColorSpace { lock.withLock { current } }

    @MainActor static func follow(_ display: NSColorSpace?) {
        guard let space = display?.cgColorSpace, space.model == .rgb, space.supportsOutput else { return }
        lock.withLock { current = space }
    }

    static func context(width: Int, height: Int, opaque: Bool = false) -> CGContext? {
        let alpha: CGImageAlphaInfo = opaque ? .noneSkipFirst : .premultipliedFirst
        func make(_ space: CGColorSpace) -> CGContext? {
            CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                      bitmapInfo: alpha.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        }
        return make(space) ?? make(standard)
    }

    // The same picture in the colors of the display.
    static func matched(_ picture: CGImage) -> CGImage {
        guard let context = context(width: picture.width, height: picture.height,
                                    opaque: [.none, .noneSkipFirst, .noneSkipLast].contains(picture.alphaInfo)) else { return picture }
        context.setBlendMode(.copy)
        context.draw(picture, in: CGRect(x: 0, y: 0, width: picture.width, height: picture.height))
        return context.makeImage() ?? picture
    }
}
