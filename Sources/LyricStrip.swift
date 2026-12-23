import AppKit
import QuartzCore

// One line of lyrics for the Island. Lines roll upward, and a line that is too long glides along with the light.
@MainActor
final class StripScene: LyricScene {
    nonisolated static var font: NSFont { .systemFont(ofSize: 12.5, weight: .semibold) }
    let layer = CALayer()
    let lead = 0.16
    let followsWords = false
    private let score: LyricScore
    private let look: LyricLook
    private var current: (line: Int, layer: CALayer, row: SungRow)?

    init(_ score: LyricScore, _ look: LyricLook) {
        self.score = score
        self.look = look
        layer.frame.size = look.size
        layer.masksToBounds = true
    }

    // One width for the whole song, so the Island stays still. It fits most lines, and the few longer ones glide.
    static func width(for score: LyricScore, limit: CGFloat) -> CGFloat {
        let widths = score.lines.filter { !$0.isBreak }.map { TextPicture.width(of: $0.text, font) }.sorted()
        guard !widths.isEmpty else { return 0 }
        return min(limit, ceil(widths[min(widths.count - 1, widths.count * 17 / 20)]) + 12)
    }

    nonisolated static func pictures(_ score: LyricScore, _ look: LyricLook, near place: LyricScore.Moment) -> [TextPicture.Order] {
        [place.line, place.line + 1].filter { score.lines.indices.contains($0) && !score.lines[$0].isBreak }.flatMap { index in
            let line = score.lines[index]
            return SungRow.pictures(line, 0..<line.words.count, font: font, ink: look.ink, tint: look.tint, scale: look.scale)
                .flatMap { [$0.word, $0.halo] }
        }
    }

    func show(_ moment: LyricScore.Moment, at time: Double, motion: LyricMotion) {
        var line = moment.line
        // A short rest keeps the last line.
        if score.lines.indices.contains(line), score.lines[line].pause == .rest { line -= 1 }
        guard score.lines.indices.contains(line), !score.lines[line].isBreak else { return leave(0.4, motion) }
        if current?.line != line {
            let sung = score.lines[line]
            let pace = min(0.46, max(0.28, (sung.end - sung.start) * 0.3))
            leave(pace, motion)
            guard let row = SungRow(sung, 0..<sung.words.count, font: Self.font, ink: look.ink, tint: look.tint, scale: look.scale,
                                    rest: 0.42, lift: 0.04) else { return }
            let item = CALayer()
            item.frame.size = look.size
            item.addSublayer(row.layer)
            if row.width > room { item.mask = edges() }
            row.layer.position = CGPoint(x: look.size.width / 2, y: look.size.height / 2)
            layer.addSublayer(item)
            motion.spring(item, "transform.translation.y", from: -travel, to: CGFloat(0), pace)
            motion.fade(item, from: 0, to: 1, pace * 0.6)
            current = (line, item, row)
        }
        guard let current else { return }
        current.row.light(at: time, motion: motion)
        glide(current.row, at: time, motion: motion)
    }

    private var room: CGFloat { look.size.width - 8 }
    private var travel: CGFloat { look.size.height * 0.8 }

    private func leave(_ pace: Double, _ motion: LyricMotion) {
        guard let old = current else { return }
        current = nil
        motion.spring(old.layer, "transform.translation.y", to: travel, pace)
        motion.remove(old.layer, after: pace * 0.45)
    }

    private func glide(_ row: SungRow, at time: Double, motion: LyricMotion) {
        guard row.width > room else { return }
        // Without movement, a long line gets a little smaller instead.
        guard motion.style != .reduced else {
            LyricMotion.set(row.layer, "position.x", look.size.width / 2)
            return LyricMotion.set(row.layer, "transform.scale", max(0.72, room / row.width))
        }
        let track = row.track
        let places = Self.places(track.values, row: row.width, room: room).map { $0 + Double(look.size.width / 2) }
        guard let last = places.last else { return }
        LyricMotion.set(row.layer, "position.x", CGFloat(last))
        motion.play(places, track.times, on: row.layer, "position.x", from: -time)
    }

    // Where the middle of a long line stands, so the light stays a little left of center and the ends never leave a gap.
    static func places(_ light: [Double], row: CGFloat, room: CGFloat) -> [Double] {
        let slack = Double(max(0, row - room)) / 2
        let wanted = light.map { min(slack, max(-slack, Double(row) / 2 - $0 - Double(room) * 0.1)) }
        // Round off the moments where the line starts and stops.
        return wanted.indices.map { index in
            let near = wanted[max(0, index - 4)...min(wanted.count - 1, index + 4)]
            return near.reduce(0, +) / Double(near.count)
        }
    }

    // Long lines fade at both sides instead of being cut.
    private func edges() -> CALayer {
        let fade = CAGradientLayer()
        let soft = 14 / max(1, look.size.width)
        fade.frame = layer.bounds
        fade.startPoint = CGPoint(x: 0, y: 0.5)
        fade.endPoint = CGPoint(x: 1, y: 0.5)
        fade.colors = [0, 1, 1, 0].map { CGColor(gray: 0, alpha: $0) }
        fade.locations = [0, NSNumber(value: soft), NSNumber(value: 1 - soft), 1]
        return fade
    }
}
