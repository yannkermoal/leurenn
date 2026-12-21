import AppKit
import SwiftUI

extension Notification.Name {
    /// Le suivi du temps a enregistré une nouvelle mesure.
    static let activityUpdated = Notification.Name("TouchPresent.activityUpdated")
    /// Session de concentration, pause ou rappel modifiés.
    static let focusChanged = Notification.Name("TouchPresent.focusChanged")
}

// MARK: - Catégories

/// Catégorie d'une app ou d'un site, comme dans Rize.
enum ActivityCategory: String, CaseIterable, Codable, Identifiable {
    case code, design, documents, organisation, ai, communication, meetings, browsing, entertainment, social, other

    enum Kind { case work, neutral, distraction }

    var id: String { rawValue }

    var title: String {
        switch self {
        case .code: return String(localized: "Code")
        case .design: return String(localized: "Design et vidéo")
        case .documents: return String(localized: "Documents")
        case .organisation: return String(localized: "Organisation")
        case .ai: return String(localized: "Assistants IA")
        case .communication: return String(localized: "Messagerie")
        case .meetings: return String(localized: "Réunions")
        case .browsing: return String(localized: "Navigation web")
        case .entertainment: return String(localized: "Divertissement")
        case .social: return String(localized: "Réseaux sociaux")
        case .other: return String(localized: "Autre")
        }
    }

    /// Type de la catégorie : celui choisi dans les réglages, sinon celui par défaut.
    var kind: Kind {
        switch Settings.shared.categoryKinds[rawValue] {
        case "work": return .work
        case "neutral": return .neutral
        case "distraction": return .distraction
        default: return defaultKind
        }
    }

    var defaultKind: Kind {
        switch self {
        case .code, .design, .documents, .organisation, .ai, .meetings: return .work
        case .communication, .browsing, .other: return .neutral
        case .entertainment, .social: return .distraction
        }
    }

    var color: Color {
        switch self {
        case .code: return Color(red: 0.40, green: 0.37, blue: 0.98)
        case .design: return Color(red: 0.93, green: 0.36, blue: 0.62)
        case .documents: return Color(red: 0.26, green: 0.62, blue: 0.98)
        case .organisation: return Color(red: 0.20, green: 0.78, blue: 0.70)
        case .ai: return Color(red: 0.62, green: 0.48, blue: 0.98)
        case .communication: return Color(red: 0.98, green: 0.72, blue: 0.22)
        case .meetings: return Color(red: 0.30, green: 0.80, blue: 0.40)
        case .browsing: return Color(red: 0.55, green: 0.66, blue: 0.78)
        case .entertainment: return Color(red: 0.98, green: 0.42, blue: 0.30)
        case .social: return Color(red: 0.98, green: 0.30, blue: 0.40)
        case .other: return Color(white: 0.55)
        }
    }

    var icon: String {
        switch self {
        case .code: return "chevron.left.forwardslash.chevron.right"
        case .design: return "paintbrush.pointed"
        case .documents: return "doc.text"
        case .organisation: return "calendar"
        case .ai: return "sparkles"
        case .communication: return "bubble.left.and.bubble.right"
        case .meetings: return "video"
        case .browsing: return "globe"
        case .entertainment: return "play.rectangle"
        case .social: return "person.2"
        case .other: return "square.grid.2x2"
        }
    }

    // MARK: Classement automatique

    private static let appRules: [(ActivityCategory, [String])] = [
        (.code, ["com.apple.dt.xcode", "com.microsoft.vscode", "com.todesktop.230313mzl4w4u92", "com.jetbrains",
                 "com.sublimetext", "com.googlecode.iterm2", "com.apple.terminal", "dev.warp", "com.mitchellh.ghostty",
                 "dev.zed", "com.github.githubclient", "com.panic.nova", "com.postmanlabs", "com.docker",
                 "com.apple.dt.instruments", "com.tinkerapp", "io.tower", "com.fournova.tower", "dev.kiro",
                 "com.exafunction.windsurf"]),
        (.design, ["com.figma", "com.bohemiancoding.sketch", "com.adobe", "com.pixelmatorteam", "com.seriflabs",
                   "com.apple.finalcut", "com.blackmagic-design", "com.apple.imovie", "com.apple.logic",
                   "com.apple.motionapp", "com.apple.garageband", "com.framer", "com.lukilabs.lukiapp",
                   "com.apple.compressor", "com.apple.colorsyncutility"]),
        (.documents, ["com.apple.iwork", "com.microsoft.word", "com.microsoft.excel", "com.microsoft.powerpoint",
                      "notion.id", "md.obsidian", "net.shinyfrog.bear", "com.apple.notes", "com.apple.preview",
                      "com.apple.textedit", "com.ulyssesapp", "pro.writer", "com.craft", "com.apple.freeform",
                      "abnerworks.typora", "com.readdle.pdfexpert", "com.adobe.reader", "com.apple.keynote"]),
        (.organisation, ["com.apple.finder", "com.apple.ical", "com.apple.reminders", "com.culturedcode",
                         "com.todoist", "com.linear", "com.flexibits", "com.amie", "com.superhuman",
                         "io.github.touchpresent", "com.raycast", "com.apple.shortcuts", "com.trello", "com.asana",
                         "com.clickup", "com.monday", "com.airtable", "com.cron"]),
        (.ai, ["com.anthropic", "com.openai", "ai.perplexity", "com.google.gemini", "ai.elementlabs.lmstudio",
               "com.electron.ollama", "com.mistral"]),
        (.communication, ["com.apple.mail", "com.tinyspeck.slackmacgap", "com.apple.mobilesms", "com.hnc.discord",
                          "net.whatsapp", "ru.keepcoder.telegram", "org.telegram", "com.microsoft.outlook",
                          "com.readdle.smartemail", "com.microsoft.teams", "org.whispersystems.signal",
                          "com.facebook.archon", "com.mimestream", "com.apple.mail"]),
        (.meetings, ["us.zoom", "com.apple.facetime", "com.cisco.webex", "com.loom", "co.teamport.around",
                     "com.microsoft.teams2", "com.tuple"]),
        (.browsing, ["com.apple.safari", "com.google.chrome", "company.thebrowser", "org.mozilla.firefox",
                     "com.microsoft.edgemac", "com.brave.browser", "com.operasoftware", "com.vivaldi",
                     "app.zen-browser", "com.kagi.kagimacos", "org.chromium"]),
        (.entertainment, ["com.apple.music", "com.spotify.client", "com.apple.tv", "com.netflix",
                          "com.valvesoftware.steam", "com.apple.podcasts", "com.apple.gamecenter",
                          "com.colliderli.iina", "org.videolan.vlc", "com.epicgames", "tv.twitch", "com.deezer"]),
        (.social, ["com.burbn.instagram", "com.atebits.tweetie2", "com.twitter", "com.reddit", "maccatalyst.com.atebits",
                   "com.facebook.facebook", "com.linkedin", "com.zhiliaoapp.musically", "com.bluesky"]),
    ]

    /// Sites reconnus par leur domaine, sinon par le titre de la fenêtre du navigateur.
    static let siteRules: [(name: String, domains: [String], keys: [String], category: ActivityCategory)] = [
        ("YouTube", ["youtube.com", "youtu.be"], ["youtube"], .entertainment),
        ("Netflix", ["netflix.com"], ["netflix"], .entertainment),
        ("Twitch", ["twitch.tv"], ["twitch"], .entertainment),
        ("Prime Video", ["primevideo.com"], ["prime video"], .entertainment),
        ("Disney+", ["disneyplus.com"], ["disney+"], .entertainment),
        ("Spotify", ["open.spotify.com"], ["spotify"], .entertainment),
        ("X", ["x.com", "twitter.com"], [" / x", "twitter"], .social),
        ("Facebook", ["facebook.com"], ["facebook"], .social),
        ("Instagram", ["instagram.com"], ["instagram"], .social),
        ("Reddit", ["reddit.com"], ["reddit"], .social),
        ("TikTok", ["tiktok.com"], ["tiktok"], .social),
        ("LinkedIn", ["linkedin.com"], ["linkedin"], .social),
        ("Bluesky", ["bsky.app"], ["bluesky"], .social),
        ("Google Meet", ["meet.google.com"], ["meet - ", "google meet"], .meetings),
        ("Gmail", ["mail.google.com"], ["gmail"], .communication),
        ("Outlook", ["outlook.office.com", "outlook.live.com"], ["outlook"], .communication),
        ("Slack", ["app.slack.com"], ["slack"], .communication),
        ("GitHub", ["github.com"], ["github"], .code),
        ("GitLab", ["gitlab.com"], ["gitlab"], .code),
        ("Stack Overflow", ["stackoverflow.com"], ["stack overflow"], .code),
        ("Vercel", ["vercel.com"], ["vercel"], .code),
        ("localhost", ["localhost", "127.0.0.1"], ["localhost", "127.0.0.1"], .code),
        ("Figma", ["figma.com"], ["figma"], .design),
        ("Canva", ["canva.com"], ["canva"], .design),
        ("Google Docs", ["docs.google.com"], ["google docs", "google sheets", "google slides"], .documents),
        ("Google Drive", ["drive.google.com"], ["google drive"], .documents),
        ("Notion", ["notion.so", "notion.site"], ["notion"], .documents),
        ("Claude", ["claude.ai"], ["claude"], .ai),
        ("ChatGPT", ["chatgpt.com", "chat.openai.com"], ["chatgpt"], .ai),
        ("Perplexity", ["perplexity.ai"], ["perplexity"], .ai),
        ("Gemini", ["gemini.google.com"], ["gemini"], .ai),
        ("Google Agenda", ["calendar.google.com"], ["google agenda", "google calendar"], .organisation),
        ("Linear", ["linear.app"], ["linear"], .organisation),
    ]

    /// Nom du site : domaine connu, sinon mot-clé du titre, sinon le domaine lui-même.
    static func siteName(domain: String?, title: String?) -> String? {
        if let domain {
            for rule in siteRules where rule.domains.contains(where: { domain == $0 || domain.hasSuffix("." + $0) }) {
                return rule.name
            }
        }
        if let title = title?.lowercased(), !title.isEmpty,
           let rule = siteRules.first(where: { $0.keys.contains { title.contains($0) } }) {
            return rule.name
        }
        return domain
    }

    static func guess(bundleID: String) -> ActivityCategory {
        let id = bundleID.lowercased()
        for (category, prefixes) in appRules where prefixes.contains(where: { id.hasPrefix($0) }) {
            return category
        }
        return .other
    }

    /// Catégorie retenue : choix de l'utilisateur, sinon classement automatique.
    static func of(_ key: ActivityKey) -> ActivityCategory {
        if let raw = Settings.shared.categoryOverrides[key.id], let chosen = ActivityCategory(rawValue: raw) {
            return chosen
        }
        if let site = key.site {
            if let rule = siteRules.first(where: { $0.name == site }) { return rule.category }
            return .browsing
        }
        return guess(bundleID: key.bundleID)
    }
}

/// Ce qui est suivi : une app, ou un site (nom connu ou domaine) dans un navigateur.
struct ActivityKey: Hashable {
    let bundleID: String
    let app: String
    let site: String?

    var id: String { site.map { "site:" + $0 } ?? bundleID }
    var title: String { site ?? app }
    var category: ActivityCategory { ActivityCategory.of(self) }
}

// MARK: - Journal

struct ActivitySegment: Codable {
    var start: Date
    var end: Date
    var bundleID: String
    var app: String
    var site: String?
    /// Titre de la fenêtre (onglet, document…), pour l'historique détaillé et les règles de projet.
    var title: String?
    /// Domaine de la page dans un navigateur (« github.com »).
    var domain: String?
    /// Adresse de la page sans paramètres (« github.com/dupont/site »), pour les règles de projet.
    var url: String?
    /// Projet choisi à la main (identifiant), « - » pour « aucun projet » ; sinon les règles décident.
    var project: String?

    var duration: TimeInterval { max(0, end.timeIntervalSince(start)) }
    /// Même app, même site, même fenêtre.
    func sameContext(_ other: ActivitySegment) -> Bool {
        key == other.key && title == other.title && url == other.url
    }
    var key: ActivityKey { ActivityKey(bundleID: bundleID, app: app, site: site) }
}

/// Session de concentration lancée par l'utilisateur.
struct FocusRecord: Codable {
    var start: Date
    var end: Date
    var plannedMinutes: Int
    var completed: Bool
    var distractions: Int
}

struct DayLog: Codable {
    var day: String
    var segments: [ActivitySegment] = []
    var sessions: [FocusRecord] = []
}

/// Fichiers JSON du suivi, gardés sur ce Mac uniquement.
enum ActivityStore {
    static var folder: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("Touch Present/Activité", isDirectory: true)
    }

    static let dayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    static func dayID(_ date: Date) -> String { dayFormatter.string(from: date) }

    static func url(_ day: String) -> URL { folder.appendingPathComponent(day + ".json") }

    static func load(_ day: String) -> DayLog {
        guard let data = try? Data(contentsOf: url(day)),
              let log = try? decoder.decode(DayLog.self, from: data) else { return DayLog(day: day) }
        return log
    }

    static func save(_ log: DayLog) {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        if let data = try? encoder.encode(log) { try? data.write(to: url(log.day), options: .atomic) }
    }

    /// Efface tout l'historique du suivi.
    static func eraseAll() {
        try? FileManager.default.trashItem(at: folder, resultingItemURL: nil)
    }

    private static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        return e
    }()
    private static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()
}

// MARK: - Suivi automatique

/// Note toutes les 5 s l'app (ou le site) au premier plan, et s'arrête quand on n'utilise plus le Mac.
final class ActivityTracker {
    static let shared = ActivityTracker()

    private(set) var log: DayLog
    /// Segment en cours (pas encore dans `log`).
    private(set) var current: ActivitySegment?
    private var ticker: Timer?
    private var dirty = false
    private var lastSave = Date()
    private var lastSummary = Date.distantPast
    private var asleep = false

    /// Au-delà, on considère que l'on n'est plus devant le Mac (sauf réunion ou vidéo).
    var idleLimit: TimeInterval { TimeInterval(Settings.shared.idleMinutes * 60) }
    var passiveIdleLimit: TimeInterval { TimeInterval(Settings.shared.passiveIdleMinutes * 60) }

    private init() {
        log = ActivityStore.load(ActivityStore.dayID(Date()))
    }

    /// Tous les segments du jour, y compris celui en cours.
    var segments: [ActivitySegment] { log.segments + (current.map { [$0] } ?? []) }

    func start() {
        let timer = Timer(timeInterval: 5, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(timer, forMode: .common)
        ticker = timer

        let ws = NSWorkspace.shared.notificationCenter
        ws.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] _ in
            self?.tick()
        }
        for name in [NSWorkspace.screensDidSleepNotification, NSWorkspace.willSleepNotification,
                     NSWorkspace.sessionDidResignActiveNotification] {
            ws.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                self?.asleep = true
                self?.closeCurrent(at: Date())
            }
        }
        for name in [NSWorkspace.screensDidWakeNotification, NSWorkspace.didWakeNotification,
                     NSWorkspace.sessionDidBecomeActiveNotification] {
            ws.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                self?.asleep = false
                self?.tick()
            }
        }
        tick()
    }

    /// Secondes depuis la dernière action au clavier, à la souris ou au trackpad.
    static var idleSeconds: TimeInterval {
        CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!)
    }

    func tick(now: Date = Date()) {
        rollOverIfNeeded(now)
        defer {
            if dirty && now.timeIntervalSince(lastSave) > 60 { save() }
            if now.timeIntervalSince(lastSummary) > 600 { writeSummary() }
            NotificationCenter.default.post(name: .activityUpdated, object: nil)
        }
        guard !asleep, let app = NSWorkspace.shared.frontmostApplication else {
            closeCurrent(at: now)
            FocusController.shared.observe(key: nil, idle: .infinity, app: nil)
            return
        }

        // Le panneau ou le tableau de bord de Touch Present : on continue le segment en cours.
        if app == NSRunningApplication.current {
            if var seg = current { seg.end = now; current = seg }
            return
        }

        let bundleID = app.bundleIdentifier ?? "app." + (app.localizedName ?? "inconnue")
        let name = app.localizedName ?? bundleID
        let context = WindowContext.read(app, bundleID: bundleID)
        let key = ActivityKey(bundleID: bundleID, app: name, site: context.site)

        let idle = Self.idleSeconds
        let passive = [.meetings, .entertainment].contains(key.category)
        if idle >= (passive ? passiveIdleLimit : idleLimit) {
            closeCurrent(at: now.addingTimeInterval(-idle))
            FocusController.shared.observe(key: nil, idle: idle, app: app)
            return
        }
        FocusController.shared.observe(key: key, idle: idle, app: app)
        // Sans suivi, on n'enregistre rien (les sessions de concentration marchent quand même).
        // Hors des horaires de travail, ou app / site exclu : rien n'est noté.
        let exclusions = Settings.shared.trackingExclusions
        guard Settings.shared.trackTime, Settings.shared.isWorkTime(now), !exclusions.contains(bundleID),
              !(context.domain.map { d in exclusions.contains { d == $0 || d.hasSuffix("." + $0) } } ?? false) else {
            closeCurrent(at: now)
            return
        }

        let next = ActivitySegment(start: now, end: now, bundleID: bundleID, app: name, site: context.site,
                                   title: context.title, domain: context.domain, url: context.url)
        if var seg = current, seg.sameContext(next), now.timeIntervalSince(seg.end) < 30 {
            seg.end = now
            current = seg
        } else {
            closeCurrent(at: now)
            current = next
        }
        dirty = true
    }

    private func closeCurrent(at date: Date) {
        guard var seg = current else { return }
        current = nil
        seg.end = max(seg.start, min(seg.end.addingTimeInterval(5), date))
        guard seg.duration >= 1 else { return }
        if var last = log.segments.last, last.sameContext(seg), last.project == seg.project,
           seg.start.timeIntervalSince(last.end) < 30 {
            last.end = seg.end
            log.segments[log.segments.count - 1] = last
        } else {
            log.segments.append(seg)
        }
        dirty = true
    }

    private func rollOverIfNeeded(_ now: Date) {
        let today = ActivityStore.dayID(now)
        guard today != log.day else { return }
        closeCurrent(at: Calendar.current.startOfDay(for: now))
        save()
        writeSummary()
        log = ActivityStore.load(today)
    }

    func addSession(_ record: FocusRecord) {
        log.sessions.append(record)
        dirty = true
        save()
    }

    func save() {
        var snapshot = log
        if let seg = current { snapshot.segments.append(seg) }
        ActivityStore.save(snapshot)
        dirty = false
        lastSave = Date()
    }

    func writeSummary() {
        lastSummary = Date()
        guard Settings.shared.dailySummary else { return }
        var snapshot = log
        if let seg = current { snapshot.segments.append(seg) }
        guard !snapshot.segments.isEmpty else { return }
        ActivityReport.write(snapshot)
    }

    func eraseHistory() {
        current = nil
        log = DayLog(day: ActivityStore.dayID(Date()))
        ActivityStore.eraseAll()
        NotificationCenter.default.post(name: .activityUpdated, object: nil)
    }

    // MARK: Projets choisis à la main

    /// Attribue (ou retire, avec nil) un projet aux segments d'une période, aujourd'hui ou un autre jour.
    func assign(project: String?, from start: Date, to end: Date, day: String) {
        func apply(_ segs: inout [ActivitySegment]) {
            for i in segs.indices where segs[i].start >= start && segs[i].end <= end { segs[i].project = project }
        }
        if day == log.day {
            closeCurrent(at: Date())
            apply(&log.segments)
            save()
        } else {
            var other = ActivityStore.load(day)
            apply(&other.segments)
            ActivityStore.save(other)
        }
        NotificationCenter.default.post(name: .activityUpdated, object: nil)
    }
}

// MARK: - Statistiques

struct UsageItem: Identifiable {
    let key: ActivityKey
    var time: TimeInterval
    var id: String { key.id }
    var category: ActivityCategory { key.category }
}

/// Bloc de travail détecté automatiquement (comme les « focus sessions » de Rize).
struct FocusBlock {
    let start: Date
    let end: Date
    let workTime: TimeInterval
}

/// Chiffres d'une journée, calculés à partir des segments.
struct DayStats {
    let segments: [ActivitySegment]
    let sessions: [FocusRecord]

    let activeTime: TimeInterval
    let workTime: TimeInterval
    let distractionTime: TimeInterval
    let byCategory: [(category: ActivityCategory, time: TimeInterval)]
    let byItem: [UsageItem]
    let switches: Int
    let blocks: [FocusBlock]
    let focusTime: TimeInterval

    init(log: DayLog, segments: [ActivitySegment]) {
        self.segments = segments
        sessions = log.sessions

        var active: TimeInterval = 0, work: TimeInterval = 0, distraction: TimeInterval = 0
        var categories: [ActivityCategory: TimeInterval] = [:]
        var items: [String: UsageItem] = [:]
        for seg in segments {
            let key = seg.key, category = key.category, d = seg.duration
            active += d
            categories[category, default: 0] += d
            items[key.id, default: UsageItem(key: key, time: 0)].time += d
            switch category.kind {
            case .work: work += d
            case .distraction: distraction += d
            case .neutral: break
            }
        }
        activeTime = active
        workTime = work
        distractionTime = distraction
        byCategory = categories.map { ($0.key, $0.value) }.sorted { $0.time > $1.time }
        byItem = items.values.sorted { $0.time > $1.time }

        // Changements de contexte : passages d'une app (ou d'un site) à une autre.
        var count = 0
        var previous: String?
        for seg in segments where seg.duration >= 3 {
            if let p = previous, p != seg.key.id { count += 1 }
            previous = seg.key.id
        }
        switches = count

        // Blocs de concentration : au moins 15 min de travail, interruptions de moins de 2 min (réglables).
        let minBlock = TimeInterval(Settings.shared.minBlockMinutes * 60)
        let maxBreak = TimeInterval(Settings.shared.interruptionMinutes * 60)
        var found: [FocusBlock] = []
        var blockStart: Date?, blockEnd = Date.distantPast, blockWork: TimeInterval = 0
        var interruption: TimeInterval = 0
        func flush() {
            if let s = blockStart, blockWork >= minBlock { found.append(FocusBlock(start: s, end: blockEnd, workTime: blockWork)) }
            blockStart = nil
            blockWork = 0
            interruption = 0
        }
        for seg in segments {
            if blockStart != nil, seg.start.timeIntervalSince(blockEnd) > maxBreak { flush() }
            if seg.key.category.kind == .work {
                if blockStart == nil { blockStart = seg.start }
                blockWork += seg.duration
                blockEnd = seg.end
                interruption = 0
            } else if blockStart != nil {
                interruption += seg.duration
                if interruption > maxBreak { flush() } else { blockEnd = seg.end }
            }
        }
        flush()
        blocks = found
        focusTime = found.reduce(0) { $0 + $1.workTime }
    }

    /// Score de concentration sur 100 : part du temps passé en concentration,
    /// peu de distractions, peu de changements de contexte.
    var score: Int {
        guard activeTime >= 5 * 60 else { return 0 }
        let focusShare = min(1, focusTime / activeTime)
        let calm = 1 - min(1, distractionTime / activeTime * 2)
        let perHour = Double(switches) / max(activeTime / 3600, 0.25)
        let steadiness = 1 - min(1, max(0, perHour - 10) / 50)
        return Int((100 * (0.6 * focusShare + 0.25 * calm + 0.15 * steadiness)).rounded())
    }

    var switchesPerHour: Int { activeTime < 600 ? 0 : Int((Double(switches) / (activeTime / 3600)).rounded()) }

    var first: Date? { segments.first?.start }
    var last: Date? { segments.last?.end }

    static func format(_ t: TimeInterval) -> String {
        let minutes = Int(t / 60)
        if minutes < 1 { return t > 0 ? "< 1 min" : "0 min" }
        if minutes < 60 { return "\(minutes) min" }
        let h = minutes / 60, m = minutes % 60
        return m == 0 ? "\(h) h" : String(format: "%d h %02d", h, m)
    }

    static let hourFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        return f
    }()
}

// MARK: - Résumé Markdown

/// Résumé de la journée en Markdown, dans le dossier des post-it (sous-dossier « Journal »).
enum ActivityReport {
    static var folder: URL { NotesStorage.folder.appendingPathComponent("Journal", isDirectory: true) }

    static func write(_ log: DayLog) {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent(log.day + ".md")
        try? markdown(log).write(to: url, atomically: true, encoding: .utf8)
    }

    static func markdown(_ log: DayLog) -> String {
        let stats = DayStats(log: log, segments: log.segments)
        let f = DayStats.format
        let h = DayStats.hourFormatter
        var title = log.day
        if let date = ActivityStore.dayFormatter.date(from: log.day) {
            let d = DateFormatter()
            d.locale = Locale(identifier: AppLanguage.isEnglish ? "en_US" : "fr_FR")
            d.dateFormat = AppLanguage.isEnglish ? "EEEE, MMMM d, yyyy" : "EEEE d MMMM yyyy"
            title = d.string(from: date)
        }
        var lines = [
            String(localized: "# Journée du \(title)"), "",
            String(localized: "- **Score de concentration** : \(stats.score)/100"),
            String(localized: "- **Temps actif** : \(f(stats.activeTime))"),
            String(localized: "- **Concentration** : \(f(stats.focusTime)) en \(stats.blocks.count) bloc(s)"),
            String(localized: "- **Distractions** : \(f(stats.distractionTime))"),
            String(localized: "- **Changements de contexte** : \(stats.switches) (\(stats.switchesPerHour) par heure)"),
        ]
        if let first = stats.first, let last = stats.last {
            lines.append(String(localized: "- **Journée** : de \(h.string(from: first)) à \(h.string(from: last))"))
        }
        lines += ["", String(localized: "## Catégories"), "", String(localized: "| Catégorie | Temps |"), "|---|---|"]
        lines += stats.byCategory.map { "| \($0.category.title) | \(f($0.time)) |" }
        lines += ["", String(localized: "## Apps et sites"), "", String(localized: "| App ou site | Catégorie | Temps |"), "|---|---|---|"]
        lines += stats.byItem.prefix(20).map { "| \($0.key.title) | \($0.category.title) | \(f($0.time)) |" }
        let projects = DayStats.byProject(log.segments).filter { $0.time >= 60 }
        if projects.contains(where: { $0.project != nil }) {
            lines += ["", String(localized: "## Projets"), "", String(localized: "| Projet | Client | Temps | Montant |"), "|---|---|---|---|"]
            lines += projects.map { entry in
                let line = BillingLine(project: entry.project, time: entry.time)
                return "| \(entry.project?.name ?? String(localized: "Sans projet")) | \(entry.project?.client ?? "") | \(f(entry.time)) | "
                    + (line.amount > 0 ? Billing.money(line.amount) : "—") + " |"
            }
        }
        if !stats.blocks.isEmpty {
            lines += ["", String(localized: "## Blocs de concentration"), ""]
            lines += stats.blocks.map { "- \(h.string(from: $0.start)) → \(h.string(from: $0.end)) · \(f($0.workTime))" }
        }
        if !log.sessions.isEmpty {
            lines += ["", String(localized: "## Sessions de concentration"), ""]
            lines += log.sessions.map {
                "- [\($0.completed ? "x" : " ")] \(h.string(from: $0.start)) → \(h.string(from: $0.end)) · "
                    + String(localized: "\($0.plannedMinutes) min prévues")
                    + ($0.distractions > 0 ? String(localized: " · \($0.distractions) distraction(s) évitée(s)") : "")
            }
        }
        let entries = DayStats.entries(log.segments, minimum: 120)
        if !entries.isEmpty {
            lines += ["", String(localized: "## Chronologie détaillée"), "", String(localized: "| Heure | Durée | App ou site | Détail | Projet |"), "|---|---|---|---|---|"]
            lines += entries.map { e in
                let detail = (e.domain.map { $0 + " · " } ?? "") + (e.titles.first ?? "")
                return "| \(h.string(from: e.start))–\(h.string(from: e.end)) | \(f(e.duration)) | \(e.key.title) | "
                    + detail.replacingOccurrences(of: "|", with: "/") + " | \(e.project?.name ?? "") |"
            }
        }
        lines += ["", String(localized: "_Généré par Touch Present._"), ""]
        return lines.joined(separator: "\n")
    }
}
