import AppKit
import SwiftUI

/// Commandes système du lanceur (verrouiller, veille, redémarrer, vider la corbeille…), comme dans Raycast.
/// Redémarrer, éteindre et fermer la session passent par la fenêtre de confirmation de macOS ; vider la
/// corbeille et quitter toutes les apps demandent d'abord confirmation ici.
enum SystemCommands {
    static var items: [LauncherItem] {
        func item(_ id: String, _ title: String, _ symbol: String, _ color: Color, _ keywords: [String],
                  _ run: @escaping () -> Void) -> LauncherItem {
            LauncherItem(id: "sys:" + id, title: title, subtitle: String(localized: "Système"), kind: String(localized: "Système"),
                         icon: .symbol(symbol, color), keywords: keywords, run: run)
        }
        return [
            item("lock", String(localized: "Verrouiller l'écran"), "lock.fill", .gray, ["lock", "verrou", "sécurité", "partir"]) { lockScreen() },
            item("sleep", String(localized: "Mettre en veille"), "moon.zzz.fill", .indigo, ["sleep", "dormir", "veille"]) {
                shell("/usr/bin/pmset", ["sleepnow"])
            },
            item("displaySleep", String(localized: "Éteindre l'écran"), "display", .indigo, ["écran", "moniteur", "display", "noir"]) {
                shell("/usr/bin/pmset", ["displaysleepnow"])
            },
            item("restart", String(localized: "Redémarrer…"), "arrow.clockwise.circle.fill", .orange, ["restart", "reboot", "redémarrage"]) {
                loginWindow("rrst")
            },
            item("shutdown", String(localized: "Éteindre le Mac…"), "power", .red, ["shutdown", "arrêter", "éteindre", "off"]) {
                loginWindow("rsdn")
            },
            item("logout", String(localized: "Fermer la session…"), "rectangle.portrait.and.arrow.right", .orange,
                 ["logout", "déconnexion", "session", "quitter"]) { loginWindow("logo") },
            item("screensaver", String(localized: "Lancer l'économiseur d'écran"), "sparkles.tv.fill", .teal, ["screensaver", "économiseur"]) {
                NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Library/CoreServices/ScreenSaverEngine.app"))
            },
            item("emptyTrash", String(localized: "Vider la corbeille…"), "trash.fill", .red, ["trash", "corbeille", "poubelle", "vider"]) {
                emptyTrash()
            },
            item("eject", String(localized: "Éjecter tous les disques"), "eject.fill", .gray, ["eject", "éjecter", "clé", "usb", "disque"]) {
                ejectAll()
            },
            item("mute", String(localized: "Couper / rétablir le son"), "speaker.slash.fill", .pink, ["mute", "son", "volume", "silence", "muet"]) {
                appleScript("set volume output muted not (output muted of (get volume settings))")
            },
            item("darkMode", String(localized: "Basculer le mode sombre"), "circle.lefthalf.filled", .purple,
                 ["dark", "sombre", "clair", "apparence", "thème", "light"]) {
                appleScript("tell application \"System Events\" to tell appearance preferences to set dark mode to not dark mode")
            },
            item("hiddenFiles", String(localized: "Afficher / masquer les fichiers cachés"), "eye.slash.fill", .blue,
                 ["cachés", "hidden", "finder", "dotfiles"]) { toggleHiddenFiles() },
            item("quitAll", String(localized: "Quitter toutes les apps…"), "xmark.app.fill", .red, ["quit", "quitter", "fermer", "apps"]) {
                quitAllApps()
            },
        ]
    }

    // MARK: Actions

    /// Verrouille tout de suite (comme ⌃⌘Q). Fonction privée de macOS, chargée à la demande.
    private static func lockScreen() {
        if let handle = dlopen("/System/Library/PrivateFrameworks/login.framework/Versions/Current/login", RTLD_LAZY),
           let symbol = dlsym(handle, "SACLockScreenImmediate") {
            typealias Lock = @convention(c) () -> Int32
            _ = unsafeBitCast(symbol, to: Lock.self)()
            return
        }
        shell("/usr/bin/pmset", ["displaysleepnow"])
    }

    /// Demande à macOS sa propre fenêtre de confirmation (redémarrer, éteindre, fermer la session).
    private static func loginWindow(_ code: String) {
        appleScript("tell application \"loginwindow\" to «event aevt\(code)»")
    }

    private static func emptyTrash() {
        guard confirm(String(localized: "Vider la corbeille ?"), String(localized: "Les éléments de la corbeille seront supprimés définitivement."),
                      String(localized: "Vider"))
        else { return }
        appleScript("tell application \"Finder\" to empty trash")
    }

    private static func ejectAll() {
        let keys: [URLResourceKey] = [.volumeIsEjectableKey, .volumeIsRemovableKey, .volumeIsInternalKey]
        let volumes = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: keys, options: [.skipHiddenVolumes]) ?? []
        var ejected = 0, failed: [String] = []
        for url in volumes where url.path.hasPrefix("/Volumes/") {
            let values = try? url.resourceValues(forKeys: Set(keys))
            guard values?.volumeIsEjectable == true || values?.volumeIsRemovable == true || values?.volumeIsInternal == false
            else { continue }
            do { try NSWorkspace.shared.unmountAndEjectDevice(at: url); ejected += 1 }
            catch { failed.append(url.lastPathComponent) }
        }
        let message = failed.isEmpty
            ? (ejected == 0 ? String(localized: "Aucun disque à éjecter.")
               : ejected == 1 ? String(localized: "1 disque éjecté.") : String(localized: "\(ejected) disques éjectés."))
            : String(localized: "Encore utilisé : \(failed.joined(separator: ", ")).")
        Toast.show(icon: "eject.fill", title: String(localized: "Éjecter les disques"), message: message, autoHide: 4)
    }

    private static func toggleHiddenFiles() {
        let shown = UserDefaults(suiteName: "com.apple.finder")?.bool(forKey: "AppleShowAllFiles") ?? false
        shell("/usr/bin/defaults", ["write", "com.apple.finder", "AppleShowAllFiles", "-bool", shown ? "false" : "true"]) {
            shell("/usr/bin/killall", ["Finder"])
        }
        Toast.show(icon: "eye.fill", title: "Finder",
                   message: shown ? String(localized: "Fichiers cachés masqués.") : String(localized: "Fichiers cachés affichés."), autoHide: 3)
    }

    private static func quitAllApps() {
        let me = ProcessInfo.processInfo.processIdentifier
        let apps = NSWorkspace.shared.runningApplications.filter {
            $0.activationPolicy == .regular && $0.processIdentifier != me && $0.bundleIdentifier != "com.apple.finder"
        }
        guard !apps.isEmpty else { return }
        let names = apps.compactMap(\.localizedName).sorted().joined(separator: ", ")
        guard confirm(String(localized: "Quitter toutes les apps ?"),
                      names + "\n\n" + String(localized: "Chaque app peut demander d'enregistrer ses documents."),
                      String(localized: "Tout quitter"))
        else { return }
        apps.forEach { $0.terminate() }
    }

    // MARK: Outils

    private static func confirm(_ title: String, _ text: String, _ button: String) -> Bool {
        AppFront.activate()
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = text
        alert.alertStyle = .warning
        alert.addButton(withTitle: button)
        alert.addButton(withTitle: String(localized: "Annuler"))
        return alert.runModal() == .alertFirstButtonReturn
    }

    private static func appleScript(_ source: String) {
        DispatchQueue.global(qos: .userInitiated).async {
            var error: NSDictionary?
            NSAppleScript(source: source)?.executeAndReturnError(&error)
            if let error, (error[NSAppleScript.errorNumber] as? Int) != -128 {
                let message = error[NSAppleScript.errorMessage] as? String ?? String(localized: "Commande refusée par macOS.")
                DispatchQueue.main.async {
                    Toast.show(icon: "exclamationmark.triangle.fill", title: String(localized: "Commande système"), message: message, autoHide: 6)
                }
            }
        }
    }

    private static func shell(_ path: String, _ arguments: [String], then done: (() -> Void)? = nil) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        process.terminationHandler = { _ in DispatchQueue.main.async { done?() } }
        try? process.run()
    }
}
