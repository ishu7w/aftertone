import AppKit
import Carbon

struct EqualizerSettings: Equatable, Sendable {
    let enabled: Bool
    let bands: [Double]
}

/// Controls Music's own equalizer through its scripting interface. Output never leaves Music.
actor MusicEqualizer {
    private typealias Descriptor = NSAppleEventDescriptor
    private let defaults = UserDefaults.standard
    private let presetName = "Aftertone"
    private let restorePresetKey = "needleEQRestorePreset"
    private let restoreEnabledKey = "needleEQRestoreEnabled"
    private let restorePendingKey = "needleEQRestorePending"

    func apply(_ settings: EqualizerSettings, to process: pid_t?) -> String {
        let pendingRestore = defaults.bool(forKey: restorePendingKey)
        if !settings.enabled && !pendingRestore { return "Uses the equalizer in Music." }
        guard let process else {
            return settings.enabled ? "Open Music to use the equalizer." : "Music’s previous preset will be restored when it opens."
        }
        let address = Descriptor(processIdentifier: process)
        let permission = address.aeDesc.map { AEDeterminePermissionToAutomateTarget($0, code("core"), code("getd"), false) }
        guard permission == noErr else { return "Connect Music in Now Playing to control its equalizer." }

        do {
            if settings.enabled {
                guard settings.bands.count == 5, settings.bands.allSatisfy(\.isFinite) else {
                    return "Choose a valid set of five equalizer levels."
                }
                try applyBands(settings.bands, address: address)
                return "Equalizer active in Music."
            }
            try restore(in: address)
            return "Uses the equalizer in Music."
        } catch {
            let number = (error as NSError).code
            return "Music could not change its equalizer (\(number))."
        }
    }

    private func applyBands(_ bands: [Double], address: Descriptor) throws {
        let currentProperty = property("pEQP")
        let enableProperty = property("pEQ ")
        let currentName = try send("getd", address, property("pnam", in: currentProperty)).stringValue
        if currentName != presetName && !defaults.bool(forKey: restorePendingKey) {
            let wasEnabled = try send("getd", address, enableProperty).booleanValue
            defaults.set(currentName, forKey: restorePresetKey)
            defaults.set(wasEnabled, forKey: restoreEnabledKey)
            defaults.set(true, forKey: restorePendingKey)
        }

        let preset = namedPreset(presetName)
        if (try? send("getd", address, property("pnam", in: preset))) == nil {
            let properties = Descriptor.record()
            properties.setDescriptor(Descriptor(string: presetName), forKeyword: code("pnam"))
            _ = try send("crel", address, nil, parameters: [
                ("kocl", Descriptor(typeCode: code("cEQP"))),
                ("prdt", properties)
            ])
        }
        let bandCodes = ["pEQ1", "pEQ2", "pEQ3", "pEQ4", "pEQ5", "pEQ6", "pEQ7", "pEQ8", "pEQ9", "pEQ0"]
        for (index, propertyCode) in bandCodes.enumerated() {
            let gain = max(-12, min(12, bands[index / 2]))
            try set(property(propertyCode, in: preset), to: Descriptor(double: gain), in: address)
        }
        try set(currentProperty, to: preset, in: address)
        try set(enableProperty, to: Descriptor(boolean: true), in: address)
    }

    private func restore(in address: Descriptor) throws {
        let current = property("pEQP")
        let currentName = try send("getd", address, property("pnam", in: current)).stringValue
        if currentName == presetName || currentName == "Needle Replica" {
            let original = defaults.string(forKey: restorePresetKey)
            if let original {
                // A failed lookup must leave the recovery record available for another attempt.
                _ = try send("getd", address, property("pnam", in: namedPreset(original)))
            }
            let wasEnabled = defaults.bool(forKey: restoreEnabledKey)
            try set(property("pEQ "), to: Descriptor(boolean: wasEnabled), in: address)
            if let original { try set(current, to: namedPreset(original), in: address) }
        }
        defaults.removeObject(forKey: restorePresetKey)
        defaults.removeObject(forKey: restoreEnabledKey)
        defaults.removeObject(forKey: restorePendingKey)
    }

    private func set(_ object: Descriptor, to value: Descriptor, in address: Descriptor) throws {
        _ = try send("setd", address, object, parameters: [("data", value)])
    }

    private func send(_ eventID: String, _ address: Descriptor, _ object: Descriptor?,
                      parameters: [(String, Descriptor)] = []) throws -> Descriptor {
        let message = Descriptor(eventClass: code("core"), eventID: code(eventID), targetDescriptor: address,
                                 returnID: AEReturnID(kAutoGenerateReturnID), transactionID: AETransactionID(kAnyTransactionID))
        if let object { message.setParam(object, forKeyword: code("----")) }
        for (keyword, parameter) in parameters { message.setParam(parameter, forKeyword: code(keyword)) }
        let options = Descriptor.SendOptions(rawValue: UInt(kAEWaitReply | kAEDoNotPromptForUserConsent))
        let reply = try message.sendEvent(options: options, timeout: 1.5)
        if let number = reply.paramDescriptor(forKeyword: code("errn"))?.int32Value, number != 0 {
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(number))
        }
        return reply.paramDescriptor(forKeyword: code("----")) ?? Descriptor.null()
    }

    private func namedPreset(_ name: String) -> Descriptor {
        specifier("cEQP", form: "name", key: Descriptor(string: name), container: Descriptor.null())
    }

    private func property(_ name: String, in container: Descriptor = Descriptor.null()) -> Descriptor {
        specifier("prop", form: "prop", key: Descriptor(typeCode: code(name)), container: container)
    }

    private func specifier(_ desiredClass: String, form: String, key: Descriptor, container: Descriptor) -> Descriptor {
        let record = Descriptor.record()
        record.setDescriptor(Descriptor(typeCode: code(desiredClass)), forKeyword: code("want"))
        record.setDescriptor(Descriptor(enumCode: code(form)), forKeyword: code("form"))
        record.setDescriptor(key, forKeyword: code("seld"))
        record.setDescriptor(container, forKeyword: code("from"))
        return record.coerce(toDescriptorType: code("obj ")) ?? record
    }

    private func code(_ string: String) -> FourCharCode {
        string.utf8.reduce(0) { ($0 << 8) | UInt32($1) }
    }
}
