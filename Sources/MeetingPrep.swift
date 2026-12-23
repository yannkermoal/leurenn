import AppKit
import SwiftUI

/// Avant un rendez-vous : ce qui s'est dit la dernière fois, les tâches encore ouvertes et les documents récents.
/// Tout vient de ce que l'app relie déjà aux projets ; rien ne quitte le Mac.
struct MeetingPrep {
    let event: Agenda.Event
    /// Le projet du rendez-vous, s'il en cite un.
    var project: Project?
    var last: ProjectItem?
    /// Points à retenir du dernier compte rendu : décisions et actions, sinon le début du résumé.
    var points: [String] = []
    var tasks: [ProjectItem] = []
    var documents: [ProjectItem] = []
    var notes: [ProjectItem] = []
    /// De quoi interroger l'IA sur ce rendez-vous.
    var brief: ProjectBrief?

    var isUseful: Bool { last != nil || !tasks.isEmpty || !documents.isEmpty || !notes.isEmpty }

    static var enabled: Bool { UserDefaults.standard.object(forKey: "meetingPrep") as? Bool ?? true }
    static var lead: Int { let n = UserDefaults.standard.integer(forKey: "meetingPrepLead"); return n > 0 ? n : 10 }

    /// Mots de titres de rendez-vous qui ne disent rien du sujet.
    private static let generic: Set<String> = ["reunion", "point", "rendez", "vous", "appel", "call", "meeting", "weekly", "hebdo", "hebdomadaire", "daily", "sync", "visio",
                                               "dejeuner", "diner", "lunch", "dinner", "coffee", "cafe", "entretien", "interview", "presentation", "atelier", "workshop",
                                               "review", "revue", "suivi", "equipe", "team", "avec", "with", "projet", "project", "mensuel", "monthly", "pour", "demo", "kickoff"]

    /// Mots propres d'un titre : ceux qui portent une majuscule et disent de qui ou de quoi il s'agit.
    static func subjects(_ title: String) -> [String] {
        title.components(separatedBy: CharacterSet.alphanumerics.inverted).filter {
            $0.count >= 4 && $0.first!.isUppercase && !generic.contains(ProjectLinks.fold($0).trimmingCharacters(in: .whitespaces))
        }
    }

    /// Hors du fil principal.
    static func read(_ event: Agenda.Event, _ input: ProjectPage.Input, now: Date = Date()) -> MeetingPrep {
        var prep = MeetingPrep(event: event)
        let item = ProjectLinks.item(event)
        prep.project = input.projects.first { !$0.archived && ProjectLinks.reason(item, in: $0, terms: ProjectLinks.terms(of: $0, among: input.projects)) != nil }
        // Sans projet, le titre du rendez-vous en tient lieu.
        let subjects = subjects(event.title)
        let page = ProjectPage.read(prep.project ?? Project(name: event.title, rules: subjects), input, now: now)
        var linked = page.linked
        if prep.project == nil, subjects.isEmpty { linked = linked.filter { $0.during.map { same($0, event) } ?? false } }
        func recent(_ a: ProjectItem, _ b: ProjectItem) -> Bool { (a.date ?? .distantPast) > (b.date ?? .distantPast) }
        let past = linked.filter { $0.kind == .meeting && ($0.date ?? .distantFuture) < now }.sorted(by: recent)
        prep.last = past.first { $0.during.map { same($0, event) } ?? false } ?? past.first
        if let path = prep.last?.path, let content = try? String(contentsOfFile: path, encoding: .utf8) { prep.points = points(PostItFile(content: content).text) }
        prep.tasks = linked.filter { $0.kind == .task }
        let month = now.addingTimeInterval(-30 * 86400)
        prep.documents = Array(linked.filter { $0.kind == .document && ($0.date ?? .distantPast) > month }.sorted(by: recent).prefix(5))
        prep.notes = Array(linked.filter { $0.kind == .note }.sorted(by: recent).prefix(3))
        if prep.isUseful { prep.brief = ProjectBrief.read(page, now: now) }
        return prep
    }

    /// La même série (même identifiant) ou un rendez-vous du même nom.
    private static func same(_ a: Agenda.Event, _ b: Agenda.Event) -> Bool {
        a.id == b.id || ProjectLinks.fold(a.title) == ProjectLinks.fold(b.title)
    }

    /// Décisions et actions d'un compte rendu (5 au plus), sinon ses premières phrases.
    static func points(_ body: String) -> [String] {
        let lines = body.components(separatedBy: "\n## Transcription")[0].components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
        func bullet(_ line: String) -> String? {
            guard let r = line.range(of: #"^(?:[-*•]|\d+[.)])\s+(?:\[[ xX]\]\s+)?"#, options: .regularExpression) else { return nil }
            let text = line[r.upperBound...].replacingOccurrences(of: "**", with: "").trimmingCharacters(in: .whitespaces)
            return ["aucun", "none", "n/a"].contains { text.lowercased().hasPrefix($0) } || text.isEmpty ? nil : text
        }
        var wanted = false, found: [String] = [], prose: [String] = []
        for line in lines {
            if line.hasPrefix("#") || (line.hasPrefix("**") && line.hasSuffix("**")) {
                let head = ProjectLinks.fold(line)
                wanted = head.contains(" decision") || head.contains(" action") || head.contains(" next step")
            } else if wanted, let text = bullet(line) { found.append(text) }
            else if !line.isEmpty { prose.append(bullet(line) ?? line) }
        }
        return Array((found.isEmpty ? Array(prose.prefix(3)) : found).prefix(5)).map { $0.count > 160 ? $0.prefix(157) + "…" : $0 }
    }

    /// « Dernière réunion mardi 15 décembre · 3 tâches ouvertes · 2 documents récents ».
    var summary: String {
        let locale = Locale(identifier: AppLanguage.isEnglish ? "en_US" : "fr_FR")
        return [last?.date.map { String(localized: "Dernière réunion : \($0.formatted(.dateTime.weekday(.wide).day().month(.wide).locale(locale)))") },
                tasks.isEmpty ? nil : tasks.count == 1 ? String(localized: "1 tâche ouverte") : String(localized: "\(tasks.count) tâches ouvertes"),
                documents.isEmpty ? nil : documents.count == 1 ? String(localized: "1 document récent") : String(localized: "\(documents.count) documents récents")]
            .compactMap { $0 }.joined(separator: " · ")
    }
}

/// Propose la fiche quelques minutes avant un rendez-vous, une seule fois, et seulement si elle a quelque chose à montrer.
final class MeetingPrepWatcher {
    static let shared = MeetingPrepWatcher()
    private var timer: Timer?
    private var seen = Set<String>()

    func start() {
        guard timer == nil else { return }
        let timer = Timer(timeInterval: 60, repeats: true) { [weak self] _ in self?.check() }
        timer.tolerance = 10
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    /// Le rendez-vous à annoncer maintenant, parmi ceux qui viennent.
    static func due(_ events: [Agenda.Event], now: Date, lead: Int, seen: Set<String>) -> Agenda.Event? {
        events.first { !$0.allDay && $0.start > now && $0.start <= now.addingTimeInterval(Double(lead) * 60) && !seen.contains(key($0)) }
    }

    static func key(_ event: Agenda.Event) -> String { "\(event.id):\(Int(event.start.timeIntervalSince1970))" }

    private func check() {
        // Jamais pendant une présentation : la fiche s'afficherait devant le public.
        guard MeetingPrep.enabled, Agenda.access == .granted, !SlideShow.shared.isOn, !DemoMode.shared.isOn, !ScreenShareWatcher.shared.isSharing else { return }
        let seen = seen, lead = MeetingPrep.lead
        DispatchQueue.global(qos: .utility).async {
            let now = Date()
            guard let event = Self.due(Agenda.shared.read(from: now, to: now.addingTimeInterval(Double(lead) * 60)), now: now, lead: lead, seen: seen) else { return }
            DispatchQueue.main.async {
                guard self.seen.insert(Self.key(event)).inserted else { return }
                let input = ProjectPage.Input()
                DispatchQueue.global(qos: .utility).async {
                    let prep = MeetingPrep.read(event, input)
                    if prep.isUseful { DispatchQueue.main.async { Self.announce(prep) } }
                }
            }
        }
    }

    static func announce(_ prep: MeetingPrep) {
        let title = Agenda.soon(prep.event).map { "\(prep.event.title) · \($0)" } ?? prep.event.title
        Toast.show(icon: "calendar", title: title, message: prep.summary,
                   primary: (String(localized: "Voir la fiche"), { LauncherController.shared.show(prep: prep.event) }),
                   secondary: prep.event.call.map { call in (String(localized: "Rejoindre"), { NSWorkspace.shared.open(call) }) }, autoHide: 25)
    }
}
