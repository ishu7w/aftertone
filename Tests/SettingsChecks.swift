import Foundation

@MainActor
func checkSettings() {
    // A style the rest of the app does not know would do nothing, and its settings file could not be imported.
    precondition(VisualStylePicker.glowStyles.map(\.name) == Preferences.choices["glowStyle"])
    precondition(VisualStylePicker.desktopStyles.map(\.name) == Preferences.choices["desktopStyle"])
    // The lights in the sidebar follow switches that exist.
    for page in Page.allCases {
        if let key = page.main?.key { precondition((Preferences.switches + Preferences.local).contains(key), key) }
    }
    // Every preset fits the sliders and is recognized again. Bands moved by hand belong to none.
    for preset in EqualizerControls.presets {
        precondition(preset.gains.count == EqualizerControls.bands.count && preset.gains.allSatisfy((-12...12).contains))
        precondition(EqualizerControls.preset(for: preset.gains) == preset.name)
    }
    precondition(EqualizerControls.preset(for: [7, 5, 0, -1, 0.5]).isEmpty)
    print("Style names, sidebar lights and equalizer preset checks passed.")
}
