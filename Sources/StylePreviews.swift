import AppKit
import SwiftUI

// Styles to choose by their picture. The mark on the chosen one glides to the next.
struct VisualStylePicker: View {
    enum Kind: String { case lyrics = "lyricsStyle", glow = "glowStyle", desktop = "desktopStyle" }
    let kind: Kind
    let artwork: NSImage?
    let chose: () -> Void
    @AppStorage private var chosen: String
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @StoredViewState private var hovered: String?
    @Namespace private var space

    init(_ kind: Kind, artwork: NSImage? = nil, chose: @escaping () -> Void = {}) {
        (self.kind, self.artwork, self.chose) = (kind, artwork, chose)
        _chosen = AppStorage(wrappedValue: ["lyricsStyle": "Lines", "glowStyle": "Edges"][kind.rawValue] ?? "Turntable", kind.rawValue)
    }

    static let lyricStyles: [(name: String, icon: String)] = [
        ("Lines", "text.alignleft"), ("Big Words", "textformat.size"), ("Lens", "camera.aperture"),
        ("Stars", "sparkles"), ("Terminal", "terminal.fill")
    ]
    static let glowStyles: [(name: String, detail: String)] = [
        ("Rim", "A line around the screen"), ("Edges", "Light along every edge"),
        ("Corners", "Out of the four corners"), ("Sides", "Light down both sides")
    ]
    static let desktopStyles: [(name: String, detail: String)] = [
        ("Turntable", "A turning record"), ("Sleeve", "The cover and its record"),
        ("Aura", "The cover in drifting color"), ("Lyrics", "The words being sung")
    ]

    var body: some View {
        HStack(alignment: .top, spacing: kind == .lyrics ? 0 : 10) {
            if kind == .lyrics {
                ForEach(Self.lyricStyles, id: \.name) { style in
                    choice(style.name) {
                        VStack(spacing: 6) {
                            Image(systemName: style.icon).font(.system(size: 16, weight: .medium))
                                .foregroundStyle(chosen == style.name ? .white : .primary.opacity(0.74))
                                .frame(width: 42, height: 40)
                                .background(.primary.opacity(hovered == style.name ? 0.13 : 0.08), in: tile)
                                .matchedGeometryEffect(id: style.name, in: space)
                            name(style.name)
                        }
                        .frame(maxWidth: .infinity)
                    }
                }
            } else {
                ForEach(kind == .glow ? Self.glowStyles : Self.desktopStyles, id: \.name) { style in
                    choice(style.name) {
                        VStack(alignment: .leading, spacing: 6) {
                            picture(style.name).frame(height: 54).clipShape(tile)
                                .overlay(tile.strokeBorder(.primary.opacity(hovered == style.name ? 0.35 : 0.10)))
                                .matchedGeometryEffect(id: style.name, in: space)
                                .accessibilityHidden(true)
                            name(style.name)
                            Text(style.detail).font(.system(size: 10.5)).foregroundStyle(.secondary)
                                .lineLimit(2).frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
            }
        }
        // The mark lies under the lyric icons and around the pictures.
        .background { if kind == .lyrics { mark { tile.fill(Color.aftertone.gradient) } } }
        .overlay { if kind != .lyrics { mark { tile.strokeBorder(Color.aftertone, lineWidth: 2) } } }
        .animation(.smooth(duration: 0.15), value: hovered)
        .animation(reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.8), value: chosen)
        .padding(12)
    }

    private var tile: RoundedRectangle { RoundedRectangle(cornerRadius: kind == .lyrics ? 12 : 10, style: .continuous) }

    private func mark(@ViewBuilder _ shape: () -> some View) -> some View {
        shape().matchedGeometryEffect(id: chosen, in: space, isSource: false).allowsHitTesting(false)
    }

    private func name(_ text: String) -> some View {
        Text(text).font(.system(size: 11.5, weight: .medium)).lineLimit(1).foregroundStyle(.primary.opacity(chosen == text ? 1 : 0.72))
    }

    private func choice(_ value: String, @ViewBuilder _ label: () -> some View) -> some View {
        Button {
            chosen = value
            chose()
        } label: { label() }
            .buttonStyle(SoftPress())
            .onHover { hovered = $0 ? value : (hovered == value ? nil : hovered) }
            .accessibilityLabel(value).accessibilityAddTraits(value == chosen ? [.isSelected] : [])
    }

    @ViewBuilder private func picture(_ style: String) -> some View {
        if kind == .glow { GlowPicture(style: style) } else { DesktopPicture(style: style, artwork: artwork) }
    }
}

private struct GlowPicture: View {
    let style: String

    var body: some View {
        let pink = Color.aftertone
        ZStack {
            Color(white: 0.09)
            if style == "Corners" {
                ForEach([UnitPoint.topLeading, .topTrailing, .bottomLeading, .bottomTrailing], id: \.self) { corner in
                    RadialGradient(colors: [pink.opacity(0.75), pink.opacity(0.2), .clear], center: corner, startRadius: 0, endRadius: 32)
                }
            } else {
                light(from: .leading, to: .trailing, reach: 0.30)
                if style != "Sides" { light(from: .top, to: .bottom, reach: 0.33) }
                if style == "Rim" {
                    RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(pink, lineWidth: 1)
                    Capsule().fill(.black).frame(width: 18, height: 7).frame(maxHeight: .infinity, alignment: .top).padding(.top, 1)
                }
            }
        }
    }

    private func light(from start: UnitPoint, to end: UnitPoint, reach: Double) -> some View {
        let edge = Color.aftertone.opacity(0.82)
        return LinearGradient(stops: [.init(color: edge, location: 0), .init(color: .clear, location: reach),
                                      .init(color: .clear, location: 1 - reach), .init(color: edge, location: 1)], startPoint: start, endPoint: end)
    }
}

// Each desktop scene in small, with the cover of the current song.
private struct DesktopPicture: View {
    let style: String
    let artwork: NSImage?

    var body: some View {
        let light = albumAccent(artwork) ?? .indigo
        ZStack {
            Color(white: 0.07)
            LinearGradient(colors: [light.opacity(0.42), light.opacity(0.10)], startPoint: .top, endPoint: .bottom)
            switch style {
            case "Turntable":
                OverlayRecord(artwork: artwork, size: 40)
            case "Sleeve":
                OverlayRecord(artwork: artwork, size: 31).offset(x: 12)
                OverlayArtwork(artwork: artwork, size: 33).offset(x: -7)
            case "Aura":
                RadialGradient(colors: [light.opacity(0.9), .clear], center: .center, startRadius: 6, endRadius: 44)
                OverlayArtwork(artwork: artwork, size: 25)
            default:
                VStack(spacing: 6) {
                    ForEach([(34, 0.25), (52, 0.95), (40, 0.25)], id: \.0) { line in
                        Capsule().fill(.white.opacity(line.1)).frame(width: CGFloat(line.0), height: 4)
                    }
                }
            }
        }
    }
}
