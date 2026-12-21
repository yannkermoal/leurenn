import AppKit

/// Installation en un geste : lancée depuis l'image disque, les Téléchargements ou le Bureau,
/// l'app propose de se ranger elle-même dans Applications, remplace l'ancienne version
/// s'il y en a une, se relance depuis là et éjecte l'image disque.
enum AppMover {
    /// Dossier de destination (modifiable pour les tests).
    static var destinationFolder = URL(fileURLWithPath: "/Applications", isDirectory: true)
    private static let declinedKey = "moveToApplicationsDeclined"

    /// Emplacements « provisoires » : image disque, Téléchargements, Bureau, ou copie isolée par macOS
    /// (une app téléchargée lancée sans être déplacée tourne depuis un dossier « AppTranslocation »).
    static func isProvisional(_ path: String) -> Bool {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return path.hasPrefix("/Volumes/")
            || path.contains("/AppTranslocation/")
            || path.hasPrefix(home + "/Downloads/")
            || path.hasPrefix(home + "/Desktop/")
    }

    /// À appeler en tout premier au lancement. Renvoie `true` si l'app va se relancer depuis Applications :
    /// le lancement en cours s'arrête là.
    @discardableResult
    static func offerIfNeeded() -> Bool {
        let source = Bundle.main.bundleURL
        guard isProvisional(source.path),
              !UserDefaults.standard.bool(forKey: declinedKey) else { return false }

        AppFront.activate()
        let alert = NSAlert()
        alert.messageText = String(localized: "Ranger Touch Present dans Applications ?")
        alert.informativeText = String(localized: "Depuis le dossier Applications, macOS garde ses autorisations et les mises à jour s'installent toutes seules. Une version déjà installée sera remplacée ; vos post-it, notes et réglages sont conservés.")
        alert.icon = NSApp.applicationIconImage
        alert.addButton(withTitle: String(localized: "Ranger dans Applications"))
        alert.addButton(withTitle: String(localized: "Pas maintenant"))
        guard alert.runModal() == .alertFirstButtonReturn else {
            UserDefaults.standard.set(true, forKey: declinedKey)
            return false
        }

        do {
            quitOtherCopies()
            let installed = try install(from: source)
            relaunch(installed, ejecting: source.path.hasPrefix("/Volumes/") ? volume(of: source) : nil)
            return true
        } catch {
            let failure = NSAlert()
            failure.messageText = String(localized: "Impossible de ranger l'app automatiquement")
            failure.informativeText = String(localized: "Glissez Touch Present dans le dossier Applications depuis le Finder, puis ouvrez-la depuis là. (\(error.localizedDescription))")
            failure.runModal()
            return false
        }
    }

    /// Copie l'app dans le dossier de destination ; une version déjà là est remplacée d'un coup
    /// (jamais d'app à moitié copiée). Renvoie l'adresse de l'app installée.
    static func install(from source: URL) throws -> URL {
        let fm = FileManager.default
        let destination = destinationFolder.appendingPathComponent(source.lastPathComponent)
        // Copie à côté de la destination (même disque), puis échange.
        let staging = destinationFolder.appendingPathComponent(".\(source.lastPathComponent).\(UUID().uuidString)")
        try fm.copyItem(at: source, to: staging)
        // App notariée par Apple : la marque « téléchargée d'internet » n'a plus d'utilité une fois rangée.
        let xattr = Process()
        xattr.executableURL = URL(fileURLWithPath: "/usr/bin/xattr")
        xattr.arguments = ["-dr", "com.apple.quarantine", staging.path]
        try? xattr.run()
        xattr.waitUntilExit()
        do {
            if fm.fileExists(atPath: destination.path) {
                _ = try fm.replaceItemAt(destination, withItemAt: staging, backupItemName: nil, options: [])
            } else {
                try fm.moveItem(at: staging, to: destination)
            }
        } catch {
            try? fm.removeItem(at: staging)
            throw error
        }
        return destination
    }

    /// Une ancienne version encore ouverte est fermée avant d'être remplacée.
    private static func quitOtherCopies() {
        let me = ProcessInfo.processInfo.processIdentifier
        let others = NSRunningApplication.runningApplications(withBundleIdentifier: Bundle.main.bundleIdentifier ?? "")
            .filter { $0.processIdentifier != me }
        others.forEach { $0.terminate() }
        let deadline = Date().addingTimeInterval(5)
        while others.contains(where: { !$0.isTerminated }) && Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        }
    }

    /// Le volume de l'image disque d'où l'app a été lancée (« /Volumes/Touch Present »).
    private static func volume(of url: URL) -> String? {
        let parts = url.pathComponents
        return parts.count >= 3 && parts[1] == "Volumes" ? "/Volumes/" + parts[2] : nil
    }

    /// Quitte, rouvre l'app rangée, puis éjecte l'image disque.
    private static func relaunch(_ app: URL, ejecting volume: String?) {
        let pid = ProcessInfo.processInfo.processIdentifier
        var script = "while kill -0 \(pid) 2>/dev/null; do sleep 0.2; done; open \"\(app.path)\""
        if let volume { script += "; sleep 1; /usr/bin/hdiutil detach \"\(volume)\" -quiet" }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", script]
        try? process.run()
        NSApp.terminate(nil)
    }
}
