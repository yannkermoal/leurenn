import AppKit
import Carbon

/// Raccourcis clavier globaux (fonctionnent depuis n'importe quelle app, sans autorisation).
final class HotKeyCenter {
    static let shared = HotKeyCenter()

    private var pressHandlers: [UInt32: () -> Void] = [:]
    private var releaseHandlers: [UInt32: () -> Void] = [:]
    private var refs: [UInt32: EventHotKeyRef] = [:]
    private var nextID: UInt32 = 1
    private var installed = false
    /// Dernier raccourci global déclenché : un ⌥ relâché juste après n'est pas un appui sur ⌥ seule.
    private(set) var lastFired = Date.distantPast

    /// Modificateurs utilisés par les raccourcis de l'app : ⌃⌥
    static let modifiers = UInt32(controlKey | optionKey)

    func register(keyCode: Int, handler: @escaping () -> Void) {
        register(keyCode: keyCode, modifiers: Self.modifiers, onPress: handler)
    }

    /// Enregistre un raccourci ; renvoie son identifiant, ou nil s'il est déjà pris par une autre app.
    @discardableResult
    func register(keyCode: Int, modifiers: UInt32, onPress: @escaping () -> Void,
                  onRelease: (() -> Void)? = nil) -> UInt32? {
        installHandlerIfNeeded()
        let id = nextID
        nextID += 1
        var ref: EventHotKeyRef?
        let hotKeyID = EventHotKeyID(signature: OSType(0x5052_5354), id: id) // "PRST"
        let status = RegisterEventHotKey(UInt32(keyCode), modifiers, hotKeyID, GetApplicationEventTarget(), 0, &ref)
        guard status == noErr, let ref else { return nil }
        refs[id] = ref
        pressHandlers[id] = onPress
        releaseHandlers[id] = onRelease
        return id
    }

    func unregister(_ id: UInt32?) {
        guard let id, let ref = refs.removeValue(forKey: id) else { return }
        UnregisterEventHotKey(ref)
        pressHandlers[id] = nil
        releaseHandlers[id] = nil
    }

    fileprivate func fire(_ id: UInt32, pressed: Bool) {
        if pressed { lastFired = Date() }
        (pressed ? pressHandlers[id] : releaseHandlers[id])?()
    }

    private func installHandlerIfNeeded() {
        guard !installed else { return }
        installed = true
        var specs = [
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed)),
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyReleased)),
        ]
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
            var hotKeyID = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                              nil, MemoryLayout<EventHotKeyID>.size, nil, &hotKeyID)
            let id = hotKeyID.id
            let pressed = GetEventKind(event) == UInt32(kEventHotKeyPressed)
            DispatchQueue.main.async { HotKeyCenter.shared.fire(id, pressed: pressed) }
            return noErr
        }, 2, &specs, nil, nil)
    }
}
