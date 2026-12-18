import AppKit

/// Ce que l'on sait de la fenêtre au premier plan : titre, domaine (navigateurs) et site.
struct WindowContext {
    var title: String?
    var domain: String?
    var url: String?
    var site: String?

    static func read(_ app: NSRunningApplication, bundleID: String) -> WindowContext {
        let settings = Settings.shared
        // Gestionnaires de mots de passe et apps ignorées : jamais de titre.
        let privateApp = settings.excludedApps.contains(bundleID)
        let rawTitle = privateApp ? nil : windowTitle(of: app)
        let isBrowser = ActivityCategory.guess(bundleID: bundleID) == .browsing
        var domain: String?, page: String?
        if isBrowser, !privateApp, let url = BrowserURLReader.shared.url(for: app, bundleID: bundleID) {
            domain = Self.domain(of: url)
            page = Self.page(of: url)
        }
        let site = isBrowser ? ActivityCategory.siteName(domain: domain, title: rawTitle) : nil
        let title = settings.recordTitles ? rawTitle.map { String($0.prefix(160)) } : nil
        return WindowContext(title: title, domain: settings.recordTitles ? domain : nil,
                             url: settings.recordTitles ? page : nil,
                             site: settings.recordTitles ? site : site.flatMap { s in
                                 ActivityCategory.siteRules.contains { $0.name == s } ? s : nil })
    }

    static func domain(of url: String) -> String? {
        guard let host = URL(string: url)?.host?.lowercased(), !host.isEmpty else { return nil }
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }

    /// Domaine et chemin, sans paramètres ni ancre (ils peuvent contenir des jetons).
    static func page(of url: String) -> String? {
        guard let components = URLComponents(string: url), let domain = domain(of: url) else { return nil }
        let path = components.path == "/" ? "" : components.path
        return String((domain + path).prefix(200))
    }

    /// Titre de la fenêtre principale de l'app (autorisation « Enregistrement de l'écran »).
    private static func windowTitle(of app: NSRunningApplication) -> String? {
        guard CGPreflightScreenCaptureAccess(),
              let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
                as? [[String: Any]] else { return nil }
        let pid = app.processIdentifier
        guard let window = list.first(where: {
            ($0[kCGWindowOwnerPID as String] as? pid_t) == pid && ($0[kCGWindowLayer as String] as? Int) == 0
                && !((($0[kCGWindowName as String] as? String) ?? "").isEmpty)
        }), let title = window[kCGWindowName as String] as? String else { return nil }
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}

/// Adresse de l'onglet actif des navigateurs (Safari, Chrome, Arc, Brave, Edge…), via AppleScript.
/// La lecture se fait en arrière-plan : la première fois, macOS demande l'autorisation « Automatisation ».
final class BrowserURLReader {
    static let shared = BrowserURLReader()

    private let queue = DispatchQueue(label: "TouchPresent.browserURL")
    private let lock = NSLock()
    private var cache: [pid_t: (url: String?, date: Date)] = [:]
    private var running: Set<pid_t> = []
    private var refusedUntil: [String: Date] = [:]

    private static let safari = ["com.apple.safari", "com.apple.safaritechnologypreview"]
    private static let chromium = ["com.google.chrome", "com.brave.browser", "com.microsoft.edgemac", "com.vivaldi",
                                   "company.thebrowser", "org.chromium", "com.operasoftware"]

    /// Dernière adresse lue pour cette app (moins de 8 s), et relance une lecture.
    func url(for app: NSRunningApplication, bundleID: String) -> String? {
        let pid = app.processIdentifier
        refresh(pid: pid, bundleID: bundleID)
        lock.lock()
        defer { lock.unlock() }
        guard let entry = cache[pid], Date().timeIntervalSince(entry.date) < 8 else { return nil }
        return entry.url
    }

    private func script(for bundleID: String) -> String? {
        let id = bundleID.lowercased()
        if Self.safari.contains(id) {
            return "tell application id \"\(bundleID)\" to return URL of current tab of front window"
        }
        if Self.chromium.contains(where: { id.hasPrefix($0) }) {
            // Fenêtres de navigation privée : rien n'est lu.
            return """
            tell application id "\(bundleID)"
                set m to "normal"
                try
                    set m to mode of front window
                end try
                if m is "incognito" then return ""
                return URL of active tab of front window
            end tell
            """
        }
        return nil
    }

    private func refresh(pid: pid_t, bundleID: String) {
        guard let source = script(for: bundleID) else { return }
        lock.lock()
        let busy = running.contains(pid) || (refusedUntil[bundleID] ?? .distantPast) > Date()
        if !busy { running.insert(pid) }
        lock.unlock()
        guard !busy else { return }

        queue.async { [weak self] in
            var error: NSDictionary?
            let result = NSAppleScript(source: "with timeout of 2 seconds\n\(source)\nend timeout")?
                .executeAndReturnError(&error)
            let url = result?.stringValue.flatMap { $0.isEmpty ? nil : $0 }
            guard let self else { return }
            self.lock.lock()
            self.running.remove(pid)
            if let code = error?[NSAppleScript.errorNumber] as? Int, code == -1743 {
                // Autorisation refusée : on ne redemande pas avant une heure.
                self.refusedUntil[bundleID] = Date().addingTimeInterval(3600)
            }
            self.cache[pid] = (url, Date())
            self.lock.unlock()
        }
    }
}
