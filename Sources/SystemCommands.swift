import AppKit
import SwiftUI

/// Commandes système du lanceur (verrouiller, veille, redémarrer, vider la corbeille…), comme dans Raycast.
/// Redémarrer, éteindre et fermer la session passent par la fenêtre de confirmation de macOS ; vider la
/// corbeille et quitter toutes les apps demandent d'abord confirmation ici.
enum SystemCommands {
    static var items: [LauncherItem] {
        func item(_ id: String, _ title: String, _ symbol: String, _ color: Color, _ keywords: [String],
                  _ run: @escaping () -> Void) -> LauncherItem {
            LauncherItem(id: "sys:" + id, title: title, subtitle: "Système", kind: "Système",
                         icon: .symbol(symbol, color), keywords: keywords, run: run)
        }
        return [
            item("lock", "Verrouiller l'écran", "lock.fill", .gray, ["lock", "verrou", "sécurité", "partir"]) { lockScreen() },
            item("sleep", "Mettre en veille", "moon.zzz.fill", .indigo, ["sleep", "dormir", "veille"]) {
                shell("/usr/bin/pmset", ["sleepnow"])
            },
            item("displaySleep", "Éteindre l'écran", "display", .indigo, ["écran", "moniteur", "display", "noir"]) {
                shell("/usr/bin/pmset", ["displaysleepnow"])
            },
            item("restart", "Redémarrer…", "arrow.clockwise.circle.fill", .orange, ["restart", "reboot", "redémarrage"]) {
                loginWindow("rrst")
            },
            item("shutdown", "Éteindre le Mac…", "power", .red, ["shutdown", "arrêter", "éteindre", "off"]) {
                loginWindow("rsdn")
            },
            item("logout", "Fermer la session…", "rectangle.portrait.and.arrow.right", .orange,
                 ["logout", "déconnexion", "session", "quitter"]) { loginWindow("logo") },
            item("screensaver", "Lancer l'économiseur d'écran", "sparkles.tv.fill", .teal, ["screensaver", "économiseur"]) {
                NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Library/CoreServices/ScreenSaverEngine.app"))
            },
            item("emptyTrash", "Vider la corbeille…", "trash.fill", .red, ["trash", "corbeille", "poubelle", "vider"]) {
                emptyTrash()
            },
            item("eject", "Éjecter tous les disques", "eject.fill", .gray, ["eject", "éjecter", "clé", "usb", "disque"]) {
                ejectAll()
            },
            item("mute", "Couper / rétablir le son", "speaker.slash.fill", .pink, ["mute", "son", "volume", "silence", "muet"]) {
                appleScript("set volume output muted not (output muted of (get volume settings))")
            },
            item("darkMode", "Basculer le mode sombre", "circle.lefthalf.filled", .purple,
                 ["dark", "sombre", "clair", "apparence", "thème", "light"]) {
                appleScript("tell application \"System Events\" to tell appearance preferences to set dark mode to not dark mode")
            },
            item("hiddenFiles", "Afficher / masquer les fichiers cachés", "eye.slash.fill", .blue,
                 ["cachés", "hidden", "finder", "dotfiles"]) { toggleHiddenFiles() },
            item("quitAll", "Quitter toutes les apps…", "xmark.app.fill", .red, ["quit", "quitter", "fermer", "apps"]) {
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
        guard confirm("Vider la corbeille ?", "Les éléments de la corbeille seront supprimés définitivement.", "Vider")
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
            ? (ejected == 0 ? "Aucun disque à éjecter." : "\(ejected) disque\(ejected > 1 ? "s" : "") éjecté\(ejected > 1 ? "s" : "").")
            : "Encore utilisé : " + failed.joined(separator: ", ") + "."
        Toast.show(icon: "eject.fill", title: "Éjecter les disques", message: message, autoHide: 4)
    }

    private static func toggleHiddenFiles() {
        let shown = UserDefaults(suiteName: "com.apple.finder")?.bool(forKey: "AppleShowAllFiles") ?? false
        shell("/usr/bin/defaults", ["write", "com.apple.finder", "AppleShowAllFiles", "-bool", shown ? "false" : "true"]) {
            shell("/usr/bin/killall", ["Finder"])
        }
        Toast.show(icon: "eye.fill", title: "Finder",
                   message: shown ? "Fichiers cachés masqués." : "Fichiers cachés affichés.", autoHide: 3)
    }

    private static func quitAllApps() {
        let me = ProcessInfo.processInfo.processIdentifier
        let apps = NSWorkspace.shared.runningApplications.filter {
            $0.activationPolicy == .regular && $0.processIdentifier != me && $0.bundleIdentifier != "com.apple.finder"
        }
        guard !apps.isEmpty else { return }
        let names = apps.compactMap(\.localizedName).sorted().joined(separator: ", ")
        guard confirm("Quitter toutes les apps ?", names + "\n\nChaque app peut demander d'enregistrer ses documents.", "Tout quitter")
        else { return }
        apps.forEach { $0.terminate() }
    }

    // MARK: Outils

    private static func confirm(_ title: String, _ text: String, _ button: String) -> Bool {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = text
        alert.alertStyle = .warning
        alert.addButton(withTitle: button)
        alert.addButton(withTitle: "Annuler")
        return alert.runModal() == .alertFirstButtonReturn
    }

    private static func appleScript(_ source: String) {
        DispatchQueue.global(qos: .userInitiated).async {
            var error: NSDictionary?
            NSAppleScript(source: source)?.executeAndReturnError(&error)
            if let error, (error[NSAppleScript.errorNumber] as? Int) != -128 {
                let message = error[NSAppleScript.errorMessage] as? String ?? "Commande refusée par macOS."
                DispatchQueue.main.async {
                    Toast.show(icon: "exclamationmark.triangle.fill", title: "Commande système", message: message, autoHide: 6)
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
