import Foundation
import Observation

/// Un post-it ouvert dans l'app.
struct Note: Identifiable, Equatable {
    let url: URL
    var file: PostItFile
    var date: Date
    /// Texte présent sur le disque à la dernière lecture : sert à voir s'il a changé ailleurs.
    var base: String?

    var id: String { url.lastPathComponent }
    var headline: String { file.headline.isEmpty ? String(localized: "Post-it vide") : file.headline }
    /// La suite du texte, pour la liste.
    var excerpt: String {
        let lines = file.text.components(separatedBy: .newlines)
            .filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty && !SlideParser.isSeparator($0)
                && SlideParser.speakerNote($0.trimmingCharacters(in: .whitespaces)) == nil }
        return lines.dropFirst().prefix(3).map { PostItFile.headline(of: $0) }.joined(separator: " · ")
    }
    var slideCount: Int { SlideParser.parse(file.text).count }
}

/// Une tâche affichée. `id` reste stable pendant les animations de la liste.
struct TaskItem: Identifiable, Equatable {
    let id = UUID()
    var line: TaskLine { didSet { if line.text != oldValue.text { info = line.info } } }
    /// Échéance, projet et priorité, lus une fois.
    private(set) var info: TaskInfo

    init(line: TaskLine) {
        self.line = line
        info = line.info
    }
}

/// Le carnet : post-it et tâches du dossier choisi.
@MainActor
@Observable
final class Notebook {
    static let shared = Notebook(inbox: .app)

    private(set) var folder: NoteFolder
    private(set) var notes: [Note] = []
    private(set) var tasks: [TaskItem] = []
    private(set) var pending = 0
    /// Projets du Mac relié, gardés pour montrer leur nom et leur couleur loin de lui.
    private(set) var projects: [ProjectTag]
    /// Le dossier a été lu au moins une fois : une liste vide l'est vraiment.
    private(set) var isLoaded = false
    /// Le dernier geste sur les tâches, annulable quelques secondes.
    private(set) var undo: Undo?

    struct Undo: Identifiable, Equatable {
        let id = UUID()
        let message: String
        let before: [TaskLine], after: [TaskLine]
    }
    /// Message à montrer quand le dossier ou un fichier ne répond pas.
    var problem: String?
    private var saves: [String: Task<Void, Never>] = [:]
    /// Post-it dont la dernière frappe n'est pas encore sur le disque.
    private var dirty: Set<String> = []
    /// Post-it affiché en grand : il reste ouvert même si son fichier disparaît ailleurs.
    var openNote: String?
    /// Avance à chaque écriture : une lecture commencée avant n'est plus à jour.
    private(set) var revision = 0

    /// Idées venues de Siri ou du menu Partager, pas encore dans le carnet.
    private let inbox: IdeaInbox?
    private var collecting: Task<Int, Never>?

    private static let bookmarkKey = "notesFolderBookmark", projectsKey = "macProjects"

    init(folder: NoteFolder? = nil, inbox: IdeaInbox? = nil) {
        self.folder = folder ?? Self.savedFolder() ?? Self.local
        self.inbox = inbox
        projects = UserDefaults.standard.data(forKey: Self.projectsKey).flatMap { try? JSONDecoder().decode([ProjectTag].self, from: $0) } ?? []
    }

    static var local: NoteFolder { NoteFolder(root: .documentsDirectory) }

    var remaining: Int { tasks.filter { !$0.line.done }.count }
    /// En retard, et pour aujourd'hui.
    var due: (late: Int, today: Int) { TaskBoard.due(tasks.map(\.line)) }

    /// Les projets du Mac, puis ceux que seules les tâches connaissent.
    var taskProjects: [ProjectTag] {
        var known = projects
        for tag in tasks.compactMap(\.info.tag) where !known.contains(where: { TaskInfo.sameTag($0.tag, tag) }) { known.append(ProjectTag(name: tag, tag: tag, color: "")) }
        return known
    }

    func project(_ tag: String?) -> ProjectTag? { tag.flatMap { tag in taskProjects.first { TaskInfo.sameTag($0.tag, tag) } } }

    func know(_ projects: [ProjectTag]) {
        guard projects != self.projects else { return }
        self.projects = projects
        UserDefaults.standard.set(try? JSONEncoder().encode(projects), forKey: Self.projectsKey)
    }

    // MARK: Dossier

    private static func savedFolder() -> NoteFolder? {
        guard let data = UserDefaults.standard.data(forKey: bookmarkKey) else { return nil }
        var stale = false
        guard let url = try? URL(resolvingBookmarkData: data, bookmarkDataIsStale: &stale) else { return nil }
        if stale, url.startAccessingSecurityScopedResource() {
            defer { url.stopAccessingSecurityScopedResource() }
            if let fresh = try? url.bookmarkData() { UserDefaults.standard.set(fresh, forKey: bookmarkKey) }
        }
        return NoteFolder(root: url, isExternal: true)
    }

    /// Dossier choisi dans Fichiers (nil : retour au carnet de l'iPhone).
    func use(_ chosen: URL?) async {
        await flush()
        if let chosen {
            let opened = chosen.startAccessingSecurityScopedResource()
            defer { if opened { chosen.stopAccessingSecurityScopedResource() } }
            let root = NoteFolder.locate(chosen)
            guard let data = try? root.bookmarkData() else {
                problem = String(localized: "Ce dossier ne peut pas être gardé en mémoire. Choisissez-en un dans iCloud Drive.")
                return
            }
            UserDefaults.standard.set(data, forKey: Self.bookmarkKey)
            folder = Self.savedFolder() ?? NoteFolder(root: root, isExternal: true)
        } else {
            UserDefaults.standard.removeObject(forKey: Self.bookmarkKey)
            folder = Self.local
        }
        notes = []
        tasks = []
        undo = nil
        isLoaded = false
        await load()
    }

    func load() async {
        await collect()
        let folder = folder, started = revision
        let result = await Task.detached { Result { try folder.load() } }.value
        guard folder == self.folder else { return }
        guard started == revision else { return await load() }
        switch result {
        case .success(let contents):
            var loaded = contents.notes.map { Note(url: $0.url, file: $0.file, date: $0.date, base: $0.file.text) }
            for note in notes {
                let index = loaded.firstIndex { $0.id == note.id }
                if dirty.contains(note.id) {
                    // En cours de frappe : ce qui est à l'écran compte.
                    if let index { loaded[index] = note } else { loaded.append(note) }
                } else if index == nil, note.base == nil || note.id == openNote {
                    // Nouveau post-it encore vide, ou fichier effacé ailleurs pendant qu'on le lit : une frappe le réécrit.
                    var kept = note
                    kept.base = nil
                    loaded.append(kept)
                }
            }
            notes = loaded.sorted { $0.date > $1.date }
            show(contents.tasks)
            pending = contents.pending
            isLoaded = true
            problem = nil
        case .failure:
            problem = String(localized: "Le dossier du carnet est introuvable. Choisissez-le de nouveau dans Réglages.")
        }
    }

    // MARK: Idées

    /// Garde une idée venue d'ailleurs, puis la range. Une erreur veut dire qu'elle n'a pas pu être gardée.
    func receive(_ text: String) async throws {
        try inbox?.add(text)
        await collect()
        // L'app est peut-être à l'écran : on montre l'idée, sans faire attendre Siri.
        Task { await load() }
    }

    /// Un rangement à la fois : deux en même temps écriraient l'idée deux fois.
    private func collect() async {
        guard let inbox else { return }
        let folder = folder, previous = collecting
        let task = Task.detached {
            _ = await previous?.value
            return folder.collect(inbox)
        }
        collecting = task
        if await task.value > 0 { revision += 1 }
    }

    // MARK: Post-it

    func note(_ id: String) -> Note? { notes.first { $0.id == id } }

    /// Nouveau post-it, écrit sur le disque dès qu'il contient du texte.
    func add(text: String = "") -> Note {
        var url = folder.newPostItURL()
        while notes.contains(where: { $0.url == url }) {
            url = folder.newPostItURL(date: .now.addingTimeInterval(Double(notes.count)))
        }
        let note = Note(url: url, file: PostItFile(color: PostItFile.colorKeys[notes.count % PostItFile.colorKeys.count], text: text),
                        date: .now, base: nil)
        notes.insert(note, at: 0)
        if !text.isEmpty { schedule(note.id) }
        return note
    }

    func edit(_ id: String, text: String) {
        guard let index = notes.firstIndex(where: { $0.id == id }), notes[index].file.text != text else { return }
        notes[index].file.text = text
        notes[index].date = .now
        schedule(id)
    }

    func paint(_ id: String, color: String) {
        guard let index = notes.firstIndex(where: { $0.id == id }), notes[index].file["couleur"] != color else { return }
        notes[index].file["couleur"] = color
        if notes[index].base != nil || !notes[index].file.text.isEmpty { schedule(id) }
    }

    func delete(_ id: String) async {
        saves[id]?.cancel()
        saves[id] = nil
        dirty.remove(id)
        guard let index = notes.firstIndex(where: { $0.id == id }) else { return }
        let note = notes.remove(at: index)
        guard note.base != nil else { return }
        let folder = folder
        let result = await Task.detached { Result { try folder.delete(note.url) } }.value
        revision += 1
        if case .failure(let error) = result {
            problem = error.localizedDescription
            await load()
        }
    }

    /// Fermeture d'un post-it : enregistre, ou oublie celui resté vide.
    func close(_ id: String) async {
        guard let note = note(id) else { return }
        if note.base == nil, note.file.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            await delete(id)
        } else {
            await flush()
        }
    }

    private func schedule(_ id: String) {
        dirty.insert(id)
        saves[id]?.cancel()
        saves[id] = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(600))
            guard !Task.isCancelled else { return }
            await self?.save(id)
        }
    }

    /// Écrit tout de suite ce qui attend (fermeture d'un post-it, passage en arrière-plan).
    func flush() async {
        for id in dirty {
            saves[id]?.cancel()
            await save(id)
        }
    }

    private func save(_ id: String) async {
        guard dirty.contains(id), let note = note(id) else { return }
        let folder = folder
        let result = await Task.detached { Result { try folder.save(note.file, to: note.url, base: note.base) } }.value
        switch result {
        case .success(let saved):
            revision += 1
            if let index = notes.firstIndex(where: { $0.id == id }) {
                notes[index].base = saved.file.text
                // Une frappe arrivée pendant l'écriture attend la suivante.
                if notes[index].file.text == note.file.text, notes[index].file["couleur"] == note.file["couleur"] { dirty.remove(id) }
            } else {
                dirty.remove(id)
            }
            if saved.copied { await load() }
        case .failure(let error):
            problem = String(localized: "Ce post-it n'a pas pu être enregistré : \(error.localizedDescription)")
        }
    }

    // MARK: Tâches

    /// Ajoute une tâche écrite comme on la dit, ou une par ligne. Celles déjà dans la liste ne sont pas doublées.
    /// Renvoie ce qui a été ajouté.
    @discardableResult
    func addTask(_ raw: String, ignoring: Set<TaskEntry.Kind> = [], in filter: TaskFilter = .all) async -> [TaskInfo] {
        await add(TaskEntry.lines(raw).map { TaskEntry($0, ignoring: ignoring, in: filter).info })
    }

    /// Les cases à cocher d'un post-it qui manquent à la liste.
    func missing(from text: String) -> [String] { TaskEntry.missing(from: text, known: tasks.map(\.info)) }

    @discardableResult
    func add(_ new: [TaskInfo]) async -> [TaskInfo] {
        var known = Set(tasks.filter { !$0.line.done }.map(\.info.title))
        let added = new.filter { known.insert($0.title).inserted }
        guard !added.isEmpty else { return [] }
        let failure = await change { $0.insert(contentsOf: added.map { TaskLine(text: $0.text, done: false) }, at: 0) }
        return failure == nil ? added : []
    }

    /// Les étapes d'une tâche, juste avant elle. La tâche reste.
    func insert(_ steps: [TaskInfo], before item: TaskItem) async {
        let line = item.line
        await change { lines in
            lines.insert(contentsOf: steps.map { TaskLine(text: $0.text, done: false) }, at: lines.firstIndex(of: line) ?? 0)
        }
    }

    func toggle(_ item: TaskItem) async {
        let line = item.line, now = Date.now
        let message = line.done ? nil : item.info.repeats == nil ? String(localized: "Tâche faite") : String(localized: "Tâche faite, la prochaine est prévue")
        await change(undo: message) { lines in
            if let index = lines.firstIndex(of: line) { lines.toggle(at: index, now: now) }
        }
    }

    /// Change l'échéance, la priorité, le projet… Rien n'est écrit si rien n'a changé.
    func edit(_ item: TaskItem, _ change: (inout TaskInfo) -> Void) async {
        let line = item.line
        var info = item.info
        change(&info)
        guard info != item.info, !info.title.isEmpty else { return }
        let text = info.text
        await self.change { lines in
            // La tâche a pu bouger entre-temps, sur le Mac par exemple : son titre la retrouve.
            let index = lines.firstIndex(of: line) ?? lines.firstIndex { $0.done == line.done && $0.info.title == line.info.title }
            if let index { lines[index].text = text }
        }
    }

    /// Reporte à un jour, en gardant l'heure. nil : plus d'échéance, donc plus d'heure ni de répétition.
    func plan(_ item: TaskItem, inDays days: Int?) async {
        await edit(item) { info in
            info.day = days.flatMap { TaskInfo.calendar.date(byAdding: .day, value: $0, to: TaskInfo.calendar.startOfDay(for: .now)) }
            if days == nil { info.time = nil; info.repeats = nil }
        }
    }

    func remove(_ item: TaskItem) async {
        let line = item.line
        await change(undo: String(localized: "Tâche supprimée")) { lines in
            if let index = lines.firstIndex(of: line) { lines.remove(at: index) }
        }
    }

    func clearDone() async { await change(undo: String(localized: "Tâches faites retirées")) { $0.removeAll(where: \.done) } }

    /// Revient sur le dernier geste, sans perdre ce qui est arrivé du Mac depuis.
    func undoLast() async {
        guard let undo else { return }
        await change { lines in
            lines = lines == undo.after ? undo.before : NoteSync.merge(before: undo.after, phone: undo.before, mac: lines)
        }
    }

    func forget(_ undo: Undo) { if self.undo == undo { self.undo = nil } }

    /// Renvoie l'erreur si rien n'a pu être enregistré.
    @discardableResult
    private func change(undo message: String? = nil, _ change: @escaping @Sendable (inout [TaskLine]) -> Void) async -> (any Error)? {
        // À l'écran tout de suite, sur le disque ensuite.
        let before = tasks.map(\.line)
        var lines = before
        change(&lines)
        show(lines)
        undo = message.map { Undo(message: $0, before: before, after: lines) }
        let folder = folder
        let result = await Task.detached { Result { try folder.changeTasks(change) } }.value
        switch result {
        case .success(let saved):
            revision += 1
            show(saved)
            return nil
        case .failure(let error):
            problem = String(localized: "Les tâches n'ont pas pu être enregistrées : \(error.localizedDescription)")
            return error
        }
    }

    /// Remplace la liste en gardant l'identité des lignes déjà affichées.
    private func show(_ lines: [TaskLine]) {
        guard lines != tasks.map(\.line) else { return }
        var old = tasks
        let exact = lines.map { line in old.firstIndex { $0.line == line }.map { old.remove(at: $0) } }
        tasks = zip(lines, exact).map { line, known in
            if let known { return known }
            let title = line.info.title
            guard let index = old.firstIndex(where: { $0.info.title == title }) else { return TaskItem(line: line) }
            var item = old.remove(at: index)
            item.line = line
            return item
        }
    }
}
