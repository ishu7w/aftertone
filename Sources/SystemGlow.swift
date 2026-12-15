import AppKit
import Accelerate
import CoreAudio
import QuartzCore
import os

protocol AudioLevelMeter: AnyObject {
    func beatPulse() -> Float
    func setAnalyzing(_ enabled: Bool)
}

struct BeatOnsetDetector {
    private var fast: Float = 0
    private var baseline: Float = 0
    private var lastSample: Double?
    private var lastBeat = -Double.infinity
    private var armed = true

    mutating func ingest(_ rms: Float, at time: Double) {
        let elapsed = lastSample.map { time - $0 } ?? 0.01
        if elapsed > 0.4 { self = Self() }
        lastSample = time
        let interval = Float(min(0.05, max(0.001, elapsed)))
        fast += (rms - fast) * (1 - exp(-interval / (rms > fast ? 0.012 : 0.045)))
        baseline += (rms - baseline) * (1 - exp(-interval / 0.24))
        if fast < max(0.010, baseline * 1.15) { armed = true }
        if armed, time - lastBeat >= 0.18, fast > max(0.016, baseline * 1.48) {
            lastBeat = time
            armed = false
        }
    }

    func pulse(at time: Double) -> Float {
        guard time - (lastSample ?? -.infinity) < 0.22 else { return 0 }
        return Float(exp(-(time - lastBeat) / 0.105))
    }
}

@available(macOS 14.2, *)
final class SystemAudioMeter: AudioLevelMeter {
    private let level = OSAllocatedUnfairLock<BeatOnsetDetector?>(initialState: BeatOnsetDetector())
    private var tapID = AudioObjectID(kAudioObjectUnknown)
    private var deviceID = AudioObjectID(kAudioObjectUnknown)
    private var ioProc: AudioDeviceIOProcID?
    private var started = false

    init() throws {
        do { try start() }
        catch {
            stop()
            throw error
        }
    }

    deinit { stop() }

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
        let level = self.level
        try check(AudioDeviceCreateIOProcIDWithBlock(&ioProc, deviceID, nil) { _, input, _, _, _ in
            guard level.withLockIfAvailable({ $0 != nil }) == true else { return }
            var sum: Float = 0
            var count = 0
            for buffer in UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input)) {
                let frames = Int(buffer.mDataByteSize) / MemoryLayout<Float>.stride
                guard frames > 0, let data = buffer.mData?.assumingMemoryBound(to: Float.self) else { continue }
                var squareSum: Float = 0
                vDSP_svesq(data, 1, &squareSum, vDSP_Length(frames))
                sum += squareSum
                count += frames
            }
            guard count > 0 else { return }
            let rms = sqrt(sum / Float(count))
            guard rms.isFinite else { return }
            let now = ProcessInfo.processInfo.systemUptime
            _ = level.withLockIfAvailable { reading in
                reading?.ingest(rms, at: now)
            }
        })
        guard let ioProc else { throw MeterError.unavailable }
        try check(AudioDeviceStart(deviceID, ioProc))
        started = true
    }

    private func stop() {
        if let ioProc {
            if started { AudioDeviceStop(deviceID, ioProc) }
            AudioDeviceDestroyIOProcID(deviceID, ioProc)
        }
        if deviceID != kAudioObjectUnknown { AudioHardwareDestroyAggregateDevice(deviceID) }
        if tapID != kAudioObjectUnknown { AudioHardwareDestroyProcessTap(tapID) }
        ioProc = nil
        deviceID = AudioObjectID(kAudioObjectUnknown)
        tapID = AudioObjectID(kAudioObjectUnknown)
        started = false
    }

    func beatPulse() -> Float {
        let reading = level.withLock { $0 }
        return reading?.pulse(at: ProcessInfo.processInfo.systemUptime) ?? 0
    }

    func setAnalyzing(_ enabled: Bool) {
        level.withLock { detector in
            if enabled && detector == nil { detector = BeatOnsetDetector() }
            if !enabled { detector = nil }
        }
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

final class GlowView: NSView {
    private var style = ""
    private var tint = NSColor.clear
    private var thickness: CGFloat = -1
    private var intensityStep: Int?
    private var rimPhaseStep: Int?
    private var rimGradient: CAGradientLayer?
    var physicalNotch = CGSize.zero
    private var notchWidth: CGFloat = 0
    private var edgeLayers: [CALayer] = []

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.masksToBounds = true
    }

    required init?(coder: NSCoder) { nil }

    override func layout() {
        super.layout()
        rebuild()
    }

    func update(style: String, tint: NSColor, thickness: CGFloat, intensity: CGFloat, rimPhase: Double?, islandWidth: CGFloat?) {
        let width = physicalNotch.height > 0 ? (islandWidth ?? physicalNotch.width + 14) : 0
        if self.style != style || self.tint != tint || abs(self.thickness - thickness) > 0.001 ||
            (style == "Rim" && notchWidth != width) {
            self.style = style
            self.tint = tint
            self.thickness = thickness
            notchWidth = width
            rebuild()
        }
        // Update only when opacity or the visible sweep changes.
        let step = Int((min(1, max(0, intensity)) * 255).rounded())
        let phaseStep = rimPhase.map { Int($0 * 360) }
        let rimChanged = rimGradient != nil && (step > 0 || phaseStep == nil) && rimPhaseStep != phaseStep
        guard intensityStep != step || rimChanged else { return }
        intensityStep = step
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer?.opacity = Float(step) / 255
        if rimChanged, let rimGradient {
            rimPhaseStep = phaseStep
            if let phaseStep {
                let angle = Double(phaseStep) * .pi / 180
                rimGradient.endPoint = CGPoint(x: 0.5 + cos(angle) * 0.5,
                                               y: 0.5 + sin(angle) * 0.5)
                rimGradient.colors = rimSweepColors
            } else {
                rimGradient.colors = [tint.cgColor, tint.cgColor, tint.cgColor, tint.cgColor, tint.cgColor]
            }
        }
        CATransaction.commit()
    }

    private var rimSweepColors: [CGColor] = []

    private func rebuild() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        edgeLayers.forEach { $0.removeFromSuperlayer() }
        edgeLayers.removeAll()
        rimGradient = nil
        rimPhaseStep = nil
        let width = bounds.width
        let height = bounds.height
        guard width > 0, height > 0, let layer else { CATransaction.commit(); return }
        let reach = 12 + thickness * 146
        if style == "Rim" {
            let rect = bounds.insetBy(dx: 1.5, dy: 1.5)
            let radius: CGFloat = 10
            let notchHalf = min(rect.width * 0.20, notchWidth / 2)
            let notchDepth = min(rect.height * 0.08, physicalNotch.height)
            let shoulder = min(10, notchDepth * 0.25)
            let lowerRadius = min(13, notchDepth / 2)
            let mid = rect.midX
            let path = CGMutablePath()
            path.move(to: CGPoint(x: rect.minX + radius, y: rect.maxY))
            if notchHalf > shoulder + lowerRadius && notchDepth > 0 {
                let left = mid - notchHalf + shoulder
                let right = mid + notchHalf - shoulder
                path.addLine(to: CGPoint(x: mid - notchHalf, y: rect.maxY))
                path.addQuadCurve(to: CGPoint(x: left, y: rect.maxY - shoulder),
                                  control: CGPoint(x: left, y: rect.maxY))
                path.addLine(to: CGPoint(x: left, y: rect.maxY - notchDepth + lowerRadius))
                path.addQuadCurve(to: CGPoint(x: left + lowerRadius, y: rect.maxY - notchDepth),
                                  control: CGPoint(x: left, y: rect.maxY - notchDepth))
                path.addLine(to: CGPoint(x: right - lowerRadius, y: rect.maxY - notchDepth))
                path.addQuadCurve(to: CGPoint(x: right, y: rect.maxY - notchDepth + lowerRadius),
                                  control: CGPoint(x: right, y: rect.maxY - notchDepth))
                path.addLine(to: CGPoint(x: right, y: rect.maxY - shoulder))
                path.addQuadCurve(to: CGPoint(x: mid + notchHalf, y: rect.maxY),
                                  control: CGPoint(x: right, y: rect.maxY))
            }
            path.addArc(tangent1End: CGPoint(x: rect.maxX, y: rect.maxY), tangent2End: CGPoint(x: rect.maxX, y: rect.minY), radius: radius)
            path.addArc(tangent1End: CGPoint(x: rect.maxX, y: rect.minY), tangent2End: CGPoint(x: rect.minX, y: rect.minY), radius: radius)
            path.addArc(tangent1End: CGPoint(x: rect.minX, y: rect.minY), tangent2End: CGPoint(x: rect.minX, y: rect.maxY), radius: radius)
            path.addArc(tangent1End: CGPoint(x: rect.minX, y: rect.maxY), tangent2End: CGPoint(x: rect.maxX, y: rect.maxY), radius: radius)
            path.closeSubpath()
            // Build a feathered alpha mask from nested strokes. Shadow alpha on a
            // shape used as a mask is clipped by the compositor on some displays.
            let outline = CALayer()
            outline.frame = bounds
            let widthScale = 0.72 + thickness * 0.8
            let bands: [(width: CGFloat, opacity: Float)] = [
                (168, 0.014), (136, 0.018), (110, 0.023), (86, 0.031),
                (66, 0.041), (49, 0.055), (35, 0.085), (26, 0.15),
                (18, 0.22), (14, 0.36), (10, 0.74)
            ]
            for band in bands {
                let stroke = CAShapeLayer()
                stroke.frame = bounds
                stroke.path = path
                stroke.fillColor = nil
                stroke.strokeColor = NSColor.white.cgColor
                stroke.lineWidth = band.width * widthScale
                stroke.opacity = band.opacity
                outline.addSublayer(stroke)
            }
            let sweep = CAGradientLayer()
            sweep.type = .conic
            sweep.frame = bounds
            sweep.startPoint = CGPoint(x: 0.5, y: 0.5)
            sweep.endPoint = CGPoint(x: 1, y: 0.5)
            sweep.locations = [0, 0.13, 0.34, 0.65, 1]
            rimSweepColors = [tint.withAlphaComponent(0.14).cgColor, tint.cgColor,
                              companionTint.cgColor, tint.withAlphaComponent(0.05).cgColor,
                              tint.withAlphaComponent(0.14).cgColor]
            sweep.colors = Array(repeating: tint.cgColor, count: 5)
            sweep.mask = outline
            rimGradient = sweep
            layer.addSublayer(sweep)
            edgeLayers.append(sweep)
        } else if style == "Corners" {
            let cornerReach = reach * 3.2
            let centers: [CGPoint] = [.init(x: 0, y: 0), .init(x: width, y: 0),
                                      .init(x: 0, y: height), .init(x: width, y: height)]
            for center in centers {
                let gradient = CAGradientLayer()
                gradient.type = .radial
                gradient.frame = CGRect(x: center.x - cornerReach, y: center.y - cornerReach,
                                        width: cornerReach * 2, height: cornerReach * 2)
                gradient.startPoint = CGPoint(x: 0.5, y: 0.5)
                gradient.endPoint = CGPoint(x: 1, y: 1)
                configure(gradient, color: (center.x == 0) == (center.y == 0) ? tint : companionTint, in: layer)
            }
        } else if style == "Sides" {
            for side in [false, true] {
                let pool = CAGradientLayer()
                pool.type = .radial
                pool.frame = CGRect(x: (side ? width : 0) - reach, y: height * 0.07,
                                    width: reach * 2, height: height * 0.86)
                pool.startPoint = CGPoint(x: 0.5, y: 0.5)
                pool.endPoint = CGPoint(x: 1, y: 1)
                configure(pool, color: side ? companionTint : tint, in: layer)
            }
        } else {
            edge(in: layer, frame: CGRect(x: 0, y: 0, width: reach, height: height), from: CGPoint(x: 0, y: 0.5), to: CGPoint(x: 1, y: 0.5))
            edge(in: layer, frame: CGRect(x: width - reach, y: 0, width: reach, height: height), from: CGPoint(x: 1, y: 0.5), to: CGPoint(x: 0, y: 0.5))
            edge(in: layer, frame: CGRect(x: 0, y: 0, width: width, height: reach), from: CGPoint(x: 0.5, y: 0), to: CGPoint(x: 0.5, y: 1))
            edge(in: layer, frame: CGRect(x: 0, y: height - reach, width: width, height: reach), from: CGPoint(x: 0.5, y: 1), to: CGPoint(x: 0.5, y: 0))
        }
        CATransaction.commit()
    }

    private func edge(in layer: CALayer, frame: CGRect, from: CGPoint, to: CGPoint) {
        let gradient = CAGradientLayer()
        gradient.frame = frame
        gradient.startPoint = from
        gradient.endPoint = to
        configure(gradient, color: frame.height > frame.width ? companionTint : tint, in: layer)
    }

    private var companionTint: NSColor {
        guard let color = tint.usingColorSpace(.sRGB) else { return tint }
        return NSColor(hue: (color.hueComponent + 0.10).truncatingRemainder(dividingBy: 1),
                       saturation: color.saturationComponent, brightness: color.brightnessComponent, alpha: 1)
    }

    private func configure(_ gradient: CAGradientLayer, color: NSColor, in layer: CALayer) {
        gradient.colors = [color.cgColor, color.withAlphaComponent(0.46).cgColor, color.withAlphaComponent(0).cgColor]
        gradient.locations = [0, 0.22, 1]
        layer.addSublayer(gradient)
        edgeLayers.append(gradient)
    }
}
