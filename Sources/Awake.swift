import Foundation

/// Empêche la mise en veille tant que quelqu'un en a besoin : diaporama, mode Démo, enregistrement, outil au travail,
/// ou l'utilisateur lui-même. macOS relâche tout si l'app s'arrête.
enum Awake {
    private static var holders: [String: NSObjectProtocol] = [:]

    static var duringShows: Bool { UserDefaults.standard.object(forKey: "awakeDuringShows") as? Bool ?? true }

    /// `display` : l'écran aussi reste allumé ; sinon seul le Mac continue de travailler.
    static func hold(_ reason: String, display: Bool = true) {
        guard holders[reason] == nil else { return }
        holders[reason] = ProcessInfo.processInfo.beginActivity(options: display ? [.userInitiated, .idleDisplaySleepDisabled] : .userInitiated, reason: "Leurenn : " + reason)
    }

    static func release(_ reason: String) {
        guard let holder = holders.removeValue(forKey: reason) else { return }
        ProcessInfo.processInfo.endActivity(holder)
    }

    /// Pendant une présentation, sauf si le réglage est coupé.
    static func show(_ reason: String, _ on: Bool) {
        if on { if duringShows { hold(reason) } } else { release(reason) }
    }

    /// Commande du lanceur : jusqu'à nouvel ordre.
    static var isForced: Bool { holders["user"] != nil }

    static func toggle() {
        if isForced { release("user") } else { hold("user") }
        Toast.show(icon: isForced ? "cup.and.saucer.fill" : "moon.zzz", title: isForced ? String(localized: "Le Mac reste éveillé") : String(localized: "Mise en veille rétablie"),
                   message: isForced ? String(localized: "Jusqu'à ce que vous relanciez la commande, ou quittiez Leurenn.") : String(localized: "Votre Mac se remet en veille comme d'habitude."), autoHide: 4)
    }
}
