import AppKit
import SwiftUI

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
    static let repo = "yannkermoal/touch-present"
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
                    self.statusText = "Version \(release.version) disponible"
                    if manual || release.version != Settings.shared.skippedVersion { self.showWindow(release, isUpdate: true) }
                } else {
                    self.available = nil
                    self.statusText = "Touch Present est à jour (\(Self.currentVersion))"
                    if manual {
                        Toast.show(icon: "checkmark.seal", title: "Touch Present est à jour",
                                   message: "Vous avez la dernière version, la \(Self.currentVersion).", autoHide: 5)
                    }
                }
            } catch {
                self.statusText = "Vérification impossible (pas de connexion ?)"
                if manual {
                    Toast.show(icon: "wifi.exclamationmark", title: "Mises à jour",
                               message: "Impossible de joindre GitHub. Réessayez plus tard.", autoHide: 6)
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
        request.setValue("TouchPresent/\(currentVersion)", forHTTPHeaderField: "User-Agent")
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

    func install(_ release: AppRelease) {
        guard let zipURL = release.zipURL, !isInstalling else {
            if let page = release.pageURL { NSWorkspace.shared.open(page) }
            return
        }
        isInstalling = true
        installProgress = 0
        changed()
        Task { @MainActor in
            do {
                let appURL = Bundle.main.bundleURL
                let fm = FileManager.default
                // Dossier temporaire sur le même disque que l'app, pour un remplacement instantané.
                let work = try fm.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: appURL, create: true)
                let (downloaded, response) = try await URLSession.shared.download(from: zipURL)
                guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
                self.installProgress = 0.6
                let zip = work.appendingPathComponent("update.zip")
                try fm.moveItem(at: downloaded, to: zip)
                try Self.run("/usr/bin/ditto", ["-x", "-k", zip.path, work.path])
                guard let newApp = (try fm.contentsOfDirectory(at: work, includingPropertiesForKeys: nil))
                        .first(where: { $0.pathExtension == "app" }),
                      let info = NSDictionary(contentsOf: newApp.appendingPathComponent("Contents/Info.plist")),
                      info["CFBundleIdentifier"] as? String == Bundle.main.bundleIdentifier,
                      let version = info["CFBundleShortVersionString"] as? String,
                      Self.isNewer(version, than: Self.currentVersion) else {
                    throw CocoaError(.fileReadCorruptFile)
                }
                try? Self.run("/usr/bin/xattr", ["-dr", "com.apple.quarantine", newApp.path])
                self.installProgress = 0.9
                _ = try fm.replaceItemAt(appURL, withItemAt: newApp, backupItemName: nil, options: [])
                try? fm.removeItem(at: work)
                self.relaunch(appURL)
            } catch {
                self.isInstalling = false
                self.installProgress = nil
                self.changed()
                Toast.show(icon: "exclamationmark.triangle", title: "Mise à jour impossible",
                           message: "Téléchargez-la depuis GitHub et remplacez l'app dans Applications.",
                           primary: ("Ouvrir GitHub", { NSWorkspace.shared.open(release.pageURL ?? Self.repoURL) }), autoHide: 12)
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
        let glass = GlassView(cornerRadius: 26, fill: NSColor.black.withAlphaComponent(0.25))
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
                    Text(isUpdate ? "Touch Present \(release.version) est disponible" : "Nouveautés de Touch Present \(release.version)")
                        .font(.system(size: 15, weight: .semibold))
                    Text(isUpdate ? "Vous avez la \(Updater.currentVersion)." : release.title)
                        .font(.system(size: 11.5)).foregroundStyle(.secondary)
                }
                Spacer()
                Button(action: close) { Image(systemName: "xmark").font(.system(size: 11, weight: .bold)) }
                    .buttonStyle(.plain).foregroundStyle(.secondary)
            }
            .background(WindowDragArea())

            ScrollView {
                ReleaseNotesView(markdown: release.notes)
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
                    Button("Super !", action: close).modifier(FocusButton(prominent: true))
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
