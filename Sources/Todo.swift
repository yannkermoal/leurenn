import AppKit
import SwiftUI

struct TodoItem: Identifiable, Equatable {
    let id = UUID()
    /// La ligne de « Tâches.md », signes compris.
    var text: String { didSet { if text != oldValue { info = TaskInfo(text: text) } } }
    var done: Bool
    private(set) var info: TaskInfo

    init(text: String, done: Bool) {
        self.text = text
        self.done = done
        info = TaskInfo(text: text)
    }

    var line: TaskLine { TaskLine(text: text, done: done) }
}

/// La liste de tâches, enregistrée dans « Tâches.md » (cases à cocher Markdown).
final class TodoStore: ObservableObject {
    static let shared = TodoStore()

    /// Le dernier geste, annulable quelques secondes.
    struct Undo: Equatable {
        let id = UUID()
        let message: String
        let lines: [TaskLine]
    }

    @Published var items: [TodoItem] = [] { didSet { if !loading { scheduleSave() } } }
    @Published private(set) var undo: Undo?
    private var loading = false
    private var saveWork: DispatchWorkItem?

    var remaining: Int { items.filter { !$0.done }.count }
    var due: (late: Int, today: Int) { TaskBoard.due(lines) }

    /// « 3 aujourd'hui · 1 en retard », ou le nombre de tâches qui restent.
    var headline: String {
        let (late, today) = due
        let parts = [late > 0 ? String(localized: "\(late) en retard") : nil, today > 0 ? String(localized: "\(today) aujourd'hui") : nil].compactMap { $0 }
        return parts.isEmpty ? (remaining == 0 ? String(localized: "Tout est fait") : String(localized: "\(remaining) à faire")) : parts.joined(separator: " · ")
    }

    func sections(_ filter: TaskFilter = .all, now: Date = Date()) -> [TaskSection<TodoItem>] {
        TaskBoard.sections(items, filter: filter, now: now) { ($0.info, $0.done) }
    }

    // MARK: Fichier

    /// Relit le fichier (il a pu changer depuis un autre Mac).
    func load() {
        saveWork?.cancel()
        saveWork = nil
        loading = true
        defer { loading = false }
        guard let content = try? String(contentsOf: NotesStorage.todoFile, encoding: .utf8) else {
            items = []
            return
        }
        items = TaskLine.parse(content).map { TodoItem(text: $0.text, done: $0.done) }
    }

    /// Le fichier a pu changer ailleurs : la liste suit, sauf si une modification attend d'être écrite.
    func refresh() {
        guard saveWork == nil else { return }
        let content = (try? String(contentsOf: NotesStorage.todoFile, encoding: .utf8)) ?? ""
        let new = TaskLine.parse(content)
        guard new != lines else { return }
        loading = true
        defer { loading = false }
        show(new)
    }

    var lines: [TaskLine] { items.map(\.line) }

    /// La liste changée sur l'iPhone.
    func replace(with lines: [TaskLine]) {
        undo = nil
        show(lines)
        save()
    }

    /// Les tâches déjà là gardent leur identité : celle qu'on modifie reste sous le curseur.
    private func show(_ lines: [TaskLine]) {
        var old = items
        let exact = lines.map { line in old.firstIndex { $0.line == line }.map { old.remove(at: $0) } }
        items = zip(lines, exact).map { line, known in
            if let known { return known }
            let title = line.info.title
            guard let index = old.firstIndex(where: { $0.info.title == title }) else { return TodoItem(text: line.text, done: line.done) }
            var item = old.remove(at: index)
            item.text = line.text
            item.done = line.done
            return item
        }
    }

    private func scheduleSave() {
        saveWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.save() }
        saveWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: work)
    }

    func save() {
        saveWork?.cancel()
        saveWork = nil
        NotesStorage.write(TaskLine.file(lines), to: NotesStorage.todoFile)
    }

    // MARK: Modifier

    func add(_ info: TaskInfo) { items.insert(TodoItem(text: info.text, done: false), at: 0) }

    /// Ajoute une tâche par ligne, écrite comme on la dit. Celles qui sont déjà dans la liste ne sont pas doublées.
    @discardableResult
    func add(lines raw: [String], tag: String? = nil) -> [TaskInfo] {
        var known = Set(items.filter { !$0.done }.map(\.info.title)), added: [TaskInfo] = []
        for line in raw {
            var info = TaskEntry(line).info
            guard known.insert(info.title).inserted else { continue }
            info.tag = info.tag ?? tag
            added.append(info)
        }
        items.insert(contentsOf: added.map { TodoItem(text: $0.text, done: false) }, at: 0)
        return added
    }

    /// Les cases à cocher d'un texte (post-it, compte rendu) qui ne sont pas encore dans la liste.
    func missing(from text: String) -> [String] {
        TaskEntry.missing(from: text, known: items.map(\.info))
    }

    func item(_ id: UUID) -> TodoItem? { items.first { $0.id == id } }

    func open(titled title: String) -> TodoItem? { items.first { !$0.done && $0.info.title == title } }

    func edit(_ id: UUID, _ change: (inout TaskInfo) -> Void) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        var info = items[index].info
        change(&info)
        if info.text != items[index].info.text { items[index].text = info.text }
    }

    func rename(_ id: UUID, to raw: String) {
        guard let item = item(id), raw != item.info.title, !raw.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        edit(id) { $0 = TaskEntry(renaming: $0, to: raw).info }
    }

    /// Reporte à un jour, en gardant l'heure. nil : plus d'échéance, donc plus d'heure ni de répétition.
    func plan(_ id: UUID, on day: Date?) {
        edit(id) { info in
            info.day = day.map { TaskInfo.calendar.startOfDay(for: $0) }
            if day == nil { info.time = nil; info.repeats = nil }
        }
    }

    func toggle(_ id: UUID) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        let done = items[index].done
        if !done { offerUndo(items[index].info.repeats == nil ? String(localized: "Tâche faite") : String(localized: "Tâche faite, la prochaine est prévue")) }
        // La ligne cochée garde son identité ; la prochaine fois d'une tâche répétée est une nouvelle ligne.
        let id = items[index].id
        var lines = lines
        lines.toggle(at: index)
        if lines.count == items.count {
            items[index].text = lines[index].text
            items[index].done = lines[index].done
        } else if !done {
            var new = items
            new[index].text = lines[index + 1].text
            new[index].done = true
            new.insert(TodoItem(text: lines[index].text, done: false), at: index)
            items = new
        } else {
            show(lines)
        }
        assert(items.contains { $0.id == id })
    }

    func remove(_ id: UUID) {
        offerUndo(String(localized: "Tâche supprimée"))
        items.removeAll { $0.id == id }
    }

    func clearDone() {
        offerUndo(String(localized: "Tâches faites retirées"))
        items.removeAll { $0.done }
    }

    private func offerUndo(_ message: String) {
        let offer = Undo(message: message, lines: lines)
        undo = offer
        DispatchQueue.main.asyncAfter(deadline: .now() + 6) { [weak self] in if self?.undo?.id == offer.id { self?.undo = nil } }
    }

    func undoLast() {
        guard let undo else { return }
        self.undo = nil
        show(undo.lines)
    }
}

/// Fenêtre flottante de la liste de tâches.
final class TodoPanelController {
    static let shared = TodoPanelController()
    private var panel: FloatingPanel?

    var isVisible: Bool { panel?.isVisible ?? false }

    func toggle() { isVisible ? hide() : show() }

    /// Montre la liste ; `filter` : sur une vue précise.
    func show(_ filter: TaskFilter? = nil) {
        TodoStore.shared.refresh()
        if let filter { TodoModel.shared.filter = filter }
        TodoModel.shared.opened()
        let panel = self.panel ?? makePanel()
        self.panel = panel
        panel.orderFrontRegardless()
        panel.makeKey()
        panel.focusFirstTextView()
        notify()
    }

    func hide() {
        TodoStore.shared.save()
        panel?.orderOut(nil)
        notify()
    }

    private func makePanel() -> FloatingPanel {
        let screen = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let frame = NSRect(x: screen.maxX - 390, y: screen.maxY - 580, width: 360, height: 520)
        let panel = FloatingPanel(contentRect: frame)
        panel.minSize = NSSize(width: 300, height: 260)
        panel.setFrameAutosaveName("TouchPresentTasks")

        let glass = GlassView(cornerRadius: 18, tint: Nacre.smoke,
                              fill: NSColor.black.withAlphaComponent(0.35))
        let hosting = NSHostingView(rootView: TodoView(onClose: { [weak self] in self?.hide() }))
        hosting.translatesAutoresizingMaskIntoConstraints = false
        glass.contentView.addSubview(hosting)
        NSLayoutConstraint.activate([
            hosting.leadingAnchor.constraint(equalTo: glass.contentView.leadingAnchor),
            hosting.trailingAnchor.constraint(equalTo: glass.contentView.trailingAnchor),
            hosting.topAnchor.constraint(equalTo: glass.contentView.topAnchor),
            hosting.bottomAnchor.constraint(equalTo: glass.contentView.bottomAnchor),
        ])
        panel.contentView = glass
        return panel
    }

    private func notify() {
        NotificationCenter.default.post(name: .drawingStateChanged, object: nil)
    }
}
