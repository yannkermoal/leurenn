import AppKit
import SwiftUI

// MARK: - Projets

/// Un projet (ou un client) : le temps qui correspond à ses règles lui est compté, et facturé à son taux.
struct Project: Codable, Identifiable, Equatable {
    var id = UUID().uuidString
    var name: String
    var client = ""
    var colorIndex = 0
    /// Taux horaire en euros (0 = non facturé).
    var hourlyRate: Double = 0
    var billable = true
    /// Mots-clés : domaine (« github.com/client »), app (« com.figma.Desktop » ou « Figma »)
    /// ou mot du titre de fenêtre (nom du dossier, du dépôt, du client…).
    var rules: [String] = []
    var archived = false
    /// Dossiers du projet : tous leurs documents lui appartiennent.
    var folders: [String] = []
    /// Corrections faites à la main (voir `ProjectItem.key`) : rattaché ou retiré, quoi que disent les mots.
    var links: [String: Bool] = [:]

    static let colors: [Color] = [
        Color(red: 0.40, green: 0.37, blue: 0.98), Color(red: 0.20, green: 0.78, blue: 0.70),
        Color(red: 0.98, green: 0.62, blue: 0.20), Color(red: 0.93, green: 0.36, blue: 0.62),
        Color(red: 0.26, green: 0.62, blue: 0.98), Color(red: 0.55, green: 0.80, blue: 0.30),
        Color(red: 0.98, green: 0.40, blue: 0.35), Color(red: 0.70, green: 0.50, blue: 0.95),
    ]

    var color: Color { Self.colors[((colorIndex % Self.colors.count) + Self.colors.count) % Self.colors.count] }

    func matches(_ haystack: String) -> Bool {
        rules.contains { rule in
            let r = rule.trimmingCharacters(in: .whitespaces).lowercased()
            return !r.isEmpty && haystack.contains(r)
        }
    }
}

extension Project {
    /// Les champs absents (projets enregistrés par une version précédente) gardent leur valeur par défaut.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(name: try c.decode(String.self, forKey: .name))
        id = try c.decode(String.self, forKey: .id)
        client = try c.decodeIfPresent(String.self, forKey: .client) ?? ""
        colorIndex = try c.decodeIfPresent(Int.self, forKey: .colorIndex) ?? 0
        hourlyRate = try c.decodeIfPresent(Double.self, forKey: .hourlyRate) ?? 0
        billable = try c.decodeIfPresent(Bool.self, forKey: .billable) ?? true
        rules = try c.decodeIfPresent([String].self, forKey: .rules) ?? []
        archived = try c.decodeIfPresent(Bool.self, forKey: .archived) ?? false
        folders = try c.decodeIfPresent([String].self, forKey: .folders) ?? []
        links = try c.decodeIfPresent([String: Bool].self, forKey: .links) ?? [:]
    }
}

/// Liste des projets, enregistrée sur ce Mac (Application Support/Touch Present/Projets.json).
final class ProjectStore: ObservableObject {
    static let shared = ProjectStore()

    @Published var projects: [Project] = [] { didSet { if !loading { save() } } }
    private var loading = false

    private var url: URL { ActivityStore.folder.deletingLastPathComponent().appendingPathComponent("Projets.json") }

    private init() {
        loading = true
        if let data = try? Data(contentsOf: url), let list = try? JSONDecoder().decode([Project].self, from: data) {
            projects = list
        }
        loading = false
    }

    private func save() {
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? encoder.encode(projects) { try? data.write(to: url, options: .atomic) }
        NotificationCenter.default.post(name: .activityUpdated, object: nil)
    }

    var active: [Project] { projects.filter { !$0.archived } }

    func project(id: String?) -> Project? { projects.first { $0.id == id } }

    /// Projet d'un segment : choix fait à la main, sinon première règle qui correspond.
    func project(for seg: ActivitySegment) -> Project? {
        if let chosen = seg.project { return chosen == "-" ? nil : project(id: chosen) }
        return active.first { $0.matches(seg.haystack) }
    }

    @discardableResult
    func add(name: String) -> Project {
        let project = Project(name: name, colorIndex: projects.count)
        projects.append(project)
        return project
    }

    func update(_ project: Project) {
        if let i = projects.firstIndex(where: { $0.id == project.id }) { projects[i] = project }
    }

    func delete(_ id: String) { projects.removeAll { $0.id == id } }

    func setLinks(_ links: [String: Bool], of id: String) {
        if let i = projects.firstIndex(where: { $0.id == id }), projects[i].links != links { projects[i].links = links }
    }

    func addFolders(_ paths: [String], to id: String) {
        guard let i = projects.firstIndex(where: { $0.id == id }) else { return }
        let new = paths.filter { !projects[i].folders.contains($0) }
        if !new.isEmpty { projects[i].folders += new }
    }

    /// Ajoute une règle à un projet (« ce site compte pour ce projet »).
    func addRule(_ rule: String, to id: String) {
        guard let i = projects.firstIndex(where: { $0.id == id }) else { return }
        let r = rule.lowercased()
        if !projects[i].rules.map({ $0.lowercased() }).contains(r) { projects[i].rules.append(rule) }
        // Une même règle ne compte que pour un projet.
        for j in projects.indices where j != i {
            projects[j].rules.removeAll { $0.lowercased() == r }
        }
    }

    /// Nom lisible d'une règle : nom de l'app pour un identifiant d'app, sinon la règle telle quelle.
    static func label(for rule: String) -> String {
        guard !rule.contains("/"), !rule.contains(" "), rule.split(separator: ".").count >= 3 else { return rule }
        if let name = knownApps[rule.lowercased()] { return name }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: rule) else { return rule }
        return FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
    }

    /// Noms des apps vues dans l'historique (identifiant en minuscules → nom).
    private(set) static var knownApps: [String: String] = [:]

    /// Règle proposée pour une app ou un site de la liste.
    static func rule(for key: ActivityKey, domain: String? = nil) -> String {
        if let domain { return domain }
        if let site = key.site { return site.lowercased() }
        knownApps[key.bundleID.lowercased()] = key.app
        return key.bundleID.lowercased()
    }
}

extension ActivitySegment {
    /// Texte dans lequel les règles de projet sont cherchées.
    var haystack: String {
        [app, bundleID, site, url ?? domain, title].compactMap { $0?.lowercased() }.joined(separator: " · ")
    }
}

// MARK: - Entrées de l'historique (comme la chronologie détaillée de Rize)

/// Bloc continu passé dans une même app ou un même site.
struct TimeEntry: Identifiable {
    var id: Date { start }
    let start: Date
    let end: Date
    let key: ActivityKey
    let duration: TimeInterval
    /// Titres de fenêtre les plus longs dans ce bloc.
    let titles: [String]
    let domain: String?
    let project: Project?
    /// Au moins un segment a un projet choisi à la main.
    let manual: Bool
}

extension DayStats {
    /// Regroupe les segments consécutifs d'une même app ou d'un même site (écarts de moins d'une minute).
    static func entries(_ segments: [ActivitySegment], minimum: TimeInterval = 60) -> [TimeEntry] {
        let store = ProjectStore.shared
        var result: [TimeEntry] = []
        var group: [ActivitySegment] = []

        func flush() {
            guard let first = group.first, let last = group.last else { return }
            let total = group.reduce(0) { $0 + $1.duration }
            defer { group = [] }
            guard total >= minimum else { return }
            var titleTime: [String: TimeInterval] = [:]
            var projectTime: [String: TimeInterval] = [:]
            var domains: [String: TimeInterval] = [:]
            for seg in group {
                if let t = seg.title { titleTime[t, default: 0] += seg.duration }
                if let d = seg.domain { domains[d, default: 0] += seg.duration }
                projectTime[store.project(for: seg)?.id ?? "", default: 0] += seg.duration
            }
            let topProject = projectTime.max { $0.value < $1.value }?.key
            result.append(TimeEntry(
                start: first.start, end: last.end, key: first.key, duration: total,
                titles: titleTime.sorted { $0.value > $1.value }.prefix(3).map(\.key),
                domain: domains.max { $0.value < $1.value }?.key,
                project: store.project(id: topProject),
                manual: group.contains { $0.project != nil }))
        }

        for seg in segments {
            if let last = group.last, last.key != seg.key || seg.start.timeIntervalSince(last.end) > 60 { flush() }
            group.append(seg)
        }
        flush()
        return result
    }

    /// Temps par projet (nil = sans projet), du plus long au plus court.
    static func byProject(_ segments: [ActivitySegment]) -> [(project: Project?, time: TimeInterval)] {
        let store = ProjectStore.shared
        var times: [String: TimeInterval] = [:]
        for seg in segments { times[store.project(for: seg)?.id ?? "", default: 0] += seg.duration }
        return times.map { (store.project(id: $0.key), $0.value) }.sorted { $0.time > $1.time }
    }
}

// MARK: - Périodes (historique)

enum PeriodKind: String, CaseIterable, Identifiable {
    case week, month
    var id: String { rawValue }
    var title: String { self == .week ? String(localized: "Semaine") : String(localized: "Mois") }
}

/// Plusieurs journées lues depuis l'historique.
struct PeriodStats {
    let kind: PeriodKind
    let start: Date
    let end: Date
    let days: [(date: Date, log: DayLog, stats: DayStats)]

    init(kind: PeriodKind, offset: Int, today: DayLog, todaySegments: [ActivitySegment]) {
        self.kind = kind
        var cal = Calendar(identifier: .gregorian)
        cal.locale = Locale(identifier: "fr_FR")
        cal.firstWeekday = 2
        let now = Date()
        let component: Calendar.Component = kind == .week ? .weekOfYear : .month
        let base = cal.date(byAdding: component, value: offset, to: now) ?? now
        let interval = cal.dateInterval(of: component, for: base) ?? DateInterval(start: now, duration: 86400)
        start = interval.start
        end = interval.end
        var list: [(Date, DayLog, DayStats)] = []
        var day = interval.start
        let todayID = ActivityStore.dayID(now)
        while day < interval.end && day <= now {
            let id = ActivityStore.dayID(day)
            let log: DayLog
            var segs: [ActivitySegment]
            if id == todayID {
                log = today
                segs = todaySegments
            } else {
                log = ActivityStore.load(id)
                segs = log.segments
            }
            list.append((day, log, DayStats(log: log, segments: segs)))
            day = cal.date(byAdding: .day, value: 1, to: day) ?? interval.end
        }
        days = list
    }

    var segments: [ActivitySegment] { days.flatMap(\.stats.segments) }

    /// Segments des derniers jours (aujourd'hui compris).
    static func lastDays(_ count: Int, today: DayLog, todaySegments: [ActivitySegment]) -> [ActivitySegment] {
        var result = todaySegments
        for back in 1..<count {
            guard let day = Calendar.current.date(byAdding: .day, value: -back, to: Date()) else { continue }
            result = ActivityStore.load(ActivityStore.dayID(day)).segments + result
        }
        return result
    }
    var activeTime: TimeInterval { days.reduce(0) { $0 + $1.stats.activeTime } }
    var focusTime: TimeInterval { days.reduce(0) { $0 + $1.stats.focusTime } }
    var distractionTime: TimeInterval { days.reduce(0) { $0 + $1.stats.distractionTime } }
    var activeDays: Int { days.filter { $0.stats.activeTime >= 300 }.count }

    /// Score moyen, pondéré par le temps actif de chaque jour.
    var score: Int {
        let weighted = days.filter { $0.stats.activeTime >= 300 }
        let total = weighted.reduce(0) { $0 + $1.stats.activeTime }
        guard total > 0 else { return 0 }
        return Int((weighted.reduce(0) { $0 + Double($1.stats.score) * $1.stats.activeTime } / total).rounded())
    }

    var title: String {
        let f = DateFormatter()
        f.locale = Locale(identifier: AppLanguage.isEnglish ? "en_US" : "fr_FR")
        if kind == .month {
            f.dateFormat = "LLLL yyyy"
            return f.string(from: start).capitalized(with: f.locale)
        }
        f.dateFormat = "d MMM"
        let last = end.addingTimeInterval(-1)
        return String(localized: "Semaine du \(f.string(from: start)) au \(f.string(from: last))")
    }
}

// MARK: - Facturation

struct BillingLine: Identifiable {
    var id: String { project?.id ?? "" }
    let project: Project?
    let time: TimeInterval
    var hours: Double { (time / 36).rounded() / 100 }
    var amount: Double {
        guard let p = project, p.billable else { return 0 }
        return hours * p.hourlyRate
    }
}

enum Billing {
    static func lines(_ segments: [ActivitySegment]) -> [BillingLine] {
        DayStats.byProject(segments).map { BillingLine(project: $0.project, time: $0.time) }
    }

    static func money(_ value: Double) -> String {
        let f = NumberFormatter()
        f.numberStyle = .currency
        f.currencyCode = "EUR"
        f.locale = Locale(identifier: "fr_FR")
        f.maximumFractionDigits = value.rounded() == value ? 0 : 2
        return f.string(from: NSNumber(value: value)) ?? "\(value) €"
    }

    static func hours(_ value: Double) -> String { String(format: "%.2f", value).replacingOccurrences(of: ".", with: ",") }

    static var folder: URL { NotesStorage.folder.appendingPathComponent("Facturation", isDirectory: true) }

    /// Écrit la synthèse Markdown et le relevé CSV (une ligne par bloc de travail) de la période.
    @discardableResult
    static func export(_ period: PeriodStats) -> URL {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let day = DateFormatter()
        day.locale = Locale(identifier: "fr_FR")
        day.dateFormat = "yyyy-MM-dd"
        let name = "Facturation \(day.string(from: period.start)) au \(day.string(from: period.end.addingTimeInterval(-1)))"
        let h = DayStats.hourFormatter

        // Relevé détaillé (CSV, séparateur « ; » pour Excel et Numbers en français)
        var csv = [String(localized: "Date;Début;Fin;Projet;Client;App ou site;Détail;Durée (h);Taux (€/h);Montant (€)")]
        for entry in period.days {
            for e in DayStats.entries(entry.stats.segments) {
                guard let p = e.project else { continue }
                let worked = (e.duration / 36).rounded() / 100
                let amount = p.billable ? worked * p.hourlyRate : 0
                let detail = (e.domain ?? e.titles.first ?? "").replacingOccurrences(of: ";", with: ",")
                csv.append([day.string(from: e.start), h.string(from: e.start), h.string(from: e.end),
                            p.name, p.client, e.key.title, detail, hours(worked), hours(p.hourlyRate),
                            hours(amount)].map { $0.replacingOccurrences(of: ";", with: ",") }.joined(separator: ";"))
            }
        }
        let csvURL = folder.appendingPathComponent(name + ".csv")
        try? csv.joined(separator: "\n").write(to: csvURL, atomically: true, encoding: .utf8)

        // Synthèse Markdown
        let lines = Billing.lines(period.segments)
        var md = ["# \(period.title)", "", String(localized: "| Projet | Client | Heures | Taux | Montant |"), "|---|---|---:|---:|---:|"]
        var total = 0.0
        for line in lines {
            let p = line.project
            md.append("| \(p?.name ?? String(localized: "Sans projet")) | \(p?.client ?? "") | \(hours(line.hours)) | "
                      + (p.map { $0.billable && $0.hourlyRate > 0 ? money($0.hourlyRate) + "/h" : "—" } ?? "—")
                      + " | \(line.amount > 0 ? money(line.amount) : "—") |")
            total += line.amount
        }
        md += ["", String(localized: "**Total facturable : \(money(total))**"), ""]
        for project in ProjectStore.shared.active {
            let days = period.days.compactMap { d -> String? in
                let t = DayStats.byProject(d.stats.segments).first { $0.project?.id == project.id }?.time ?? 0
                return t >= 60 ? "| \(day.string(from: d.date)) | \(DayStats.format(t)) |" : nil
            }
            guard !days.isEmpty else { continue }
            md += ["## \(project.name)", "", String(localized: "| Jour | Temps |"), "|---|---|"] + days + [""]
        }
        md.append(String(localized: "_Relevé détaillé : \(name).csv — généré par Touch Present._"))
        let mdURL = folder.appendingPathComponent(name + ".md")
        try? md.joined(separator: "\n").write(to: mdURL, atomically: true, encoding: .utf8)
        return mdURL
    }
}
