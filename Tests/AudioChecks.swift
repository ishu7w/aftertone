import AVFoundation

func checkAudio() {
    let ring = StereoRing()
    let format = AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 2)!
    let output = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 4)!
    output.frameLength = 4
    let channels = output.floatChannelData!
    func push(_ samples: [Float]) {
        samples.withUnsafeBytes { bytes in
            var buffer = AudioBufferList(mNumberBuffers: 1, mBuffers: AudioBuffer(
                mNumberChannels: 2, mDataByteSize: UInt32(bytes.count),
                mData: UnsafeMutableRawPointer(mutating: bytes.baseAddress)))
            ring.push(&buffer)
        }
    }
    push([0.5, -0.5, 0.25, -0.25])
    ring.render(output.mutableAudioBufferList, frames: 4)
    precondition(channels[0][0] == 0 && ring.readings().bufferedFrames == 2)
    ring.setForwarding(true)
    ring.render(output.mutableAudioBufferList, frames: 5)
    precondition(ring.readings().bufferedFrames == 2)
    ring.render(output.mutableAudioBufferList, frames: 4)
    precondition(channels[0][0] == 0.5 && channels[1][0] == -0.5)
    precondition(channels[0][1] == 0.25 && channels[1][1] == -0.25)
    precondition(channels[0][2] == 0 && channels[1][3] == 0)
    ring.push(output.audioBufferList)
    ring.render(output.mutableAudioBufferList, frames: 4)
    precondition(channels[0][1] == 0.25 && channels[1][1] == -0.25)
    push([1, -1] + Array(repeating: Float(0.125), count: 8192))
    precondition(ring.readings().bufferedFrames == 4096)
    ring.render(output.mutableAudioBufferList, frames: 4)
    precondition(channels[0][0] == 0.125 && channels[1][0] == 0.125)
}

@available(macOS 14.2, *)
func checkFilter() throws {
    func energy(_ frequency: Double, _ bands: [Double]) throws -> Double {
        let engine = AVAudioEngine()
        let player = AVAudioPlayerNode()
        let filter = AVAudioUnitEQ(numberOfBands: 5)
        SpotifyEqualizer.configure(filter, bands: bands)
        let format = AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 2)!
        engine.attach(player)
        engine.attach(filter)
        engine.connect(player, to: filter, format: format)
        engine.connect(filter, to: engine.mainMixerNode, format: format)
        try engine.enableManualRenderingMode(.offline, format: format, maximumFrameCount: 4096)
        let input = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 16384)!
        input.frameLength = input.frameCapacity
        for index in 0..<Int(input.frameLength) {
            let value = Float(0.2 * sin(2 * Double.pi * frequency * Double(index) / 48000))
            input.floatChannelData![0][index] = value
            input.floatChannelData![1][index] = value
        }
        player.scheduleBuffer(input)
        try engine.start()
        defer { engine.stop() }
        player.play()
        let output = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 4096)!
        for _ in 0..<3 {
            let status = try engine.renderOffline(4096, to: output)
            precondition(status == .success && output.frameLength == 4096)
        }
        return (0..<4096).reduce(0.0) { sum, index in
            let sample = Double(output.floatChannelData![0][index])
            return sum + sample * sample
        }
    }
    let flat = [Double](repeating: 0, count: 5)
    let cut: [Double] = [0, 0, -12, 0, 0]
    let reference = try energy(650, flat)
    let center = try energy(650, cut)
    let high = try energy(8000, cut)
    precondition(reference > 0 && center < reference * 0.15 && high > reference * 0.8)
    print(String(format: "Offline EQ at 650 Hz: %.2f dB vs flat", 10 * log10(center / reference)))
}
