import AppKit
import SwiftUI
import UserNotifications

extension Notification.Name {
    static let updateStateChanged = Notification.Name("TouchPresent.updateStateChanged")
}

/// Une version publiée sur GitHub.
struct AppRelease: Equatable {
    let version: String
    let title: String
    let notes: String
    let zipURL: URL?
    let pageURL: URL?
}

/// Mises à jour automatiques : vérifie les versions publiées sur GitHub (une fois par jour),
/// montre la note de version, puis télécharge, installe et relance l'app.
final class Updater: ObservableObject {
    static let shared = Updater()
    static let repo = "yannkermoal/leurenn"
    static let repoURL = URL(string: "https://github.com/\(repo)")!

    @Published private(set) var available: AppRelease?
    @Published private(set) var isChecking = false
    @Published private(set) var isInstalling = false
    @Published private(set) var installProgress: Double?
    @Published private(set) var statusText = ""

    private var timer: Timer?
    private var window: NSPanel?

    static var currentVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
    }

    /// Au lancement : nouveautés après une mise à jour, puis vérification quotidienne.
    func start() {
        // Une mise à jour prête qui n'a pas pu s'installer à l'arrêt : on l'installe maintenant et on relance.
        if stagedVersion.map({ Self.isNewer($0, than: Self.currentVersion) }) == true, applyStaged(relaunch: true) { return }
        discardStaged()
        UpdateNotifier.shared.setUp()
        let settings = Settings.shared
        if let last = settings.lastLaunchedVersion, Self.isNewer(Self.currentVersion, than: last) {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { self.showCurrentNotes(afterUpdate: true) }
        }
        settings.lastLaunchedVersion = Self.currentVersion
        DispatchQueue.main.asyncAfter(deadline: .now() + 20) { self.checkIfDue() }
        timer = Timer.scheduledTimer(withTimeInterval: 3600, repeats: true) { [weak self] _ in self?.checkIfDue() }
    }

    private func checkIfDue() {
        guard Settings.shared.autoCheckUpdates else { return }
        if let last = Settings.shared.lastUpdateCheck, Date().timeIntervalSince(last) < 20 * 3600 { return }
        check(manual: false)
    }

    // MARK: Vérification

    func check(manual: Bool) {
        guard !isChecking else { return }
        isChecking = true
        changed()
        Task { @MainActor in
            defer { self.isChecking = false; self.changed() }
            do {
                let release = try await Self.fetch("releases/latest")
                Settings.shared.lastUpdateCheck = Date()
                if Self.isNewer(release.version, than: Self.currentVersion) {
                    self.available = release
                    self.statusText = String(localized: "Version \(release.version) disponible")
                    if manual {
                        self.showWindow(release, isUpdate: true)
                    } else if release.version != Settings.shared.skippedVersion {
                        if Settings.shared.autoInstallUpdates {
                            self.prepare(release)
                        } else {
                            UpdateNotifier.shared.notify(release, ready: false)
                            self.showWindow(release, isUpdate: true)
                        }
                    }
                } else {
                    self.available = nil
                    self.statusText = String(localized: "Leurenn est à jour (\(Self.currentVersion))")
                    if manual {
                        Toast.show(icon: "checkmark.seal", title: String(localized: "Leurenn est à jour"),
                                   message: String(localized: "Vous avez la dernière version, la \(Self.currentVersion)."), autoHide: 5)
                    }
                }
            } catch {
                self.statusText = String(localized: "Vérification impossible (pas de connexion ?)")
                if manual {
                    Toast.show(icon: "wifi.exclamationmark", title: String(localized: "Mises à jour"),
                               message: String(localized: "Impossible de joindre GitHub. Réessayez plus tard."), autoHide: 6)
                }
            }
        }
    }

    /// Nouveautés de la version installée (fenêtre ouverte après une mise à jour, ou depuis les réglages).
    func showCurrentNotes(afterUpdate: Bool = false) {
        Task { @MainActor in
            guard let release = try? await Self.fetch("releases/tags/v\(Self.currentVersion)") else {
                if !afterUpdate { NSWorkspace.shared.open(Self.repoURL.appendingPathComponent("releases")) }
                return
            }
            self.showWindow(release, isUpdate: false)
        }
    }

    private static func fetch(_ path: String) async throws -> AppRelease {
        var request = URLRequest(url: URL(string: "https://api.github.com/repos/\(repo)/\(path)")!)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("Leurenn/\(currentVersion)", forHTTPHeaderField: "User-Agent")
        request.timeoutInterval = 20
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200,
              let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let tag = json["tag_name"] as? String else { throw URLError(.badServerResponse) }
        let assets = json["assets"] as? [[String: Any]] ?? []
        let zip = assets.first { ($0["name"] as? String)?.hasSuffix(".zip") == true }?["browser_download_url"] as? String
        return AppRelease(version: tag.hasPrefix("v") ? String(tag.dropFirst()) : tag,
                          title: json["name"] as? String ?? tag,
                          notes: json["body"] as? String ?? "",
                          zipURL: zip.flatMap(URL.init(string:)),
                          pageURL: (json["html_url"] as? String).flatMap(URL.init(string:)))
    }

    /// Compare deux versions « 1.10.2 » numériquement.
    static func isNewer(_ a: String, than b: String) -> Bool {
        let x = a.split(separator: ".").map { Int($0) ?? 0 }, y = b.split(separator: ".").map { Int($0) ?? 0 }
        for i in 0..<max(x.count, y.count) {
            let p = i < x.count ? x[i] : 0, q = i < y.count ? y[i] : 0
            if p != q { return p > q }
        }
        return false
    }

    func skip(_ release: AppRelease) {
        Settings.shared.skippedVersion = release.version
        closeWindow()
    }

    // MARK: Installation

    /// Dossier où attend une mise à jour téléchargée, sur le même disque que l'app.
    static var stagingFolder: URL {
        AppName.support.appendingPathComponent("Mise à jour", isDirectory: true)
    }

    /// Version de la mise à jour prête à être installée, s'il y en a une.
    var stagedVersion: String? {
        guard let app = stagedApp,
              let info = NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist")) else { return nil }
        return info["CFBundleShortVersionString"] as? String
    }

    private var stagedApp: URL? {
        let items = (try? FileManager.default.contentsOfDirectory(at: Self.stagingFolder, includingPropertiesForKeys: nil)) ?? []
        return items.first { $0.pathExtension == "app" }
    }

    private func discardStaged() {
        try? FileManager.default.removeItem(at: Self.stagingFolder)
    }

    /// Télécharge et vérifie la version (même app, plus récente), puis la range dans le dossier d'attente.
    private func download(_ release: AppRelease) async throws -> URL {
        if stagedVersion == release.version, let app = stagedApp { return app }
        guard let zipURL = release.zipURL else { throw URLError(.fileDoesNotExist) }
        let fm = FileManager.default
        let (downloaded, response) = try await URLSession.shared.download(from: zipURL)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        installProgress = installProgress.map { _ in 0.6 }
        discardStaged()
        let folder = Self.stagingFolder
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let zip = folder.appendingPathComponent("update.zip")
        try fm.moveItem(at: downloaded, to: zip)
        try Self.run("/usr/bin/ditto", ["-x", "-k", zip.path, folder.path])
        try? fm.removeItem(at: zip)
        guard let newApp = stagedApp,
              let info = NSDictionary(contentsOf: newApp.appendingPathComponent("Contents/Info.plist")),
              info["CFBundleIdentifier"] as? String == Bundle.main.bundleIdentifier,
              let version = info["CFBundleShortVersionString"] as? String,
              Self.isNewer(version, than: Self.currentVersion) else {
            discardStaged()
            throw CocoaError(.fileReadCorruptFile)
        }
        try? Self.run("/usr/bin/xattr", ["-dr", "com.apple.quarantine", newApp.path])
        return newApp
    }

    /// Installation au redémarrage : télécharge en arrière-plan, puis prévient que c'est prêt.
    private func prepare(_ release: AppRelease) {
        guard !isInstalling else { return }
        Task { @MainActor in
            guard (try? await self.download(release)) != nil else { return }
            self.statusText = String(localized: "Version \(release.version) prête : installée au prochain redémarrage")
            self.changed()
            UpdateNotifier.shared.notify(release, ready: true)
        }
    }

    /// Remplace l'app par la mise à jour prête. Renvoie false s'il n'y en a pas ou si le remplacement échoue.
    @discardableResult
    func applyStaged(relaunch: Bool) -> Bool {
        guard let app = stagedApp, let version = stagedVersion, Self.isNewer(version, than: Self.currentVersion) else { return false }
        let appURL = Bundle.main.bundleURL
        do {
            _ = try FileManager.default.replaceItemAt(appURL, withItemAt: app, backupItemName: nil, options: [])
        } catch {
            return false
        }
        discardStaged()
        if relaunch { self.relaunch(appURL) }
        return true
    }

    func install(_ release: AppRelease) {
        guard release.zipURL != nil || stagedVersion == release.version, !isInstalling else {
            if let page = release.pageURL { NSWorkspace.shared.open(page) }
            return
        }
        isInstalling = true
        installProgress = 0
        changed()
        Task { @MainActor in
            do {
                _ = try await self.download(release)
                self.installProgress = 0.9
                guard self.applyStaged(relaunch: true) else { throw CocoaError(.fileWriteUnknown) }
            } catch {
                self.isInstalling = false
                self.installProgress = nil
                self.changed()
                Toast.show(icon: "exclamationmark.triangle", title: String(localized: "Mise à jour impossible"),
                           message: String(localized: "Téléchargez-la depuis GitHub et remplacez l'app dans Applications."),
                           primary: (String(localized: "Ouvrir GitHub"), { NSWorkspace.shared.open(release.pageURL ?? Self.repoURL) }), autoHide: 12)
            }
        }
    }

    private func relaunch(_ appURL: URL) {
        let pid = ProcessInfo.processInfo.processIdentifier
        let script = "while kill -0 \(pid) 2>/dev/null; do sleep 0.2; done; open \"\(appURL.path)\""
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", script]
        try? process.run()
        NSApp.terminate(nil)
    }

    private static func run(_ tool: String, _ arguments: [String]) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments
        try process.run()
        process.waitUntilExit()
        if process.terminationStatus != 0 { throw CocoaError(.fileWriteUnknown) }
    }

    private func changed() { NotificationCenter.default.post(name: .updateStateChanged, object: nil) }

    // MARK: Fenêtre de note de version

    private func showWindow(_ release: AppRelease, isUpdate: Bool) {
        closeWindow()
        let view = ReleaseWindowView(updater: self, release: release, isUpdate: isUpdate, close: { [weak self] in self?.closeWindow() })
        let panel = FloatingPanel(contentRect: NSRect(x: 0, y: 0, width: 480, height: 540))
        let glass = GlassView(cornerRadius: 26, fill: Nacre.smokeFill)
        let hosting = NSHostingView(rootView: view.environment(\.colorScheme, .dark))
        hosting.translatesAutoresizingMaskIntoConstraints = false
        glass.contentView.addSubview(hosting)
        NSLayoutConstraint.activate([
            hosting.leadingAnchor.constraint(equalTo: glass.contentView.leadingAnchor),
            hosting.trailingAnchor.constraint(equalTo: glass.contentView.trailingAnchor),
            hosting.topAnchor.constraint(equalTo: glass.contentView.topAnchor),
            hosting.bottomAnchor.constraint(equalTo: glass.contentView.bottomAnchor),
        ])
        panel.contentView = glass
        panel.center()
        panel.orderFrontRegardless()
        panel.makeKey()
        window = panel
    }

    func closeWindow() {
        window?.orderOut(nil)
        window = nil
    }

    /// Clic sur la notification : la fenêtre de la mise à jour.
    func showAvailable() {
        guard let available else { check(manual: true); return }
        showWindow(available, isUpdate: true)
    }
}

// MARK: - Notifications

/// Notifications du Mac (Centre de notifications) : les mises à jour, avec un bouton « Installer maintenant », et les
/// réponses aux rappels des tâches.
final class UpdateNotifier: NSObject, UNUserNotificationCenterDelegate {
    static let shared = UpdateNotifier()
    private static let category = "update"
    private static let installAction = "install"

    func setUp() {
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        let install = UNNotificationAction(identifier: Self.installAction, title: String(localized: "Installer maintenant"), options: [])
        let update = UNNotificationCategory(identifier: Self.category, actions: [install], intentIdentifiers: [], options: [])
        center.setNotificationCategories(TaskReminders.categories.union([update]))
    }

    func notify(_ release: AppRelease, ready: Bool) {
        let center = UNUserNotificationCenter.current()
        center.requestAuthorization(options: [.alert, .sound]) { granted, _ in
            DispatchQueue.main.async {
                guard granted else { return self.fallback(release, ready: ready) }
                let content = UNMutableNotificationContent()
                content.title = ready ? String(localized: "Leurenn \(release.version) est prête") : String(localized: "Leurenn \(release.version) est disponible")
                content.body = ready
                    ? String(localized: "Elle s'installera au prochain redémarrage du Mac. Vous pouvez aussi l'installer maintenant.")
                    : String(localized: "Cliquez pour voir les nouveautés et l'installer.")
                content.sound = .default
                content.categoryIdentifier = Self.category
                center.add(UNNotificationRequest(identifier: "update-\(release.version)", content: content, trigger: nil))
            }
        }
    }

    /// Notifications refusées : la petite notification en verre de Leurenn.
    private func fallback(_ release: AppRelease, ready: Bool) {
        Toast.show(icon: "arrow.down.circle", title: ready ? String(localized: "Leurenn \(release.version) est prête") : String(localized: "Leurenn \(release.version) est disponible"),
                   message: ready ? String(localized: "Elle s'installera au prochain redémarrage du Mac.") : String(localized: "Voir les nouveautés et l'installer."),
                   primary: (String(localized: "Installer maintenant"), { Updater.shared.install(release) }),
                   secondary: (String(localized: "Nouveautés"), { Updater.shared.showAvailable() }), autoHide: 20)
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound])
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        let content = response.notification.request.content
        DispatchQueue.main.async {
            if content.categoryIdentifier == TaskReminders.category {
                TaskReminders.answer(response.actionIdentifier, content.userInfo["task"] as? String ?? "")
            } else if response.actionIdentifier == Self.installAction, let release = Updater.shared.available {
                Updater.shared.install(release)
            } else {
                Updater.shared.showAvailable()
            }
        }
        completionHandler()
    }
}

// MARK: - Vues

private struct ReleaseWindowView: View {
    @ObservedObject var updater: Updater
    let release: AppRelease
    let isUpdate: Bool
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                Image(systemName: isUpdate ? "arrow.down.circle.fill" : "sparkles")
                    .font(.system(size: 18, weight: .semibold)).foregroundStyle(.white)
                    .frame(width: 40, height: 40)
                    .background(Circle().fill(brandColor.gradient))
                VStack(alignment: .leading, spacing: 2) {
                    Text(isUpdate ? String(localized: "Leurenn \(release.version) est disponible") : String(localized: "Nouveautés de Leurenn \(release.version)"))
                        .font(.system(size: 15, weight: .semibold))
                    Text(isUpdate ? String(localized: "Vous avez la \(Updater.currentVersion).") : release.title)
                        .font(.system(size: 11.5)).foregroundStyle(.secondary)
                }
                Spacer()
                Button(action: close) { Image(systemName: "xmark").font(.system(size: 11, weight: .bold)) }
                    .buttonStyle(.plain).named("Fermer").foregroundStyle(.secondary)
            }
            .background(WindowDragArea())

            ScrollView {
                ReleaseNotesView(markdown: AppLanguage.notes(release.notes))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(14)
            }
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(.white.opacity(0.06)))

            if isUpdate {
                if let progress = updater.installProgress {
                    HStack {
                        ProgressView(value: progress)
                        Text("Installation…").font(.system(size: 11)).foregroundStyle(.secondary)
                    }
                }
                HStack(spacing: 8) {
                    Button("Ignorer cette version") { updater.skip(release) }
                        .modifier(FocusButton(prominent: false))
                    Spacer()
                    Button("Plus tard", action: close).modifier(FocusButton(prominent: false))
                    Button("Installer et relancer") { updater.install(release) }
                        .modifier(FocusButton(prominent: true))
                        .disabled(updater.isInstalling)
                }
                Text("macOS peut redemander certaines autorisations après la mise à jour.")
                    .font(.system(size: 10.5)).foregroundStyle(.tertiary)
            } else {
                HStack {
                    Spacer()
                    Button("Ok, ça marche !", action: close).modifier(FocusButton(prominent: true))
                }
            }
        }
        .padding(18)
        .ignoresSafeArea()
    }
}

/// Affiche une note de version Markdown : titres « ## », listes « - » et texte en ligne (gras, liens, code).
struct ReleaseNotesView: View {
    let markdown: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(markdown.components(separatedBy: .newlines).enumerated()), id: \.offset) { _, raw in
                line(raw)
            }
        }
        .textSelection(.enabled)
    }

    @ViewBuilder private func line(_ raw: String) -> some View {
        let text = raw.trimmingCharacters(in: .whitespaces)
        if text.isEmpty {
            EmptyView()
        } else if text.hasPrefix("#") {
            inline(text.drop { $0 == "#" }.trimmingCharacters(in: .whitespaces))
                .font(.system(size: 13.5, weight: .semibold))
                .padding(.top, 6)
        } else if text.hasPrefix("- ") || text.hasPrefix("* ") {
            let indent = raw.prefix { $0 == " " }.count
            HStack(alignment: .firstTextBaseline, spacing: 7) {
                Text("•").foregroundStyle(brandColor)
                inline(String(text.dropFirst(2)))
            }
            .font(.system(size: 12))
            .padding(.leading, CGFloat(indent) * 6)
        } else if let first = text.first, first.isNumber, text.contains(". ") {
            inline(text).font(.system(size: 12))
        } else {
            inline(text).font(.system(size: 12)).foregroundStyle(.secondary)
        }
    }

    private func inline(_ s: String) -> Text {
        if let attributed = try? AttributedString(markdown: s, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)) {
            return Text(attributed)
        }
        return Text(s)
    }
}
