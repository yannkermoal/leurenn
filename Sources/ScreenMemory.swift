import AppKit
import SwiftUI
import Vision

/// Mémoire de l'écran : toutes les 45 s, le texte de la fenêtre au premier plan est lu (sur ce Mac, sans image
/// gardée), seulement dans les apps choisies dans les réglages. On le retrouve ensuite par une recherche.
/// Désactivée par défaut ; tout reste dans Application Support/Touch Present/Mémoire de l'écran.
final class ScreenMemory {
    static let shared = ScreenMemory()

    struct Entry: Codable, Equatable {
        var date: Date
        var app: String
        var appName: String
        var window: String
        var text: String
    }

    struct Hit: Identifiable, Equatable {
        let id = UUID()
        let entry: Entry
        let snippet: String
    }

    private var timer: Timer?
    private var lastText: [String: Int] = [:]
    private let queue = DispatchQueue(label: "TouchPresent.screenMemory", qos: .utility)
    private var cache: [Entry]?

    static var folder: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("Touch Present/Mémoire de l'écran", isDirectory: true)
    }

    /// Fenêtres jamais lues, même si l'app est choisie (titres de fenêtre).
    static let privateTitles = ["mot de passe", "password", "passkey", "trousseau", "keychain", "navigation privée", "private browsing"]

    func refresh() {
        let s = Settings.shared
        if s.screenMemoryEnabled, !s.screenMemoryApps.isEmpty {
            guard timer == nil else { return }
            let timer = Timer(timeInterval: 45, repeats: true) { [weak self] _ in self?.tick() }
            timer.tolerance = 10
            RunLoop.main.add(timer, forMode: .common)
            self.timer = timer
            prune()
        } else {
            timer?.invalidate()
            timer = nil
        }
    }

    private func tick() {
        let s = Settings.shared
        guard s.screenMemoryEnabled, CGPreflightScreenCaptureAccess(),
              let app = NSWorkspace.shared.frontmostApplication, let id = app.bundleIdentifier,
              s.screenMemoryApps.contains(id), app != NSRunningApplication.current,
              let window = Self.frontWindow(pid: app.processIdentifier) else { return }
        let title = window.title
        let lower = title.lowercased()
        guard !Self.privateTitles.contains(where: { lower.contains($0) }) else { return }
        let name = app.localizedName ?? id
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("touchpresent-mem-\(UUID().uuidString).png")
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        process.arguments = ["-x", "-o", "-l", String(window.id), file.path]
        process.terminationHandler = { [weak self] _ in
            self?.queue.async {
                defer { try? FileManager.default.removeItem(at: file) }
                guard let source = CGImageSourceCreateWithURL(file as CFURL, nil),
                      let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return }
                let text = Self.recognize(image)
                self?.store(Entry(date: Date(), app: id, appName: name, window: title, text: text))
            }
        }
        try? process.run()
    }

    /// Fenêtre principale (au premier plan) d'une app : numéro et titre.
    static func frontWindow(pid: pid_t) -> (id: CGWindowID, title: String)? {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return nil }
        for info in list {
            guard (info[kCGWindowOwnerPID as String] as? Int32) == pid, (info[kCGWindowLayer as String] as? Int) == 0,
                  let number = info[kCGWindowNumber as String] as? UInt32,
                  let bounds = info[kCGWindowBounds as String] as? [String: CGFloat],
                  (bounds["Width"] ?? 0) > 200, (bounds["Height"] ?? 0) > 150 else { continue }
            return (CGWindowID(number), info[kCGWindowName as String] as? String ?? "")
        }
        return nil
    }

    static func recognize(_ image: CGImage) -> String {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = ["fr-FR", "en-US"]
        request.usesLanguageCorrection = true
        try? VNImageRequestHandler(cgImage: image).perform([request])
        return (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
    }

    // MARK: Stockage

    static func dayFile(_ date: Date) -> URL {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        return folder.appendingPathComponent(f.string(from: date) + ".jsonl")
    }

    /// Ajoute une lecture, sauf si le texte est vide ou identique à la précédente pour cette app.
    func store(_ entry: Entry) {
        let text = entry.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.count >= 20 else { return }
        let hash = text.hashValue
        guard lastText[entry.app] != hash else { return }
        lastText[entry.app] = hash
        var entry = entry
        entry.text = String(text.prefix(20_000))
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard var line = try? encoder.encode(entry) else { return }
        line.append(0x0A)
        try? FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
        let file = Self.dayFile(entry.date)
        if let handle = try? FileHandle(forWritingTo: file) {
            handle.seekToEndOfFile()
            handle.write(line)
            try? handle.close()
        } else {
            try? line.write(to: file)
        }
        cache?.append(entry)
    }

    /// Efface les jours plus anciens que la durée choisie.
    func prune(now: Date = Date()) {
        let days = max(1, Settings.shared.screenMemoryDays)
        let limit = Self.dayFile(now.addingTimeInterval(-Double(days) * 86400)).lastPathComponent
        let files = (try? FileManager.default.contentsOfDirectory(at: Self.folder, includingPropertiesForKeys: nil)) ?? []
        for file in files where file.pathExtension == "jsonl" && file.lastPathComponent < limit {
            try? FileManager.default.removeItem(at: file)
        }
        cache = nil
    }

    func eraseAll() {
        try? FileManager.default.removeItem(at: Self.folder)
        lastText = [:]
        cache = nil
    }

    func entries() -> [Entry] {
        if let cache { return cache }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let files = ((try? FileManager.default.contentsOfDirectory(at: Self.folder, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.pathExtension == "jsonl" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
        var all: [Entry] = []
        for file in files {
            guard let text = try? String(contentsOf: file, encoding: .utf8) else { continue }
            for line in text.split(separator: "\n") {
                if let entry = try? decoder.decode(Entry.self, from: Data(line.utf8)) { all.append(entry) }
            }
        }
        cache = all
        return all
    }

    var sizeOnDisk: Int64 {
        let files = (try? FileManager.default.contentsOfDirectory(at: Self.folder, includingPropertiesForKeys: [.fileSizeKey])) ?? []
        return files.reduce(0) { $0 + Int64((try? $1.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
    }

    // MARK: Recherche

    static func fold(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "fr_FR")).lowercased()
    }

    /// Lectures contenant tous les mots cherchés (dans le texte, le titre ou le nom de l'app), les plus récentes d'abord.
    static func search(_ query: String, in entries: [Entry], limit: Int = 30) -> [Hit] {
        let words = fold(query).split(separator: " ").map(String.init).filter { !$0.isEmpty }
        guard !words.isEmpty else { return [] }
        var hits: [Hit] = []
        var seen = Set<String>()
        for entry in entries.reversed() {
            let haystack = fold(entry.text + "\n" + entry.window + "\n" + entry.appName)
            guard words.allSatisfy({ haystack.contains($0) }) else { continue }
            let snippet = Self.snippet(entry.text, around: words[0])
            // Même passage dans la même fenêtre : une seule fois.
            guard seen.insert(entry.app + entry.window + snippet).inserted else { continue }
            hits.append(Hit(entry: entry, snippet: snippet))
            if hits.count >= limit { break }
        }
        return hits
    }

    /// La ligne qui contient le mot, avec ses voisines.
    static func snippet(_ text: String, around word: String) -> String {
        let lines = text.components(separatedBy: "\n")
        guard let i = lines.firstIndex(where: { fold($0).contains(word) }) else { return lines.prefix(2).joined(separator: " · ") }
        return lines[max(0, i - 1)...min(lines.count - 1, i + 1)].joined(separator: " · ")
    }

    // MARK: Fenêtre de recherche

    private var panel: NSPanel?

    func showSearch() {
        if panel == nil {
            let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 640, height: 520),
                                styleMask: [.titled, .closable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
            panel.title = String(localized: "Mémoire de l'écran")
            panel.titlebarAppearsTransparent = true
            panel.isReleasedWhenClosed = false
            panel.level = .floating
            panel.contentView = NSHostingView(rootView: ScreenMemoryView().environment(\.colorScheme, .dark))
            panel.center()
            self.panel = panel
        }
        cache = nil
        AppFront.show(panel)
    }
}

final class ScreenMemorySearch: ObservableObject {
    @Published var query = "" { didSet { update() } }
    @Published private(set) var hits: [ScreenMemory.Hit] = []
    @Published var selected: ScreenMemory.Hit?
    private var work: DispatchWorkItem?

    private func update() {
        work?.cancel()
        let q = query
        let item = DispatchWorkItem { [weak self] in
            let hits = ScreenMemory.search(q, in: ScreenMemory.shared.entries())
            DispatchQueue.main.async { self?.hits = hits; self?.selected = hits.first }
        }
        work = item
        DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + 0.15, execute: item)
    }
}

struct ScreenMemoryView: View {
    @StateObject private var search = ScreenMemorySearch()
    private let relative: RelativeDateTimeFormatter = {
        let f = RelativeDateTimeFormatter()
        f.locale = Locale(identifier: AppLanguage.isEnglish ? "en_US" : "fr_FR")
        return f
    }()

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Ce que vous avez vu : « devis Durand », « tableau réunion »…", text: $search.query)
                    .textFieldStyle(.plain).font(.system(size: 17))
            }
            .padding(.horizontal, 18).padding(.top, 34).padding(.bottom, 12)
            Divider()
            if !Settings.shared.screenMemoryEnabled {
                empty("La mémoire de l'écran est désactivée.", "Activez-la et choisissez les apps dans Réglages › Presse-papiers.")
            } else if search.query.isEmpty {
                empty("Tapez un mot vu à l'écran.", "\(ScreenMemory.shared.entries().count) lectures gardées sur ce Mac.")
            } else if search.hits.isEmpty {
                empty("Rien trouvé.", "Seules les apps choisies dans les réglages sont lues.")
            } else {
                HSplitView {
                    List(search.hits, selection: selection) { hit in row(hit) }
                        .frame(minWidth: 260)
                    if let hit = search.selected {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(hit.entry.window.isEmpty ? hit.entry.appName : hit.entry.window)
                                .font(.system(size: 13, weight: .semibold)).lineLimit(2)
                            Text(hit.entry.date.formatted(date: .abbreviated, time: .shortened))
                                .font(.system(size: 11)).foregroundStyle(.secondary)
                            ScrollView {
                                Text(hit.entry.text).font(.system(size: 12)).textSelection(.enabled)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            HStack {
                                Button("Copier le texte") {
                                    NSPasteboard.general.clearContents()
                                    NSPasteboard.general.setString(hit.entry.text, forType: .string)
                                }
                                Button("Ouvrir l'app") {
                                    if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: hit.entry.app) {
                                        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
                                    }
                                }
                            }
                            .controlSize(.small)
                        }
                        .padding(14)
                        .frame(minWidth: 260, maxHeight: .infinity, alignment: .topLeading)
                    }
                }
            }
        }
        .frame(minWidth: 560, minHeight: 420)
    }

    private var selection: Binding<UUID?> {
        Binding(get: { search.selected?.id }, set: { id in search.selected = search.hits.first { $0.id == id } })
    }

    private func row(_ hit: ScreenMemory.Hit) -> some View {
        let when: String = relative.localizedString(for: hit.entry.date, relativeTo: Date())
        return VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                AppIconView(bundleID: hit.entry.app)
                Text(hit.entry.appName).font(.system(size: 12, weight: .semibold))
                Spacer()
                Text(when).font(.system(size: 11)).foregroundStyle(.secondary)
            }
            Text(hit.snippet).font(.system(size: 12)).lineLimit(3).foregroundStyle(.secondary)
        }
        .padding(.vertical, 3)
        .tag(hit.id)
    }

    private func empty(_ title: LocalizedStringKey, _ detail: LocalizedStringKey) -> some View {
        VStack(spacing: 6) {
            Image(systemName: "brain.head.profile").font(.system(size: 30)).foregroundStyle(.secondary)
            Text(title).font(.system(size: 14, weight: .semibold))
            Text(detail).font(.system(size: 12)).foregroundStyle(.secondary).multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding()
    }
}
