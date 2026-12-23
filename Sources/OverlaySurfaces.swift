import AppKit
import SwiftUI

func overlayTime(_ seconds: Double) -> String {
    guard seconds.isFinite, seconds >= 0, seconds < Double(Int.max) else { return "0:00" }
    let total = Int(seconds)
    if total >= 3600 { return String(format: "%d:%02d:%02d", total / 3600, total / 60 % 60, total % 60) }
    return String(format: "%d:%02d", total / 60, total % 60)
}

struct OverlayArtwork: View {
    let artwork: NSImage?
    let size: CGFloat

    var body: some View {
        Group {
            if let artwork {
                Image(nsImage: artwork).resizable().scaledToFill()
            } else {
                ZStack {
                    LinearGradient(colors: [.gray.opacity(0.34), .black], startPoint: .topLeading, endPoint: .bottomTrailing)
                    Image(systemName: "music.note").font(.system(size: size * 0.34, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.65))
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: min(size * 0.18, 12)))
        .accessibilityHidden(true)
    }
}

struct OverlayControls: View {
    @ObservedObject var media: MediaModel
    let size: CGFloat
    var body: some View {
        HStack(spacing: size * 1.7) {
            control("backward.fill", "Back", action: media.previous)
            let playing = media.track?.isPlaying == true
            control(playing ? "pause.fill" : "play.fill", playing ? "Pause" : "Play", action: media.togglePlayback)
            control("forward.fill", "Forward", action: media.next)
        }
        .buttonStyle(IslandPress(size: size * 1.9, icon: size))
        .disabled(media.track == nil)
    }

    private func control(_ icon: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).contentTransition(.symbolEffect(.replace))
        }
        .accessibilityLabel(label)
        .help(label)
    }
}

// Nothing on screen has to move while the display sleeps.
@MainActor
final class DisplayRest: ObservableObject {
    static let shared = DisplayRest()
    @Published private(set) var asleep = CGDisplayIsAsleep(CGMainDisplayID()) != 0

    private init() {
        for (name, asleep) in [(NSWorkspace.screensDidSleepNotification, true), (NSWorkspace.screensDidWakeNotification, false)] {
            NSWorkspace.shared.notificationCenter.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.asleep = asleep }
            }
        }
    }
}

// The bar and the times under it. They are drawn once a second and only while music plays.
struct OverlayProgress: NSViewRepresentable {
    @ObservedObject var media: MediaModel
    var interactive = true
    @ObservedObject private var display = DisplayRest.shared

    func makeNSView(context: Context) -> SongLineView { SongLineView() }

    func updateNSView(_ view: SongLineView, context: Context) {
        view.media = media
        view.interactive = interactive
        view.show(song: media.track?.id, clock: media.clockRevision, running: media.track?.isPlaying == true && !display.asleep)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: SongLineView, context: Context) -> CGSize? {
        CGSize(width: proposal.width ?? 200, height: 26)
    }
}

final class SongLineView: NSView {
    weak var media: MediaModel?
    var interactive = false
    private var shown: (song: String?, clock: Int, running: Bool)?
    private var scrub: Double?
    private var follower: Task<Void, Never>?
    // Layers instead of drawing, because a redraw of the view wakes the whole window every second.
    private let bar = CALayer(), done = CALayer()
    private let times = [CATextLayer(), CATextLayer()]

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        for (line, opacity) in [(bar, 0.18), (done, 0.72)] {
            line.backgroundColor = CGColor(gray: 1, alpha: opacity)
            line.cornerRadius = 2
            layer?.addSublayer(line)
        }
        for time in times {
            time.font = NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .semibold)
            time.fontSize = 10
            time.foregroundColor = CGColor(gray: 1, alpha: 0.75)
            layer?.addSublayer(time)
        }
        times[1].alignmentMode = .right
        setAccessibilityElement(true)
        setAccessibilityLabel("Playback position")
    }

    required init?(coder: NSCoder) { nil }

    deinit { follower?.cancel() }

    private var duration: Double { media?.track?.duration ?? 0 }
    private var position: Double { max(0, scrub ?? media?.position ?? 0) }

    func show(song: String?, clock: Int, running: Bool) {
        guard shown == nil || shown! != (song, clock, running) else { return }
        // A new song or a jump crosses over instead of snapping.
        if let shown, (shown.song, shown.clock) != (song, clock) {
            let fade = CATransition()
            fade.duration = 0.35
            layer?.add(fade, forKey: "jump")
        }
        if shown?.song != song { scrub = nil }
        shown = (song, clock, running)
        follow()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        times.forEach { $0.contentsScale = window?.backingScaleFactor ?? 2 }
        follow()
    }

    override func layout() {
        super.layout()
        refresh()
    }

    private func follow() {
        follower?.cancel()
        refresh()
        guard window != nil, shown?.running == true else { return }
        follower = Task { [weak self] in
            while let wait = self?.media.map({ Self.untilNextSecond($0.position) }) {
                try? await Task.sleep(for: .seconds(wait), tolerance: .milliseconds(50))
                guard !Task.isCancelled else { return }
                self?.refresh()
            }
        }
    }

    // The times change together with the seconds of the song.
    static func untilNextSecond(_ position: Double) -> Double { 1.02 - (position - position.rounded(.down)) }

    private func refresh() {
        let position = position, duration = duration, share = duration > 0 ? min(1, position / duration) : 0
        LyricMotion.apply {
            bar.frame = CGRect(x: 0, y: bounds.height - 7, width: bounds.width, height: 4)
            done.frame = CGRect(x: 0, y: bar.frame.minY, width: share > 0 ? max(4, bounds.width * share) : 0, height: 4)
            times[0].string = overlayTime(position)
            times[1].string = duration > 0 ? "−" + overlayTime(max(0, duration - position)) : "–:–"
            times[0].frame = CGRect(x: 0, y: 0, width: bounds.width / 2, height: 13)
            times[1].frame = CGRect(x: bounds.width / 2, y: 0, width: bounds.width / 2, height: 13)
        }
    }

    // MARK: Moving through the song

    override func hitTest(_ point: NSPoint) -> NSView? { interactive && duration > 0 ? super.hitTest(point) : nil }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) { drag(event) }
    override func mouseDragged(with event: NSEvent) { if scrub != nil { drag(event) } }

    override func mouseUp(with event: NSEvent) {
        guard let place = scrub else { return }
        scrub = nil
        media?.seek(to: place)
        refresh()
    }

    private func drag(_ event: NSEvent) {
        scrub = max(0, min(1, convert(event.locationInWindow, from: nil).x / max(1, bounds.width))) * duration
        refresh()
    }

    override func accessibilityRole() -> NSAccessibility.Role? { interactive ? .slider : .staticText }
    override func accessibilityValue() -> Any? { overlayTime(position) }
    override func accessibilityPerformIncrement() -> Bool { step(5) }
    override func accessibilityPerformDecrement() -> Bool { step(-5) }

    private func step(_ seconds: Double) -> Bool {
        guard interactive, duration > 0 else { return false }
        media?.seek(by: seconds)
        return true
    }
}

struct OverlayRecord: View {
    let artwork: NSImage?
    let size: CGFloat
    // The share of the record that shows the cover.
    var label: CGFloat = 0.31
    var body: some View {
        ZStack {
            Circle().fill(
                AngularGradient(colors: [.black, Color(white: 0.19), .black, Color(white: 0.13), .black], center: .center)
            )
            Canvas { context, size in
                for step in 0..<16 {
                    let inset = size.width * (0.015 + Double(step) * 0.018)
                    let ring = CGRect(origin: .zero, size: size).insetBy(dx: inset, dy: inset)
                    context.stroke(Path(ellipseIn: ring), with: .color(.white.opacity(step.isMultiple(of: 3) ? 0.13 : 0.055)), lineWidth: 0.65)
                }
            }
            OverlayArtwork(artwork: artwork, size: size * label).clipShape(Circle())
            Circle().fill(.black).frame(width: max(2, min(4, size * 0.08)), height: max(2, min(4, size * 0.08)))
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

// The light stays still while the record turns above it.
struct RecordShadow: View {
    var body: some View { Circle().fill(.black).padding(2).shadow(color: .black.opacity(0.5), radius: 13, y: 7) }
}
