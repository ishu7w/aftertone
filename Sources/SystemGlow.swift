import AppKit
import CoreAudio
import os

protocol AudioLevelMeter: AnyObject {
    var hasHeard: Bool { get }
    func setAnalyzing(_ enabled: Bool)
    func close()
}

// The time between a sound reaching the Mac's mixer and the listener. Wireless headphones add the most.
func outputDelay(of device: AudioObjectID) -> Double {
    func number(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope) -> UInt32 {
        var address = AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        return AudioObjectGetPropertyData(object, &address, 0, nil, &size, &value) == noErr ? value : 0
    }
    var address = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyNominalSampleRate, mScope: kAudioObjectPropertyScopeGlobal,
                                             mElement: kAudioObjectPropertyElementMain)
    var rate = 0.0
    var size = UInt32(MemoryLayout<Double>.size)
    guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, &rate) == noErr, rate > 0 else { return 0 }
    let output = kAudioObjectPropertyScopeOutput
    var frames = Double(number(device, kAudioDevicePropertyLatency, output)) + Double(number(device, kAudioDevicePropertySafetyOffset, output))
        + Double(number(device, kAudioDevicePropertyBufferFrameSize, output))
    address = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyStreams, mScope: output, mElement: kAudioObjectPropertyElementMain)
    var stream = AudioObjectID(kAudioObjectUnknown)
    size = UInt32(MemoryLayout<AudioObjectID>.size)
    if AudioObjectGetPropertyData(device, &address, 0, nil, &size, &stream) == noErr, stream != kAudioObjectUnknown {
        frames += Double(number(stream, kAudioStreamPropertyLatency, kAudioObjectPropertyScopeGlobal))
    }
    return min(0.6, frames / rate)
}

@available(macOS 14.2, *)
final class SystemAudioMeter: AudioLevelMeter {
    private struct Analysis {
        var enabled = true
        var analyzer: BeatAnalyzer
        var silence = SilentSpell()
    }
    private var analysis: OSAllocatedUnfairLock<Analysis>?
    private let queue = DispatchQueue(label: "Aftertone.BeatGlow", qos: .userInteractive)
    private let onReading: @Sendable (BeatAnalyzer.Reading) -> Void
    private var tapID = AudioObjectID(kAudioObjectUnknown)
    private var deviceID = AudioObjectID(kAudioObjectUnknown)
    private var ioProc: AudioDeviceIOProcID?
    private var started = false

    init(onReading: @escaping @Sendable (BeatAnalyzer.Reading) -> Void) throws {
        self.onReading = onReading
        do { try start() }
        catch {
            close()
            throw error
        }
    }

    deinit { close() }

    private func start() throws {
        let description = CATapDescription()
        description.name = "Aftertone Beat Glow"
        description.uuid = UUID()
        description.isPrivate = true
        description.isMixdown = true
        description.isMono = false
        description.isExclusive = true
        description.muteBehavior = .unmuted

        // Exclude our own audio so synthetic key sounds do not trigger the visualizer.
        var pid = ProcessInfo.processInfo.processIdentifier
        var process = AudioObjectID(kAudioObjectUnknown)
        var processSize = UInt32(MemoryLayout<AudioObjectID>.size)
        var processAddress = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyTranslatePIDToProcessObject,
                                                        mScope: kAudioObjectPropertyScopeGlobal,
                                                        mElement: kAudioObjectPropertyElementMain)
        if AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &processAddress,
                                      UInt32(MemoryLayout<pid_t>.size), &pid, &processSize, &process) == noErr,
           process != kAudioObjectUnknown {
            description.processes = [process]
        }
        try check(AudioHardwareCreateProcessTap(description, &tapID))

        var format = AudioStreamBasicDescription()
        var formatSize = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        var formatAddress = AudioObjectPropertyAddress(mSelector: kAudioTapPropertyFormat, mScope: kAudioObjectPropertyScopeGlobal,
                                                       mElement: kAudioObjectPropertyElementMain)
        try check(AudioObjectGetPropertyData(tapID, &formatAddress, 0, nil, &formatSize, &format))
        guard format.mFormatID == kAudioFormatLinearPCM, format.mFormatFlags & kAudioFormatFlagIsFloat != 0,
              format.mBitsPerChannel == 32 else { throw MeterError.unsupportedFormat }

        let configuration: [String: Any] = [
            kAudioAggregateDeviceNameKey: "Aftertone Beat Glow",
            kAudioAggregateDeviceUIDKey: "Aftertone.Glow.\(UUID().uuidString)",
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceTapListKey: [[
                kAudioSubTapUIDKey: description.uuid.uuidString,
                kAudioSubTapDriftCompensationKey: true
            ]]
        ]
        try check(AudioHardwareCreateAggregateDevice(configuration as CFDictionary, &deviceID))
        let analysis = OSAllocatedUnfairLock(initialState: Analysis(analyzer: BeatAnalyzer(sampleRate: format.mSampleRate)))
        self.analysis = analysis
        let onReading = self.onReading
        let device = deviceID, usual = Self.pieceSize(of: device)
        let resizing = DispatchQueue(label: "Aftertone.BeatGlow.pieces", qos: .userInitiated)
        // Deliver on a normal queue, because reporting a beat is not safe on the realtime audio thread.
        try check(AudioDeviceCreateIOProcIDWithBlock(&ioProc, deviceID, queue) { _, input, _, _, _ in
            let buffers = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input))
            guard let buffer = buffers.first(where: { $0.mDataByteSize > 0 }),
                  let data = buffer.mData?.assumingMemoryBound(to: Float.self) else { return }
            let channels = max(1, Int(buffer.mNumberChannels))
            let frames = Int(buffer.mDataByteSize) / MemoryLayout<Float>.stride / channels
            let now = ProcessInfo.processInfo.systemUptime
            let (reading, silent) = analysis.withLockUnchecked { state -> (BeatAnalyzer.Reading?, Bool?) in
                guard state.enabled else { return (nil, nil) }
                let reading = state.analyzer.process(data, frames: frames, channels: channels, at: now)
                let change = state.silence.hear(state.analyzer.hears || !reading.beats.isEmpty, at: now)
                return (state.silence.long && change == nil ? nil : reading, change)
            }
            // In a long silence the sound arrives in large pieces, so the Mac wakes up far less often.
            if let silent, let usual { resizing.async { Self.setPieceSize(silent ? max(usual, 4096) : usual, of: device) } }
            if let reading, !reading.beats.isEmpty || reading.level != nil { onReading(reading) }
        })
        guard let ioProc else { throw MeterError.unavailable }
        try check(AudioDeviceStart(deviceID, ioProc))
        started = true
    }

    private static var pieceSizeAddress: AudioObjectPropertyAddress {
        .init(mSelector: kAudioDevicePropertyBufferFrameSize, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    }

    private static func pieceSize(of device: AudioObjectID) -> UInt32? {
        var address = pieceSizeAddress, value: UInt32 = 0, size = UInt32(MemoryLayout<UInt32>.size)
        return AudioObjectGetPropertyData(device, &address, 0, nil, &size, &value) == noErr && value > 0 ? value : nil
    }

    private static func setPieceSize(_ frames: UInt32, of device: AudioObjectID) {
        var address = pieceSizeAddress, value = frames
        AudioObjectSetPropertyData(device, &address, 0, nil, UInt32(MemoryLayout<UInt32>.size), &value)
    }

    // Closing an audio device can take a while, so it happens away from the interface.
    func close() {
        let device = deviceID, tap = tapID, proc = ioProc, running = started
        ioProc = nil
        deviceID = AudioObjectID(kAudioObjectUnknown)
        tapID = AudioObjectID(kAudioObjectUnknown)
        started = false
        guard device != kAudioObjectUnknown || tap != kAudioObjectUnknown else { return }
        DispatchQueue.global(qos: .utility).async {
            if let proc {
                if running { AudioDeviceStop(device, proc) }
                AudioDeviceDestroyIOProcID(device, proc)
            }
            if device != kAudioObjectUnknown { AudioHardwareDestroyAggregateDevice(device) }
            if tap != kAudioObjectUnknown { AudioHardwareDestroyProcessTap(tap) }
        }
    }

    var hasHeard: Bool { analysis?.withLockUnchecked { $0.analyzer.heardAnything } ?? false }

    func setAnalyzing(_ enabled: Bool) {
        analysis?.withLock { $0.enabled = enabled }
    }

    private func check(_ status: OSStatus) throws {
        if status != noErr { throw MeterError.audioStatus(status) }
    }

    private enum MeterError: LocalizedError {
        case unsupportedFormat, unavailable, audioStatus(OSStatus)

        var errorDescription: String? {
            switch self {
            case .unsupportedFormat: return "The system audio format is unsupported."
            case .unavailable: return "The system audio stream is unavailable."
            case .audioStatus(let status): return "System audio unavailable (\(status)). Check macOS audio access."
            }
        }
    }
}
