import AppKit

/// Generates short percussion samples on first use. No captured keystroke data enters the synthesizer.
final class KeyboardSamples {
    private var sounds: [String: [[NSSound]]] = [:]
    private var voice = 0

    func play(style: String, variant: Int) {
        let retro = style == "Retro"
        let key = retro ? "Retro" : "Office"
        if sounds[key] == nil {
            sounds[key] = (0..<4).map { variant in
                let wave = makeWave(retro: retro, variant: variant)
                return (0..<3).compactMap { _ in NSSound(data: wave) }
            }
        }
        guard let samples = sounds[key]?[variant], !samples.isEmpty else { return }
        let sample = samples[voice % samples.count]
        voice += 1
        if sample.isPlaying { sample.stop() }
        sample.play()
    }

    private func makeWave(retro: Bool, variant: Int) -> Data {
        let sampleRate = 22_050
        let frames = retro ? 1_320 : 950
        var data = Data("RIFF".utf8)
        func append<T: FixedWidthInteger>(_ value: T) {
            withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) }
        }
        append(UInt32(36 + frames * 2))
        data.append(contentsOf: "WAVEfmt ".utf8)
        append(UInt32(16))
        append(UInt16(1))
        append(UInt16(1))
        append(UInt32(sampleRate))
        append(UInt32(sampleRate * 2))
        append(UInt16(2))
        append(UInt16(16))
        data.append(contentsOf: "data".utf8)
        append(UInt32(frames * 2))

        var noiseState = UInt32(1103 + variant * 853)
        var lowNoise: Double = 0
        for frame in 0..<frames {
            let time = Double(frame) / Double(sampleRate)
            noiseState = noiseState &* 1_664_525 &+ 1_013_904_223
            let noise = Double(noiseState >> 8) / Double(0xFF_FFFF) * 2 - 1
            lowNoise = lowNoise * 0.73 + noise * 0.27
            let pitch = Double((retro ? 390 : 255) + variant * 19)
            let body = sin(2 * .pi * pitch * time) * exp(-time * 110)
            let tap = (noise * 0.26 + lowNoise * 0.75) * exp(-time * (retro ? 110 : 225))
            let clack = sin(2 * .pi * (retro ? 1930 : 2700) * time) * exp(-time * 390)
            let fadeIn = min(1, time * 2800)
            let sample = (body * (retro ? 0.23 : 0.11) + tap * 0.47 + clack * 0.10) * fadeIn
            append(Int16(sample * Double(Int16.max)))
        }
        return data
    }
}
