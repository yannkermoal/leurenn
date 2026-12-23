import AppKit

/// Ce que l'IA lit pour répondre sur un projet : une fiche (rendez-vous, temps, documents), les tâches ouvertes, puis les
/// comptes rendus, post-it et extraits de documents qui répondent le mieux à la question. Lu hors du fil principal, une fois ;
/// les questions de suivi y puisent encore. Rien ne part tant qu'une question n'est pas posée.
struct ProjectBrief {
    struct Part {
        let hit: PassageHit
        let kind: ProjectItem.Kind
        let date: Date?
        /// Texte complet, pour y chercher les mots de la question.
        let full: String
    }

    let project: Project
    /// Toujours envoyés : la fiche du projet, et ses tâches s'il y en a.
    private(set) var always: [PassageHit] = []
    private(set) var parts: [Part] = []
    /// Documents du projet déjà indexés par une bibliothèque : la recherche y trouve les meilleurs passages.
    private(set) var indexed: Set<String> = []

    /// Répondre avec les projets (Réglages › IA).
    static var enabled: Bool { UserDefaults.standard.object(forKey: "answerProjects") as? Bool ?? true }

    static let notePlace = "Post-it"
    static let calendarApp = "/System/Applications/Calendar.app"

    static func read(_ page: ProjectPage, now: Date = Date()) -> ProjectBrief {
        var brief = ProjectBrief(project: page.project), next: Int64 = -1
        func hit(_ path: String, _ title: String, _ text: String, page: Int = 0, place: String) -> PassageHit {
            defer { next -= 1 }
            return PassageHit(id: next, libraryID: UUID(), path: path, page: page, title: title, snippet: String(text.prefix(200)),
                              own: .init(text: text, place: place))
        }
        let linked = page.linked
        func of(_ kind: ProjectItem.Kind) -> [ProjectItem] { linked.filter { $0.kind == kind } }
        func recent(_ a: ProjectItem, _ b: ProjectItem) -> Bool { (a.date ?? .distantPast) > (b.date ?? .distantPast) }

        let events = of(.event).sorted { ($0.date ?? .distantFuture) < ($1.date ?? .distantFuture) }
        let meetings = of(.meeting).sorted(by: recent), notes = of(.note).sorted(by: recent), documents = of(.document).sorted(by: recent)
        var card = ["Projet : \(page.project.name)"]
        if !page.project.client.isEmpty { card.append("Client : \(page.project.client)") }
        card.append("Date du jour : \(day(now))")
        card.append("Temps passé : \(DayStats.format(page.week)) sur 7 jours, \(DayStats.format(page.month)) sur 30 jours")
        func list(_ title: String, _ items: [ProjectItem], _ limit: Int, _ line: (ProjectItem) -> String) {
            guard !items.isEmpty else { card.append("\(title) : aucun"); return }
            card.append("\(title) (\(items.count)) :\n" + items.prefix(limit).map { "- " + line($0) }.joined(separator: "\n"))
        }
        list("Prochains rendez-vous", events, 8) { item in
            [item.event.map { "\(day($0.start)), \(Agenda.hours($0))" }, item.title, item.event?.place].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
        }
        list("Comptes rendus de réunion", meetings, 12) { [$0.date.map(day), $0.title].compactMap { $0 }.joined(separator: " · ") }
        list("Documents, du plus récent au plus ancien", documents, 25) { [$0.title, $0.date.map { "modifié le \(day($0))" }].compactMap { $0 }.joined(separator: " · ") }
        brief.always.append(hit(calendarApp, String(localized: "Fiche du projet « \(page.project.name) »"), card.joined(separator: "\n"), place: String(localized: "Agenda, temps passé et documents")))

        let tasks = of(.task)
        if !tasks.isEmpty {
            brief.always.append(hit(NotesStorage.todoFile.path, String(localized: "Tâches ouvertes"),
                                    "Tâches ouvertes (\(tasks.count)) :\n" + tasks.prefix(60).map { task in "- " + task.title + (task.date.map { " (échéance : \(day($0)))" } ?? "") }.joined(separator: "\n"), place: NotesStorage.todoFile.lastPathComponent))
        }
        for item in meetings.prefix(20) {
            guard let path = item.path, let content = try? String(contentsOfFile: path, encoding: .utf8) else { continue }
            let body = PostItFile(content: content).text, pieces = body.components(separatedBy: "\n## Transcription")
            let summary = pieces[0].trimmingCharacters(in: .whitespacesAndNewlines)
            let title = [item.title, item.date.map(day)].compactMap { $0 }.joined(separator: ", ")
            // Sans résumé, le début de la transcription.
            let text = summary.components(separatedBy: "\n").count > 2 || pieces.count == 1 ? summary : summary + "\n" + pieces[1]
            brief.parts.append(Part(hit: hit(path, title, String(text.prefix(3500)), place: (path as NSString).lastPathComponent), kind: .meeting, date: item.date, full: body))
        }
        for item in notes.prefix(30) {
            guard let path = item.path, let content = try? String(contentsOfFile: path, encoding: .utf8) else { continue }
            let body = PostItFile(content: content).text
            brief.parts.append(Part(hit: hit(path, item.title, String(body.prefix(2000)), place: notePlace), kind: .note, date: item.date, full: body))
        }
        // Les documents hors des bibliothèques sont lus ici, les plus récents d'abord, sans y passer plus de deux secondes.
        let known = Set(LibraryStore.shared.enabled.flatMap { LibraryStore.shared.indexedFiles($0.id) })
        brief.indexed = Set(documents.compactMap(\.path)).intersection(known)
        let readable: Set<String> = ["pdf", "md", "markdown", "mdx", "txt", "html", "htm", "csv"], end = Date().addingTimeInterval(2)
        for item in documents.filter({ $0.path.map { !known.contains($0) && readable.contains(($0 as NSString).pathExtension.lowercased()) } ?? false }).prefix(12) where Date() < end {
            let url = URL(fileURLWithPath: item.path!)
            guard (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize).map({ $0 < 20_000_000 }) ?? false else { continue }
            for piece in LibraryStore.passages(of: url).prefix(60) {
                brief.parts.append(Part(hit: hit(url.path, piece.title, String(piece.body.prefix(2000)), page: piece.page, place: url.lastPathComponent),
                                        kind: .document, date: item.date, full: piece.title + "\n" + piece.body))
            }
        }
        return brief
    }

    private static func day(_ date: Date) -> String {
        date.formatted(.dateTime.weekday(.wide).day().month(.wide).year().locale(Locale(identifier: AppLanguage.isEnglish ? "en_US" : "fr_FR")))
    }

    // MARK: Choix pour une question

    /// Les passages à envoyer avec la question, du plus utile au moins utile. `sent` : déjà envoyés dans la conversation.
    func passages(for question: String, sent: Set<Int64> = [], limit: Int = ClaudeConfig.provider == .local ? 14_000 : 48_000, now: Date = Date()) -> [PassageHit] {
        // Le nom du projet est partout : il ne départage rien.
        let own = LibraryStore.terms(of: project.name + " " + project.client + " projet project")
        let words = LibraryStore.terms(of: question).filter { !own.contains($0) }
        func score(_ part: Part) -> Double {
            let age = max(0, now.timeIntervalSince(part.date ?? .distantPast)) / 86400
            return 3 * LibraryStore.coverage(of: words, in: part.full) + 1 / (1 + age / 14)
        }
        var chosen = always
        for (kind, count) in [(ProjectItem.Kind.meeting, 4), (.note, 3), (.document, 4)] {
            let ranked = parts.filter { $0.kind == kind }.map { ($0, score($0)) }.sorted { $0.1 > $1.1 }
            // Un document ne part que s'il parle de la question, ou, pour un point général, s'il vient de changer.
            let kept = kind != .document ? ranked : words.isEmpty ? ranked.filter { $0.1 > 0.3 } : ranked.filter { $0.1 >= 1 }
            chosen += kept.prefix(words.isEmpty && kind == .document ? 2 : count).flatMap { excerpts($0.0, words) }
        }
        if !indexed.isEmpty, !words.isEmpty {
            chosen += LibraryStore.shared.search(words.joined(separator: " "), limit: 60).filter { indexed.contains($0.path) }.prefix(6)
        }
        var total = 0
        return chosen.filter { hit in
            guard !sent.contains(hit.id) else { return false }
            total += hit.own?.text.count ?? 1800
            return total <= limit
        }
    }

    /// Un mot de la question n'est que dans la transcription : le passage où il apparaît suit le résumé, avec un
    /// identifiant à lui, pour qu'une question de suivi puisse encore l'apporter.
    private func excerpts(_ part: Part, _ words: [String]) -> [PassageHit] {
        guard part.kind == .meeting, let own = part.hit.own else { return [part.hit] }
        let missing = words.filter { LibraryStore.coverage(of: [$0], in: own.text) == 0 }
        let lines = part.full.components(separatedBy: "\n")
        guard let word = missing.first(where: { LibraryStore.coverage(of: [$0], in: part.full) > 0 }),
              let place = lines.firstIndex(where: { LibraryStore.coverage(of: [word], in: $0) > 0 }) else { return [part.hit] }
        let text = String(lines[max(0, place - 4)...min(lines.count - 1, place + 10)].joined(separator: "\n").prefix(1800))
        return [part.hit, PassageHit(id: part.hit.id * 1_000_000 - Int64(place) - 1, libraryID: part.hit.libraryID, path: part.hit.path, page: 0,
                                     title: String(localized: "\(part.hit.title) (transcription)"), snippet: String(text.prefix(200)), own: .init(text: text, place: own.place))]
    }

    // MARK: Reconnaître un projet dans une question

    /// Le projet actif cité par une question (« où en est le projet Durand ? ») ; nil si le texte n'est que son nom, ou
    /// si deux projets sont cités.
    static func project(in text: String, among projects: [Project] = ProjectStore.shared.active) -> Project? {
        guard enabled else { return nil }
        let folded = ProjectLinks.fold(text)
        let found = projects.compactMap { project -> (Project, String)? in
            ([project.name, project.client].map(ProjectLinks.fold).filter { $0.count >= 4 && ProjectLinks.cites(folded, $0) }.max { $0.count < $1.count }).map { (project, $0) }
        }
        // « Refonte Durand » l'emporte sur « Durand », contenu dedans.
        let longest = found.filter { one in !found.contains { $0.1.count > one.1.count && $0.1.contains(one.1) } }
        guard longest.count == 1, let (project, name) = longest.first,
              folded.split(separator: " ").count >= name.split(separator: " ").count + 2 else { return nil }
        return project
    }

    /// Ce qui précède la question envoyée : de quoi elle parle, et comment s'appuyer sur les passages.
    static func rule(_ project: Project) -> String {
        """
        Cette question porte sur mon projet « \(project.name) ». Les passages viennent de ses rendez-vous, tâches, comptes \
        rendus, post-it et documents. Appuie-toi seulement sur eux, le plus récent l'emporte, et cite-les. Distingue ce qui est fait, ce \
        qui est en cours et ce qui reste à faire. Si une information manque, dis-le au lieu de la supposer.

        Question :
        """.inAppLanguage + " "
    }
}
