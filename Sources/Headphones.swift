import CoreAudio
import Foundation

// Decides whether sound goes to headphones. The name alone misses many: a Sony pair is just "WH-1000XM5".
enum Headphones {
    private static let names = ["airpods", "headphone", "headset", "earbud", "earphone", "earpod", "buds", "wh-", "wf-", "wi-",
                                "quietcomfort", "bose qc", "momentum", "beats studio", "beats solo", "beats fit", "powerbeats", "arctis"]
    private static let speakers = ["speaker", "soundbar", "sound bar", "homepod", "boombox", "soundlink", "soundcore motion", "beats pill",
                                   "srs-", "jbl flip", "jbl charge", "jbl go", "jbl xtreme", "echo", "sonos", "megaboom", "wonderboom", "stanmore",
                                   "acton", "emberton", "car", "receiver", "display", "projector", "wi-fi"]

    // The headphone jack, as the output's data source reports it: 'hdpn'.
    static let port: UInt32 = 0x6864706E
    private static let terminals: Set<UInt32> = [UInt32(kAudioStreamTerminalTypeHeadphones), 0x0302, 0x0402, 0x0403, 0x0404]
    private static let speakerTerminals: Set<UInt32> = [UInt32(kAudioStreamTerminalTypeSpeaker), 0x0301, 0x0303, 0x0304, 0x0305, 0x0306]

    static func matches(name: String, source: UInt32?, terminal: UInt32?, wireless: Bool) -> Bool {
        if source == port || terminal.map(terminals.contains) == true { return true }
        let name = name.lowercased()
        let words = Set(name.split { !$0.isLetter && !$0.isNumber }.map(String.init))
        // Short names must stand alone, so a "Carbon" headset is not a car.
        if speakers.contains(where: { $0.count < 5 ? words.contains($0) : name.contains($0) }) { return false }
        if names.contains(where: name.contains) { return true }
        // Most Bluetooth outputs without another name are worn on the head.
        return wireless && terminal.map(speakerTerminals.contains) != true
    }

    static func icon(_ name: String) -> String {
        // The whole model name counts, because "Max’s AirPods" belong to Max.
        let models = [("airpods max", "airpodsmax"), ("airpods pro", "airpodspro"), ("airpods", "airpods.gen3")]
        return models.first { name.localizedCaseInsensitiveContains($0.0) }?.1 ?? "headphones"
    }

    // A small picture of any output, headphones or not.
    static func icon(of device: AudioObjectID, name: String) -> String {
        if matches(device, name: name) { return icon(name) }
        return icon(transport: read(device, kAudioDevicePropertyTransportType, kAudioObjectPropertyScopeGlobal), name: name)
    }

    static func icon(transport: UInt32?, name: String) -> String {
        switch transport {
        case kAudioDeviceTransportTypeBuiltIn:
            // The rest of the name is in the language of the Mac.
            let macs = [("iMac", "desktopcomputer"), ("Mac mini", "macmini.fill"), ("Mac Studio", "macstudio.fill"), ("Mac Pro", "macpro.gen3.fill")]
            return macs.first { name.contains($0.0) }?.1 ?? "laptopcomputer"
        case kAudioDeviceTransportTypeHDMI, kAudioDeviceTransportTypeDisplayPort: return "display"
        case kAudioDeviceTransportTypeAirPlay: return "airplayaudio"
        case kAudioDeviceTransportTypeAggregate, kAudioDeviceTransportTypeAutoAggregate: return "hifispeaker.2.fill"
        case kAudioDeviceTransportTypeVirtual: return "waveform"
        // Displays with speakers often connect as a USB device.
        default: return name.localizedCaseInsensitiveContains("display") ? "display" : "hifispeaker.fill"
        }
    }

    private static func read(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope) -> UInt32? {
        var address = AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        return AudioObjectGetPropertyData(object, &address, 0, nil, &size, &value) == noErr && size == 4 ? value : nil
    }

    static func matches(_ device: AudioObjectID, name: String) -> Bool {
        let transport = read(device, kAudioDevicePropertyTransportType, kAudioObjectPropertyScopeGlobal)
        // The first output stream says what kind of device it ends in.
        let stream = read(device, kAudioDevicePropertyStreams, kAudioDevicePropertyScopeOutput)
        return matches(name: name, source: read(device, kAudioDevicePropertyDataSource, kAudioDevicePropertyScopeOutput),
                       terminal: stream.flatMap { read($0, kAudioStreamPropertyTerminalType, kAudioObjectPropertyScopeGlobal) },
                       wireless: transport == kAudioDeviceTransportTypeBluetooth || transport == kAudioDeviceTransportTypeBluetoothLE)
    }
}
