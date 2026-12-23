import AppKit
import SwiftUI

/// Un élément qui peut appartenir à un projet : rendez-vous, tâche, réunion, post-it ou document.
struct ProjectItem {
    enum Kind: CaseIterable { case event, task, meeting, document, note }

    let kind: Kind
    /// Identifiant stable, pour retenir une correction faite à la main.
    let key: String
    let title: String
    var date: Date?
    /// Textes où chercher les mots du projet (déjà normalisés), et combien de fois il faut les y trouver.
    var texts: [(text: String, minimum: Int)] = []
    var path: String?
    var event: Agenda.Event?
    /// Projet écrit sur la tâche (« #refonte-site »).
    var tag: String?
    /// Réunion enregistrée pendant ce rendez-vous.
    var during: Agenda.Event?
    var done = false
}

/// Pourquoi un élément est dans un projet : toujours affiché, pour qu'un lien faux se comprenne et se corrige.
enum ProjectReason: Equatable {
    case manual, folder(String), cites(String), during(String)

    var label: String {
        switch self {
        case .manual: return String(localized: "rattaché à la main")
        case .folder(let name): return String(localized: "dossier « \(name) »")
        case .cites(let term): return String(localized: "cite « \(term) »")
        case .during(let title): return String(localized: "pendant « \(title) »")
        }
    }
}

/// Relie aux projets ce que l'app connaît déjà. Tout se calcule sur ce Mac et rien n'est écrit dans vos fichiers.
enum ProjectLinks {
    typealias Term = (shown: String, folded: String)

    // MARK: Mots du projet

    /// Minuscules sans accents, un seul espace entre les mots et un à chaque bout : « crm » se cherche alors comme un
    /// mot entier (« scrm » n'en est pas un).
    static func fold(_ text: String) -> String {
        let plain = text.replacingOccurrences(of: "œ", with: "oe").replacingOccurrences(of: "Œ", with: "oe")
            .folding(options: [.diacriticInsensitive, .caseInsensitive, .widthInsensitive], locale: nil)
        let words = plain.unicodeScalars.split { !$0.properties.isAlphabetic && $0.properties.numericType == nil }
        return words.isEmpty ? "" : " " + words.map { String($0) }.joined(separator: " ") + " "
    }

    /// Le mot (normalisé) apparaît au moins `minimum` fois.
    static func cites(_ text: String, _ term: String, minimum: Int = 1) -> Bool {
        var n = 0, start = text.startIndex
        while let range = text.range(of: term, options: .literal, range: start..<text.endIndex) {
            n += 1
            if n >= minimum { return true }
            // L'espace de fin sert aussi de début au mot suivant.
            start = text.index(before: range.upperBound)
        }
        return false
    }

    /// Ce qui rattache un élément au projet quand il le cite : son nom, son client (s'il n'a pas d'autre projet actif)
    /// et ses mots-clés, à partir de trois lettres. Les règles qui désignent un site ou une app ne valent que pour le temps.
    static func terms(of project: Project, among projects: [Project] = ProjectStore.shared.projects) -> [Term] {
        let client = fold(project.client)
        let alone = !projects.contains { $0.id != project.id && !$0.archived && fold($0.client) == client }
        let words = project.rules.filter { !$0.contains(".") && !$0.contains("/") && !isApp($0) }
        var seen = Set<String>()
        return ([project.name] + (alone ? [project.client] : []) + words)
            .map { (shown: $0.trimmingCharacters(in: .whitespaces), folded: fold($0)) }
            .filter { $0.folded.count >= 5 && seen.insert($0.folded).inserted }
    }

    private static func isApp(_ name: String) -> Bool {
        let name = name.trimmingCharacters(in: .whitespaces)
        return ["/Applications", "/Applications/Utilities", "/System/Applications", "/System/Applications/Utilities"]
            .contains { !name.isEmpty && FileManager.default.fileExists(atPath: "\($0)/\(name).app") }
    }

    /// Le seul projet en cours que ce texte cite ; nil s'il n'en cite aucun, ou plusieurs.
    static func project(citedBy text: String) -> Project? {
        let text = fold(text), all = ProjectStore.shared.projects
        let found = ProjectStore.shared.active.filter { project in terms(of: project, among: all).contains { cites(text, $0.folded) } }
        return found.count == 1 ? found[0] : nil
    }

    // MARK: Rattachement

    /// Rattachement automatique, sans tenir compte d'une correction sur l'élément lui-même.
    private static func automatic(_ item: ProjectItem, _ project: Project, _ terms: [Term]) -> ProjectReason? {
        if item.kind == .document, let path = item.path,
           let folder = project.folders.first(where: { path.hasPrefix($0.hasSuffix("/") ? $0 : $0 + "/") }) {
            return .folder((folder as NSString).lastPathComponent)
        }
        if let tag = item.tag, TaskInfo.sameTag(tag, project.tag) { return .cites("#" + tag) }
        for (text, minimum) in item.texts {
            for term in terms where cites(text, term.folded, minimum: minimum) { return .cites(term.shown) }
        }
        // Le titre d'une réunion ne dit souvent rien (« Réunion Zoom ») : le rendez-vous du moment, si.
        if let event = item.during, reason(Self.item(event), in: project, terms: terms) != nil { return .during(event.title) }
        return nil
    }

    /// Pourquoi l'élément est dans le projet (nil : il n'y est pas). La correction faite à la main l'emporte toujours.
    static func reason(_ item: ProjectItem, in project: Project, terms: [Term]) -> ProjectReason? {
        switch project.links[item.key] {
        case false?: return nil
        case true?: return automatic(item, project, terms) ?? .manual
        case nil: return automatic(item, project, terms)
        }
    }

    /// Le projet, une fois l'élément rattaché ou retiré à la main. Une correction devenue inutile n'est pas gardée.
    static func corrected(_ project: Project, _ item: ProjectItem, linked: Bool, terms: [Term]) -> Project {
        var project = project
        project.links[item.key] = nil
        if (reason(item, in: project, terms: terms) != nil) != linked { project.links[item.key] = linked }
        return project
    }

    // MARK: Éléments

    static func item(_ event: Agenda.Event) -> ProjectItem {
        // Une série garde le même identifiant : corriger un rendez-vous corrige aussi les suivants.
        ProjectItem(kind: .event, key: "event:" + event.id, title: event.title, date: event.start,
                    texts: [(fold(event.title), 1), (fold(event.calendar), 1), (fold(event.place), 1)], event: event)
    }

    static func item(task text: String, done: Bool) -> ProjectItem {
        let info = TaskInfo(text: text)
        return ProjectItem(kind: .task, key: "task:" + info.title, title: info.title, date: info.day,
                           texts: [(fold(info.title + " " + (info.tag ?? "")), 1)], tag: info.tag, done: done)
    }

    static func item(note url: URL, title: String, text: String) -> ProjectItem {
        ProjectItem(kind: .note, key: "note:" + url.lastPathComponent.precomposedStringWithCanonicalMapping, title: title,
                    date: modified(url), texts: [(fold(text), 1)], path: url.path)
    }

    /// Un compte rendu : son titre et son résumé comptent dès la première mention ; la transcription, à partir de trois
    /// (on parle de tout dans une réunion).
    static func item(meeting url: URL, content: String, events: [Agenda.Event]) -> ProjectItem {
        let file = PostItFile(content: content), body = file.text
        let title = body.components(separatedBy: .newlines).first { $0.hasPrefix("# ") }.map { String($0.dropFirst(2)) }
            ?? url.deletingPathExtension().lastPathComponent
        let parts = body.components(separatedBy: "\n## Transcription")
        let started = file["date"].flatMap { ISO8601DateFormatter().date(from: $0) }
        // Commencée jusqu'à 10 minutes avant le rendez-vous, ou pendant ; le plus proche s'il y en a deux.
        let during = started.flatMap { start in
            events.filter { !$0.allDay && start >= $0.start.addingTimeInterval(-600) && start < $0.end }
                .min { abs($0.start.timeIntervalSince(start)) < abs($1.start.timeIntervalSince(start)) }
        }
        return ProjectItem(kind: .meeting, key: "meeting:" + url.lastPathComponent.precomposedStringWithCanonicalMapping, title: title,
                           date: started ?? modified(url),
                           texts: [(fold(parts[0]), 1), (fold(parts.dropFirst().joined(separator: " ")), 3)],
                           path: url.path, during: during)
    }

    /// `named` : chemin sous la racine de la bibliothèque, où un nom de dossier ou de fichier peut citer le projet.
    static func item(document path: String, named: String) -> ProjectItem {
        ProjectItem(kind: .document, key: "doc:" + path.precomposedStringWithCanonicalMapping, title: (path as NSString).lastPathComponent,
                    date: modified(URL(fileURLWithPath: path)), texts: [(fold((named as NSString).deletingPathExtension), 1)], path: path)
    }

    private static func modified(_ url: URL) -> Date? {
        (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
    }

    // MARK: Dossiers

    /// Documents de travail montrés sur la page d'un projet (pas les fichiers de code ni les ressources d'une app).
    static let documentTypes: Set<String> = [
        "pdf", "md", "markdown", "txt", "rtf", "doc", "docx", "odt", "pages", "xls", "xlsx", "ods", "csv", "numbers", "ppt", "pptx", "odp",
        "key", "gdoc", "gsheet", "gslides", "png", "jpg", "jpeg", "heic", "webp", "svg", "fig", "sketch", "drawio", "excalidraw", "epub",
    ]

    /// Les documents d'un dossier. Un dossier immense ne bloque rien : au bout de `budget` secondes, la liste est partielle.
    static func documents(in folder: String, budget: TimeInterval = 2.5) -> (paths: [String], partial: Bool) {
        let end = Date().addingTimeInterval(budget)
        guard let walker = FileManager.default.enumerator(at: URL(fileURLWithPath: folder, isDirectory: true), includingPropertiesForKeys: nil,
                                                          options: [.skipsHiddenFiles, .skipsPackageDescendants, .producesRelativePathURLs])
        else { return ([], false) }
        var found: [String] = []
        for case let url as URL in walker {
            if found.count >= 5000 || Date() > end { return (found, true) }
            if LibraryStore.skippedFolders.contains(url.lastPathComponent) { walker.skipDescendants(); continue }
            if documentTypes.contains(url.pathExtension.lowercased()) { found.append(folder + "/" + url.relativePath) }
        }
        return (found, false)
    }

    /// Fait choisir des dossiers et renvoie leurs chemins.
    static func chooseFolders(for name: String) -> [String] {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = true
        panel.prompt = String(localized: "Ajouter")
        panel.message = name.isEmpty ? String(localized: "Choisissez les dossiers du projet.") : String(localized: "Choisissez les dossiers du projet « \(name) ».")
        AppFront.activate()
        return panel.runModal() == .OK ? panel.urls.map(\.path) : []
    }
}

/// La page d'un projet : tout ce qui peut lui appartenir, lu hors du fil principal, et ce qui lui est rattaché.
struct ProjectPage {
    let project: Project
    var terms: [ProjectLinks.Term] = []
    var items: [ProjectItem] = []
    /// Raison du rattachement de chaque élément du projet, par identifiant.
    var reasons: [String: ProjectReason] = [:]
    /// Temps passé sur les 7 et les 30 derniers jours.
    var week: TimeInterval = 0
    var month: TimeInterval = 0
    /// Un dossier était trop grand pour être lu en entier.
    var partial = false
    var loaded = false

    var linked: [ProjectItem] { items.filter { reasons[$0.key] != nil } }
    var others: [ProjectItem] { items.filter { reasons[$0.key] == nil } }

    /// Ce qui se lit sur le fil principal, avant de passer en arrière-plan.
    struct Input {
        let projects = ProjectStore.shared.projects
        let tasks: [TodoItem]
        let notes = PostItController.shared.notes.filter { !$0.isEmpty }.map { (url: $0.url, title: $0.headline, text: $0.text) }
        let libraries = LibraryStore.shared.enabled
        let today = ActivityTracker.shared.log
        let segments = ActivityTracker.shared.segments

        init() {
            TodoStore.shared.refresh()
            tasks = TodoStore.shared.items
        }
    }

    /// Jours de rendez-vous lus : passés, pour reconnaître les réunions enregistrées ; à venir, pour le prochain.
    static let pastDays = 90.0, nextDays = 60.0

    static func read(_ project: Project, _ input: Input, now: Date = Date()) -> ProjectPage {
        var page = ProjectPage(project: project)
        page.terms = ProjectLinks.terms(of: project, among: input.projects)

        let events = Agenda.shared.read(from: now.addingTimeInterval(-pastDays * 86400), to: now.addingTimeInterval(nextDays * 86400))
        // D'une série, le prochain rendez-vous seulement.
        var series = Set<String>()
        page.items = events.filter { $0.end > now && series.insert($0.id).inserted }.map(ProjectLinks.item)
        var texts = Set<String>()
        page.items += input.tasks.map { ProjectLinks.item(task: $0.text, done: $0.done) }.filter { !$0.done && texts.insert($0.key).inserted }

        let reports = (try? FileManager.default.contentsOfDirectory(at: MeetingRecorder.notesFolder, includingPropertiesForKeys: nil)) ?? []
        page.items += reports.filter { $0.pathExtension.lowercased() == "md" }.compactMap { url in
            (try? String(contentsOf: url, encoding: .utf8)).map { ProjectLinks.item(meeting: url, content: $0, events: events) }
        }

        // Les dossiers du projet, puis les bibliothèques. Les réunions, les post-it et les tâches ont déjà leur place.
        let placed = [MeetingRecorder.notesFolder.path + "/", NotesStorage.postItFolder.path + "/", NotesStorage.todoFile.path]
        var seen = Set<String>()
        func add(_ path: String, named: String) {
            guard !placed.contains(where: path.hasPrefix), seen.insert(path).inserted else { return }
            page.items.append(ProjectLinks.item(document: path, named: named))
        }
        for folder in project.folders {
            let (paths, partial) = ProjectLinks.documents(in: folder)
            paths.forEach { add($0, named: ($0 as NSString).lastPathComponent) }
            page.partial = page.partial || partial
        }
        for library in input.libraries {
            LibraryStore.shared.indexedFiles(library.id).forEach { add($0, named: String($0.dropFirst(library.path.count))) }
        }
        page.items += input.notes.map { ProjectLinks.item(note: $0.url, title: $0.title, text: $0.text) }

        let active = input.projects.filter { !$0.archived }
        for seg in PeriodStats.lastDays(30, today: input.today, todaySegments: input.segments)
        where (seg.project ?? active.first { $0.matches(seg.haystack) }?.id) == project.id {
            page.month += seg.duration
            if seg.start > now.addingTimeInterval(-7 * 86400) { page.week += seg.duration }
        }
        page.link()
        page.loaded = true
        return page
    }

    /// Cherche ce qui appartient au projet.
    private mutating func link() {
        reasons = [:]
        for item in items { reasons[item.key] = ProjectLinks.reason(item, in: project, terms: terms) }
    }

    /// La même page après une correction : elle peut en entraîner d'autres (la réunion d'un rendez-vous retiré).
    func corrected(_ item: ProjectItem, linked: Bool) -> ProjectPage {
        var page = ProjectPage(project: ProjectLinks.corrected(project, item, linked: linked, terms: terms), terms: terms, items: items,
                               week: week, month: month, partial: partial, loaded: loaded)
        page.link()
        return page
    }
}
