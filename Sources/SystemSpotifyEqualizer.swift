import AppKit
import AVFoundation
import CoreAudio
import os

// Opened and closed away from the interface, but never used from two places at once.
protocol SpotifyEqualizerRoute: AnyObject, Sendable {
    func configure(_ bands: [Double])
    func updateRoute() throws -> Bool
    func stop()
}

/// Reads only Spotify's audio process. The direct output stays active until the
/// tap has delivered a signal and the replacement audio render is already running.
@available(macOS 14.2, *)
final class SpotifyEqualizer: SpotifyEqualizerRoute, @unchecked Sendable {
    private let tapDescription = CATapDescription()
    private var tap = AudioObjectID(kAudioObjectUnknown)
    private var aggregate = AudioObjectID(kAudioObjectUnknown)
    private var ioProc: AudioDeviceIOProcID?
    private var ioStarted = false
    private var muted = false
    private let engine = AVAudioEngine()
    private let filter = AVAudioUnitEQ(numberOfBands: 5)
    private let ring = StereoRing()

    enum Error: LocalizedError {
        case audio(OSStatus), unavailable, unsupported, suspended

        var errorDescription: String? {
            switch self {
            case .audio(let status): return "Spotify audio could not be routed (\(status))."
            case .unavailable: return "Waiting for Spotify’s audio stream."
            case .unsupported: return "Spotify’s current audio format cannot be equalized."
            case .suspended: return "Spotify audio was returned to its original output."
            }
        }
    }

    init(pid: pid_t, bands: [Double]) throws {
        do { try start(pid: pid, bands: bands) }
        catch {
            stop()
            throw error
        }
    }

    deinit { stop() }

    func configure(_ bands: [Double]) {
        Self.configure(filter, bands: bands)
    }

    static func configure(_ filter: AVAudioUnitEQ, bands: [Double]) {
        guard filter.bands.count == 5 else { return }
        guard bands.count == 5, bands.allSatisfy(\.isFinite) else { return }
        let frequencies: [Float] = [55, 180, 650, 2400, 8000]
        for (index, band) in filter.bands.enumerated() {
            band.filterType = index == 0 ? .lowShelf : index == 4 ? .highShelf : .parametric
            band.frequency = frequencies[index]
            band.bandwidth = 1.8
            band.gain = Float(max(-12, min(12, bands[index])))
            band.bypass = false
        }
        filter.globalGain = -Float(max(0, min(12, bands.max() ?? 0)))
    }

    /// Call on the main actor while settings enable Spotify equalization. After an error, call stop.
    func updateRoute() throws -> Bool {
        let readings = ring.readings()
        let now = ProcessInfo.processInfo.systemUptime
        let sourceReady = now - readings.signalTime < 0.22
        let renderHealthy = engine.isRunning && now - readings.renderTime < 0.22
        if muted {
            // Release the source if output stops responding. Silence while paused is valid.
            if !renderHealthy || now - readings.inputTime >= 0.40 { throw Error.suspended }
            return true
        }
        if sourceReady && renderHealthy && readings.bufferedFrames > 256 {
            try setMuteBehavior(.mutedWhenTapped)
            ring.setForwarding(true)
            muted = true
            return true
        }
        return false
    }

    private func start(pid: pid_t, bands: [Double]) throws {
        var pid = pid
        var target = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        var address = propertyAddress(kAudioHardwarePropertyTranslatePIDToProcessObject)
        let status = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address,
                                                UInt32(MemoryLayout<pid_t>.size), &pid, &size, &target)
        guard status == noErr, target != kAudioObjectUnknown else { throw Error.unavailable }

        tapDescription.name = "Aftertone Spotify Equalizer"
        tapDescription.uuid = UUID()
        tapDescription.isPrivate = true
        tapDescription.isExclusive = false
        tapDescription.isMixdown = true
        tapDescription.isMono = false
        tapDescription.processes = [target]
        tapDescription.muteBehavior = .unmuted
        try check(AudioHardwareCreateProcessTap(tapDescription, &tap))

        var format = AudioStreamBasicDescription()
        var formatSize = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        address = propertyAddress(kAudioTapPropertyFormat)
        try check(AudioObjectGetPropertyData(tap, &address, 0, nil, &formatSize, &format))
        guard format.mFormatID == kAudioFormatLinearPCM, format.mFormatFlags & kAudioFormatFlagIsFloat != 0,
              format.mBitsPerChannel == 32, format.mChannelsPerFrame == 2,
              let renderFormat = AVAudioFormat(standardFormatWithSampleRate: format.mSampleRate, channels: 2)
        else { throw Error.unsupported }

        let config: [String: Any] = [
            kAudioAggregateDeviceNameKey: "Aftertone Spotify Equalizer",
            kAudioAggregateDeviceUIDKey: "local.allmac.eq.\(UUID().uuidString)",
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceTapListKey: [[kAudioSubTapUIDKey: tapDescription.uuid.uuidString]]
        ]
        try check(AudioHardwareCreateAggregateDevice(config as CFDictionary, &aggregate))
        let ring = self.ring
        try check(AudioDeviceCreateIOProcIDWithBlock(&ioProc, aggregate, nil) { _, input, _, _, _ in
            ring.push(input)
        })
        guard let ioProc else { throw Error.unavailable }

        let source = AVAudioSourceNode(format: renderFormat) { _, _, frames, output in
            ring.render(output, frames: Int(frames))
            return noErr
        }
        engine.attach(source)
        engine.attach(filter)
        engine.connect(source, to: filter, format: renderFormat)
        engine.connect(filter, to: engine.mainMixerNode, format: renderFormat)
        configure(bands)
        engine.prepare()
        try engine.start()

        try check(AudioDeviceStart(aggregate, ioProc))
        ioStarted = true
    }

    func stop() {
        if muted { try? setMuteBehavior(.unmuted) }
        muted = false
        ring.setForwarding(false)
        if let ioProc {
            if ioStarted { AudioDeviceStop(aggregate, ioProc) }
            AudioDeviceDestroyIOProcID(aggregate, ioProc)
        }
        if aggregate != kAudioObjectUnknown { AudioHardwareDestroyAggregateDevice(aggregate) }
        if tap != kAudioObjectUnknown { AudioHardwareDestroyProcessTap(tap) }
        ioProc = nil
        ioStarted = false
        aggregate = AudioObjectID(kAudioObjectUnknown)
        tap = AudioObjectID(kAudioObjectUnknown)
        if engine.isRunning { engine.stop() }
    }

    private func setMuteBehavior(_ behavior: CATapMuteBehavior) throws {
        tapDescription.muteBehavior = behavior
        var description = Unmanaged.passUnretained(tapDescription).toOpaque()
        var address = propertyAddress(kAudioTapPropertyDescription)
        try check(AudioObjectSetPropertyData(tap, &address, 0, nil, UInt32(MemoryLayout<UnsafeMutableRawPointer>.size), &description))
    }

    private func propertyAddress(_ selector: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
        .init(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    }

    private func check(_ status: OSStatus) throws {
        if status != noErr { throw Error.audio(status) }
    }
}

final class StereoRing: @unchecked Sendable {
    struct Readings {
        var signalTime: TimeInterval = 0
        var inputTime: TimeInterval = 0
        var renderTime: TimeInterval = 0
        var bufferedFrames = 0
    }

    private struct State {
        var read = 0
        var write = 0
        var forwarding = false
        var readings = Readings()
    }

    // Keep the buffer short to limit lag, and skip a real-time callback if the other
    // thread is holding the lock. This avoids blocking either Core Audio thread.
    private let capacity = 4096
    private let stereo: UnsafeMutablePointer<Float>
    private let state = OSAllocatedUnfairLock(initialState: State())

    init() {
        stereo = .allocate(capacity: capacity * 2)
        stereo.initialize(repeating: 0, count: capacity * 2)
    }

    deinit { stereo.deallocate() }

    func readings() -> Readings { state.withLock { $0.readings } }

    func setForwarding(_ enabled: Bool) { state.withLock { $0.forwarding = enabled } }

    func push(_ input: UnsafePointer<AudioBufferList>) {
        let buffers = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input))
        guard let first = buffers.first,
              let left = first.mData?.assumingMemoryBound(to: Float.self) else { return }

        let interleaved = buffers.count == 1 && first.mNumberChannels == 2
        let right: UnsafeMutablePointer<Float>
        let frames: Int
        if interleaved {
            frames = Int(first.mDataByteSize) / (MemoryLayout<Float>.size * 2)
            right = left + 1
        } else {
            guard buffers.count == 2, first.mNumberChannels == 1, buffers[1].mNumberChannels == 1,
                  let rightData = buffers[1].mData?.assumingMemoryBound(to: Float.self) else { return }
            frames = Int(min(first.mDataByteSize, buffers[1].mDataByteSize)) / MemoryLayout<Float>.size
            right = rightData
        }

        guard frames > 0 else { return }
        let now = ProcessInfo.processInfo.systemUptime
        let channelAddresses = (Int(bitPattern: left), Int(bitPattern: right))
        _ = state.withLockIfAvailable { state in
            guard let left = UnsafePointer<Float>(bitPattern: channelAddresses.0),
                  let right = UnsafePointer<Float>(bitPattern: channelAddresses.1) else { return }
            let stride = interleaved ? 2 : 1
            let start = max(0, frames - capacity)
            var peak: Float = 0
            for index in start..<frames {
                let l = left[index * stride]
                let r = right[index * stride]
                stereo[state.write * 2] = l
                stereo[state.write * 2 + 1] = r
                state.write = (state.write + 1) % capacity
                peak = max(peak, abs(l), abs(r))
            }
            let overflow = max(0, state.readings.bufferedFrames + frames - start - capacity)
            state.read = (state.read + overflow) % capacity
            state.readings.bufferedFrames = min(capacity, state.readings.bufferedFrames + frames - start)
            state.readings.inputTime = now
            if peak > 0.00005 { state.readings.signalTime = now }
        }
    }

    func render(_ output: UnsafeMutablePointer<AudioBufferList>, frames: Int) {
        let buffers = UnsafeMutableAudioBufferListPointer(output)
        for buffer in buffers {
            if let data = buffer.mData { memset(data, 0, Int(buffer.mDataByteSize)) }
        }
        guard buffers.count == 2, frames > 0,
              buffers[0].mNumberChannels == 1, buffers[1].mNumberChannels == 1,
              frames <= Int(min(buffers[0].mDataByteSize, buffers[1].mDataByteSize)) / MemoryLayout<Float>.size,
              let left = buffers[0].mData?.assumingMemoryBound(to: Float.self),
              let right = buffers[1].mData?.assumingMemoryBound(to: Float.self) else { return }
        let now = ProcessInfo.processInfo.systemUptime
        let channelAddresses = (Int(bitPattern: left), Int(bitPattern: right))
        _ = state.withLockIfAvailable { state in
            guard let left = UnsafeMutablePointer<Float>(bitPattern: channelAddresses.0),
                  let right = UnsafeMutablePointer<Float>(bitPattern: channelAddresses.1) else { return }
            state.readings.renderTime = now
            if !state.forwarding {
                // Warm up the renderer silently and retain only a small preroll.
                let stale = max(0, state.readings.bufferedFrames - 1024)
                state.read = (state.read + stale) % capacity
                state.readings.bufferedFrames -= stale
                return
            }
            let count = min(frames, state.readings.bufferedFrames)
            for index in 0..<count {
                left[index] = stereo[state.read * 2]
                right[index] = stereo[state.read * 2 + 1]
                state.read = (state.read + 1) % capacity
            }
            state.readings.bufferedFrames -= count
        }
    }
}
