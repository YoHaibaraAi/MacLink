import AppKit
import Carbon

// The ordinary input tap is torn down during recovery. Subscribe only to the
// emergency combinations, never to other keystrokes (including secure input).
struct RecoveryShortcut: Equatable {
    let key: Int64
    let modifiers: CGEventFlags
    static let standard = Self(key: 53, modifiers: [.maskControl, .maskAlternate])

    var carbonModifiers: UInt32 {
        var mask: UInt32 = 0
        if modifiers.contains(.maskControl) { mask |= UInt32(controlKey) }
        if modifiers.contains(.maskAlternate) { mask |= UInt32(optionKey) }
        if modifiers.contains(.maskShift) { mask |= UInt32(shiftKey) }
        if modifiers.contains(.maskCommand) { mask |= UInt32(cmdKey) }
        return mask
    }
}

protocol RecoveryShortcuts: AnyObject {
    func start(_ shortcuts: [RecoveryShortcut], onPress: @escaping () -> Void) -> Bool
    func stop()
}

final class SystemRecoveryShortcuts: RecoveryShortcuts {
    private static let signature: OSType = 0x4D4C5253 // MLRS
    private var nextID: UInt32 = 0
    private var handler: EventHandlerRef?
    private var entries: [UInt32: EventHotKeyRef] = [:]
    private var onPress: (() -> Void)?

    func start(_ shortcuts: [RecoveryShortcut], onPress: @escaping () -> Void) -> Bool {
        stop()
        let target = GetApplicationEventTarget()
        var type = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let result = InstallEventHandler(target, { _, event, context in
            guard let event = event, let context = context else { return OSStatus(eventNotHandledErr) }
            var id = EventHotKeyID()
            guard GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                    nil, MemoryLayout<EventHotKeyID>.size, nil, &id) == noErr,
                  id.signature == SystemRecoveryShortcuts.signature else { return OSStatus(eventNotHandledErr) }
            let owner = Unmanaged<SystemRecoveryShortcuts>.fromOpaque(context).takeUnretainedValue()
            guard owner.entries[id.id] != nil else { return OSStatus(eventNotHandledErr) }
            owner.onPress?()
            return noErr
        }, 1, &type, Unmanaged.passUnretained(self).toOpaque(), &handler)
        guard result == noErr else { return false }
        self.onPress = onPress
        for shortcut in shortcuts {
            nextID &+= 1
            let id = EventHotKeyID(signature: Self.signature, id: nextID)
            var ref: EventHotKeyRef?
            guard (0..<128).contains(shortcut.key), shortcut.carbonModifiers != 0,
                  RegisterEventHotKey(UInt32(shortcut.key), shortcut.carbonModifiers, id, target,
                                      OptionBits(kEventHotKeyExclusive), &ref) == noErr, let ref = ref else {
                stop()
                return false
            }
            entries[id.id] = ref
        }
        return true
    }

    func stop() {
        onPress = nil
        for ref in entries.values { UnregisterEventHotKey(ref) }
        entries.removeAll()
        if let handler = handler { RemoveEventHandler(handler) }
        handler = nil
    }
    deinit { stop() }
}
