import Carbon
import Combine

// Register only the three requested combinations. No keyboard event monitor is needed.
@MainActor
final class PlaybackShortcuts: ObservableObject {
    @Published private(set) var message = ""
    private var keys: [EventHotKeyRef] = []
    private var handler: EventHandlerRef?
    private weak var media: MediaModel?

    func configure(enabled: Bool, media: MediaModel) {
        stop()
        self.media = media
        message = ""
        guard enabled else { return }
        var type = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let result = InstallEventHandler(GetApplicationEventTarget(), { _, event, context in
            guard let context, let event else { return OSStatus(eventNotHandledErr) }
            var id = EventHotKeyID()
            let status = GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                           nil, MemoryLayout<EventHotKeyID>.size, nil, &id)
            guard status == noErr, id.signature == 0x41544E45 else { return OSStatus(eventNotHandledErr) }
            let shortcuts = Unmanaged<PlaybackShortcuts>.fromOpaque(context).takeUnretainedValue()
            let action = id.id
            MainActor.assumeIsolated { shortcuts.perform(action) }
            return noErr
        }, 1, &type, Unmanaged.passUnretained(self).toOpaque(), &handler)
        guard result == noErr else { message = "Couldn’t register shortcuts."; return }
        for (index, code) in [kVK_LeftArrow, kVK_Space, kVK_RightArrow].enumerated() {
            var key: EventHotKeyRef?
            let id = EventHotKeyID(signature: 0x41544E45, id: UInt32(index + 1))
            let status = RegisterEventHotKey(UInt32(code), UInt32(cmdKey | optionKey | controlKey), id,
                                             GetApplicationEventTarget(), 0, &key)
            guard status == noErr, let key else {
                stop()
                message = "Shortcut unavailable. Resolve any conflicts, then turn shortcuts off and on."
                return
            }
            keys.append(key)
        }
    }

    private func perform(_ action: UInt32) {
        switch action {
        case 1: media?.previous()
        case 2: media?.togglePlayback()
        case 3: media?.next()
        default: break
        }
    }

    func stop() {
        keys.forEach { UnregisterEventHotKey($0) }
        keys.removeAll()
        if let handler { RemoveEventHandler(handler); self.handler = nil }
    }
}
