import AppKit

/// Une touche (ou combinaison) prête à être affichée.
struct KeyStroke {
    let display: String
    /// Texte tapé normalement (s'ajoute à la bulle en cours).
    let isText: Bool
    /// Contient ⌘, ⌃ ou ⌥.
    let hasModifiers: Bool
}

/// Touches envoyées par Touch Present lui-même (⌘V de la dictée, effacements des raccourcis de texte,
/// flèches de la télécommande) : marquées pour ne jamais s'afficher à l'écran comme une frappe.
enum SyntheticKey {
    static let marker: Int64 = 0x5450_4B45_5953  // « TPKEYS »

    static func post(_ code: CGKeyCode, flags: CGEventFlags = []) {
        let source = CGEventSource(stateID: .combinedSessionState)
        for down in [true, false] {
            guard let event = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: down) else { continue }
            event.flags = flags
            event.setIntegerValueField(.eventSourceUserData, value: marker)
            event.post(tap: .cghidEventTap)
        }
    }

    static func isOurs(_ event: CGEvent) -> Bool {
        event.getIntegerValueField(.eventSourceUserData) == marker
    }
}

enum KeyFormatter {
    static let special: [UInt16: String] = [
        36: "↩", 76: "⌤", 48: "⇥", 49: "␣", 51: "⌫", 117: "⌦", 53: "⎋",
        123: "←", 124: "→", 125: "↓", 126: "↑",
        115: "↖", 119: "↘", 116: "⇞", 121: "⇟", 57: "⇪",
        122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6",
        98: "F7", 100: "F8", 101: "F9", 109: "F10", 103: "F11", 111: "F12",
        105: "F13", 107: "F14", 113: "F15",
    ]

    static func format(_ event: NSEvent) -> KeyStroke? {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let hasModifiers = flags.contains(.command) || flags.contains(.control) || flags.contains(.option)

        var mods = ""
        if flags.contains(.control) { mods += "⌃" }
        if flags.contains(.option) { mods += "⌥" }
        if flags.contains(.shift) { mods += "⇧" }
        if flags.contains(.command) { mods += "⌘" }

        if let name = special[event.keyCode] {
            if hasModifiers || (flags.contains(.shift) && name != "␣") {
                return KeyStroke(display: mods + name, isText: false, hasModifiers: hasModifiers)
            }
            return KeyStroke(display: name == "␣" ? " " : name, isText: true, hasModifiers: false)
        }

        if hasModifiers {
            var key = clean(event.charactersIgnoringModifiers ?? "").uppercased()
            if key.isEmpty { key = "?" }
            return KeyStroke(display: mods + key, isText: false, hasModifiers: true)
        }

        let typed = clean(event.characters ?? "")
        guard !typed.isEmpty else { return nil } // touche morte (^, ¨ …)
        return KeyStroke(display: typed, isText: true, hasModifiers: false)
    }

    /// Retire les caractères de contrôle et les touches de fonction privées.
    private static func clean(_ s: String) -> String {
        String(String.UnicodeScalarView(s.unicodeScalars.filter { scalar in
            let v = scalar.value
            return v >= 0x20 && v != 0x7F && !(0xF700...0xF8FF).contains(v)
        }))
    }
}

/// Écoute le clavier de tout le Mac (lecture seule) grâce à un « event tap ».
/// Nécessite l'autorisation « Surveillance de l'entrée ».
final class KeyMonitor {
    var onKey: ((KeyStroke) -> Void)?
    /// Touche brute (raccourcis de texte).
    var onEvent: ((NSEvent) -> Void)?
    /// Combinaisons à ne pas afficher (le raccourci de la dictée, par exemple).
    var ignore: ((NSEvent) -> Bool)?
    var onStateChange: (() -> Void)?

    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var retryTimer: Timer?

    var isRunning: Bool { tap != nil }

    func start() {
        guard tap == nil else { return }
        if tryCreateTap() { return }
        // Pas encore autorisé : on réessaie régulièrement, sans relancer l'app.
        guard retryTimer == nil else { return }
        retryTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] timer in
            guard let self else { timer.invalidate(); return }
            if self.tryCreateTap() {
                timer.invalidate()
                self.retryTimer = nil
                self.onStateChange?()
            }
        }
    }

    func stop() {
        retryTimer?.invalidate()
        retryTimer = nil
        if let tap { CGEvent.tapEnable(tap: tap, enable: false) }
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        tap = nil
        source = nil
    }

    private func tryCreateTap() -> Bool {
        let mask = CGEventMask(1 << CGEventType.keyDown.rawValue)
        let callback: CGEventTapCallBack = { _, type, event, refcon in
            if let refcon {
                Unmanaged<KeyMonitor>.fromOpaque(refcon).takeUnretainedValue().handle(type: type, event: event)
            }
            return Unmanaged.passUnretained(event)
        }
        guard let newTap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .listenOnly,
            eventsOfInterest: mask,
            callback: callback,
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        ) else { return false }

        let src = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, newTap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), src, .commonModes)
        CGEvent.tapEnable(tap: newTap, enable: true)
        tap = newTap
        source = src
        return true
    }

    private func handle(type: CGEventType, event: CGEvent) {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return
        }
        guard type == .keyDown, !SyntheticKey.isOurs(event), let nsEvent = NSEvent(cgEvent: event) else { return }
        onEvent?(nsEvent)
        guard let onKey, let stroke = Self.stroke(for: event, ignore: ignore) else { return }
        onKey(stroke)
    }

    /// Ce que le bandeau affiche pour cette frappe, ou rien : touches envoyées par l'app, raccourci de la dictée,
    /// répétition automatique d'une combinaison maintenue (elle prolonge le texte, mais ne compte pas comme un nouvel appui).
    static func stroke(for event: CGEvent, ignore: ((NSEvent) -> Bool)? = nil) -> KeyStroke? {
        guard !SyntheticKey.isOurs(event), let nsEvent = NSEvent(cgEvent: event),
              ignore?(nsEvent) != true, let stroke = KeyFormatter.format(nsEvent) else { return nil }
        if !stroke.isText, event.getIntegerValueField(.keyboardEventAutorepeat) != 0 { return nil }
        return stroke
    }
}
