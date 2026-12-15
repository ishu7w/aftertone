import SwiftUI

struct InlineGlowPicker: View {
    let title: String
    let values: [String]
    let refresh: () -> Void
    @AppStorage private var selected: String

    init(title: String, key: String, values: [String], refresh: @escaping () -> Void) {
        self.title = title
        self.values = values
        self.refresh = refresh
        _selected = AppStorage(wrappedValue: values[0], key)
    }

    var body: some View {
        HStack {
            Text(title).font(.system(size: 13, weight: .medium))
            Spacer()
            Picker(title, selection: $selected) {
                ForEach(values, id: \.self) { Text($0).tag($0) }
            }.pickerStyle(.segmented).labelsHidden().frame(width: 206)
        }.padding(11).onChange(of: selected) { _, _ in refresh() }
    }
}

struct VisualStylePicker: View {
    enum Kind { case lyrics, glow }
    let kind: Kind
    var onSelect: () -> Void = {}
    @AppStorage("lyricsStyle") private var lyrics = "Lines"
    @AppStorage("glowStyle") private var glow = "Edges"

    private var items: [(String, String, String)] {
        if kind == .lyrics {
            return [("Lines","text.alignleft",""), ("Big Words","textformat.size",""),
                    ("Lens","camera.aperture",""), ("Stars","sparkles",""), ("Terminal","terminal.fill","")]
        }
        return [("Rim","","A line around the screen"), ("Edges","","Light along every edge"),
                ("Corners","","Out of the four corners"), ("Sides","","Light down both sides")]
    }

    var body: some View {
        HStack(alignment: .top, spacing: kind == .glow ? 10 : 4) {
            ForEach(items, id: \.0) { name, icon, detail in
                let selected = (kind == .lyrics ? lyrics : glow) == name
                Button {
                    if kind == .lyrics { lyrics = name } else { glow = name }
                    onSelect()
                } label: {
                    VStack(alignment: kind == .glow ? .leading : .center, spacing: 6) {
                        if kind == .glow {
                            GlowThumbnail(style: name, selected: selected).frame(height: 63)
                        } else {
                            Image(systemName: icon).font(.system(size: 16, weight: .medium))
                                .frame(width: 40, height: 40)
                                .background {
                                    if selected {
                                        RoundedRectangle(cornerRadius: 12).fill(.linearGradient(colors: [Color(red: 1, green: 0.49, blue: 0.63), Color(red: 1, green: 0.26, blue: 0.43)], startPoint: .top, endPoint: .bottom))
                                    } else {
                                        RoundedRectangle(cornerRadius: 12).fill(.primary.opacity(0.08))
                                    }
                                }
                                .foregroundStyle(selected ? Color.white : Color.primary.opacity(0.74))
                        }
                        Text(name).font(.system(size: 11.5, weight: selected ? .bold : .medium)).lineLimit(1)
                        if !detail.isEmpty {
                            Text(detail).font(.system(size: 10.5)).foregroundStyle(.secondary)
                                .lineLimit(2).frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }.frame(maxWidth: .infinity, alignment: kind == .glow ? .leading : .center)
                    .contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityAddTraits(selected ? [.isSelected] : [])
            }
        }.padding(11).modifier(Card())
    }
}

private struct GlowThumbnail: View {
    let style: String
    let selected: Bool
    private let pink = Color(red: 1, green: 0.24, blue: 0.54)
    var body: some View {
        ZStack {
            Color(white: 0.10)
            if style == "Corners" {
                ForEach([UnitPoint.topLeading, .topTrailing, .bottomLeading, .bottomTrailing], id: \.self) { corner in
                    RadialGradient(colors: [pink.opacity(0.58), pink.opacity(0.15), .clear], center: corner, startRadius: 0, endRadius: 35)
                }
            } else {
                LinearGradient(stops: [.init(color: pink.opacity(0.85), location: 0), .init(color: .clear, location: 0.30), .init(color: .clear, location: 0.70), .init(color: pink.opacity(0.85), location: 1)], startPoint: .leading, endPoint: .trailing)
                if style != "Sides" {
                    LinearGradient(stops: [.init(color: pink.opacity(0.8), location: 0), .init(color: .clear, location: 0.33), .init(color: .clear, location: 0.67), .init(color: pink.opacity(0.8), location: 1)], startPoint: .top, endPoint: .bottom)
                }
                if style == "Rim" {
                    RoundedRectangle(cornerRadius: 8).strokeBorder(pink, lineWidth: 1)
                    VStack { RoundedRectangle(cornerRadius: 4).fill(Color(white: 0.05)).frame(width: 17, height: 8); Spacer() }
                }
            }
        }.clipShape(.rect(cornerRadius: 9))
            .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(pink.opacity(selected ? 1 : 0), lineWidth: 2))
            .accessibilityHidden(true)
    }
}
