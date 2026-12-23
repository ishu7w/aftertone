import AppKit

// The app's logo in one color: a tone and its fading echoes. macOS gives it the color of the menu bar.
enum Mark {
    static let image: NSImage = {
        let image = NSImage(size: NSSize(width: 22, height: 16), flipped: false) { box in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            let radius: CGFloat = 6.25, gap: CGFloat = 1.25
            let echoes: [(shift: CGFloat, strength: CGFloat)] = [(0, 1), (4.25, 0.75), (8, 0.45)]
            let first = box.midX - echoes[2].shift / 2
            func disc(_ shift: CGFloat, _ size: CGFloat) -> CGRect {
                CGRect(x: first + shift - size, y: box.midY - size, width: size * 2, height: size * 2)
            }
            for (index, echo) in echoes.enumerated() {
                context.saveGState()
                if index > 0 {
                    // Each echo shows only beside the one before it.
                    context.addRect(box)
                    context.addEllipse(in: disc(echoes[index - 1].shift, radius + gap))
                    context.clip(using: .evenOdd)
                }
                context.setFillColor(gray: 0, alpha: echo.strength)
                context.fillEllipse(in: disc(echo.shift, radius))
                context.restoreGState()
            }
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "Aftertone"
        return image
    }()
}
