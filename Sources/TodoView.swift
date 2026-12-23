import AppKit
import Combine
import SwiftUI

// L'écran de la liste de tâches.

/// Ce que montre le panneau : la vue choisie, la tâche qu'on écrit, les rendez-vous du jour.
final class TodoModel: ObservableObject {
    static let shared = TodoModel()

    @Published var filter: TaskFilter { didSet { if filter != oldValue { refused = []; remember() } } }
    @Published var draft = "" { didSet { if draft.isEmpty { refused = [] } } }
    /// Ce que l'on a refusé d'un clic dans la phrase en cours.
    @Published var refused: Set<TaskEntry.Kind> = []
    @Published var showsDone = false
    @Published private(set) var events: [Agenda.Event] = []
    /// Tâche que l'IA est en train de découper.
    @Published private(set) var splitting: UUID?

    private init() {
        switch UserDefaults.standard.string(forKey: "taskFilter") {
        case "today": filter = .today
        case "upcoming": filter = .upcoming
        default: filter = .all
        }
    }

    /// Un projet n'est pas retenu : le panneau rouvrirait sur une petite partie de la liste.
    private func remember() {
        let name: String? = filter == .today ? "today" : filter == .upcoming ? "upcoming" : filter == .all ? "all" : nil
        if let name { UserDefaults.standard.set(name, forKey: "taskFilter") }
    }

    /// Les rendez-vous ne se lisent que si l'accès au calendrier est déjà donné : la liste ne le demande pas.
    func opened() {
        guard Agenda.access == .granted else { events = []; return }
        Agenda.shared.refresh { [weak self] in
            self?.events = Agenda.shared.events.filter { Calendar.current.isDateInToday($0.start) || $0.start < Date() }
        }
    }

    var entry: TaskEntry? {
        draft.trimmingCharacters(in: .whitespaces).isEmpty ? nil : TaskEntry(draft, ignoring: refused, in: filter)
    }

    func add() {
        let lines = TaskEntry.lines(draft)
        if lines.count > 1 { TodoStore.shared.add(lines: lines) } else if let entry { TodoStore.shared.add(entry.info) }
        draft = ""
    }

    // MARK: IA

    /// Ajoute les étapes d'une tâche juste avant elle, avec le même projet et la même échéance. La tâche elle-même reste.
    @MainActor
    func split(_ item: TodoItem) async {
        guard splitting == nil else { return }
        splitting = item.id
        defer { splitting = nil }
        do {
            let answer = try await OnlineAI.complete(system: TaskPrompt.split, prompt: item.info.title, maxTokens: 600)
            let steps = TaskPrompt.steps(in: answer, of: item.info)
            guard !steps.isEmpty, TodoStore.shared.item(item.id) != nil else {
                Toast.show(icon: "checklist", title: String(localized: "Rien à découper"), message: item.info.title, autoHide: 4)
                return
            }
            TodoStore.shared.insert(steps, before: item.id)
        } catch {
            Toast.show(icon: "exclamationmark.triangle.fill", title: String(localized: "Découpage impossible"), message: error.localizedDescription, autoHide: 6)
        }
    }
}

extension TodoStore {
    /// Dit ce qui vient d'être ajouté d'ailleurs que de la liste (dictée, post-it, lanceur).
    func announce(_ added: [TaskInfo]) {
        guard let first = added.first else {
            Toast.show(icon: "checklist", title: String(localized: "Déjà dans vos tâches"), message: "", autoHide: 2.5)
            return
        }
        let place = [first.when(), ProjectStore.shared.project(tag: first.tag)?.name ?? first.tag].compactMap { $0 }
        Toast.show(icon: "checklist", title: added.count == 1 ? String(localized: "Tâche ajoutée") : String(localized: "\(added.count) tâches ajoutées"),
                   message: added.count == 1 ? ([first.title] + place).joined(separator: " · ") : added.map(\.title).joined(separator: ", "),
                   primary: (String(localized: "Voir la liste"), { TodoPanelController.shared.show(.all) }), autoHide: 4)
    }

    func insert(_ steps: [TaskInfo], before id: UUID) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        items.insert(contentsOf: steps.map { TodoItem(text: $0.text, done: false) }, at: index)
    }
}

// MARK: - Projets

extension Project {
    /// Écrit « #refonte-site » sur ses tâches.
    var tag: String { TaskInfo.tag(for: name) }
}

extension ProjectStore {
    func project(tag: String?) -> Project? {
        guard let tag else { return nil }
        return projects.first { TaskInfo.sameTag($0.tag, tag) }
    }

    /// Les projets en cours, puis ceux que seules les tâches connaissent.
    var taskTags: [(tag: String, name: String, color: Color)] {
        var known = active.filter { !$0.tag.isEmpty }.map { (tag: $0.tag, name: $0.name, color: $0.color) }
        for tag in TodoStore.shared.items.compactMap(\.info.tag) where !known.contains(where: { TaskInfo.sameTag($0.tag, tag) }) {
            let project = project(tag: tag)
            known.append((tag, project?.name ?? tag, project?.color ?? .white.opacity(0.4)))
        }
        return known
    }
}

private extension TaskInfo.Priority {
    var color: Color {
        switch self {
        case .high: return Color(red: 1, green: 0.42, blue: 0.40)
        case .medium: return Color(red: 1, green: 0.74, blue: 0.36)
        case .low: return Color(red: 0.45, green: 0.70, blue: 1)
        case .normal: return .white.opacity(0.42)
        }
    }
}

private let lateColor = Color(red: 1, green: 0.52, blue: 0.48)

// MARK: - Panneau

struct TodoView: View {
    @ObservedObject var store = TodoStore.shared
    @ObservedObject var model = TodoModel.shared
    let onClose: () -> Void

    var body: some View {
        // L'heure passe : « en retard » et « aujourd'hui » se mettent à jour tout seuls.
        TimelineView(.everyMinute) { context in
            VStack(alignment: .leading, spacing: 0) {
                header.padding(.horizontal, 16).padding(.top, 14)
                entryField.padding(.horizontal, 14).padding(.top, 12)
                filters.padding(.top, 10)
                list(now: context.date)
                footer.padding(.horizontal, 16).padding(.vertical, 10)
            }
        }
        .ignoresSafeArea()
        .environment(\.colorScheme, .dark)
    }

    private var header: some View {
        HStack(spacing: 8) {
            Image(systemName: "checklist").foregroundStyle(Nacre.glow)
            Text("Tâches").font(.system(size: 15, weight: .semibold))
            Text(store.headline).font(.system(size: 11)).foregroundStyle(store.due.late > 0 ? lateColor : Color.secondary).lineLimit(1)
            Spacer(minLength: 4)
            Menu {
                Button("Retirer les tâches faites") { store.clearDone() }.disabled(!store.items.contains(where: \.done))
                Divider()
                Button("Ouvrir « Tâches.md »") { store.save(); NSWorkspace.shared.open(NotesStorage.todoFile) }
                Button("Réglages des tâches…") { SettingsWindowController.shared.show(.notes) }
            } label: {
                Image(systemName: "ellipsis")
            }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            .accessibilityLabel("Autres actions")
            Button(action: onClose) { Image(systemName: "xmark").frame(width: 20, height: 20).contentShape(Rectangle()) }
                .buttonStyle(.plain).foregroundStyle(.secondary)
                .help("Fermer (la liste reste sauvegardée)")
                .accessibilityLabel("Fermer")
        }
        .font(.system(size: 12, weight: .semibold))
        .background(WindowDragArea())
    }

    // MARK: Ajouter

    private var entryField: some View {
        let entry = model.entry
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "plus").foregroundStyle(Nacre.glow).font(.system(size: 12, weight: .bold))
                TextField("Appeler Paul demain à 14h #projet", text: $model.draft)
                    .textFieldStyle(.plain)
                    .onSubmit { model.add() }
                    .accessibilityLabel("Nouvelle tâche")
                if entry != nil { KeyCap(text: "↩") }
            }
            if let entry {
                TaskChips(info: entry.info) { model.refused.insert($0) }
            }
        }
        .font(.system(size: 13))
        .padding(.horizontal, 12).padding(.vertical, 9)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.white.opacity(0.08)))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.white.opacity(0.09), lineWidth: 0.5))
        .animation(.easeOut(duration: 0.15), value: entry?.info)
    }

    // MARK: Vues

    private var filters: some View {
        let due = store.due, tags = ProjectStore.shared.taskTags
        return HStack(spacing: 6) {
            FilterPill(title: String(localized: "Toutes"), count: store.remaining, isOn: model.filter == .all) { model.filter = .all }
            FilterPill(title: String(localized: "Aujourd'hui"), count: due.late + due.today, isOn: model.filter == .today) { model.filter = .today }
            FilterPill(title: String(localized: "À venir"), count: 0, isOn: model.filter == .upcoming) { model.filter = .upcoming }
            Spacer(minLength: 0)
            if !tags.isEmpty { projectMenu(tags) }
        }
        .padding(.horizontal, 14)
    }

    private func projectMenu(_ tags: [(tag: String, name: String, color: Color)]) -> some View {
        var chosen: (tag: String, name: String, color: Color)?
        if case .project(let tag) = model.filter { chosen = tags.first { TaskInfo.sameTag($0.tag, tag) } }
        return Menu {
            ForEach(tags, id: \.tag) { tag in
                Button { model.filter = .project(tag.tag) } label: {
                    let count = store.items.filter { !$0.done && TaskInfo.sameTag($0.info.tag, tag.tag) }.count
                    Text(verbatim: count > 0 ? "\(tag.name) (\(count))" : tag.name)
                }
            }
            if chosen != nil {
                Divider()
                Button("Tous les projets") { model.filter = .all }
            }
        } label: {
            HStack(spacing: 5) {
                if let chosen { Circle().fill(chosen.color).frame(width: 7, height: 7) } else { Image(systemName: "folder") }
                if let chosen { Text(chosen.name).lineLimit(1) }
            }
            .font(.system(size: 11, weight: .medium))
        }
        .menuStyle(.borderlessButton).menuIndicator(.hidden)
        .fixedSize()
        .frame(maxWidth: 120, alignment: .trailing)
        .padding(.horizontal, 8).padding(.vertical, 4)
        .background(Capsule().fill(Color.white.opacity(chosen == nil ? 0 : 0.12)))
        .overlay(IridescentRim(shape: Capsule(), strength: chosen == nil ? 0 : Nacre.full))
        .help("Les tâches d'un projet")
        .accessibilityLabel("Projet")
    }

    // MARK: Liste

    @ViewBuilder private func list(now: Date) -> some View {
        let sections = store.sections(model.filter, now: now)
        let events = model.filter == .today ? model.events.filter { $0.end > now } : []
        if sections.isEmpty, events.isEmpty {
            empty
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    if !events.isEmpty {
                        GroupTitle(title: String(localized: "Rendez-vous"), count: events.count)
                        ForEach(events, id: \.id) { EventRow(event: $0, now: now) }
                    }
                    if model.filter == .today, !sections.contains(where: { $0.group != .done }) {
                        Text("Plus rien à faire aujourd'hui.").font(.system(size: 12)).foregroundStyle(.secondary)
                            .padding(.horizontal, 10).padding(.top, 14)
                    }
                    ForEach(sections, id: \.group) { section in
                        if section.group == .done {
                            DoneTitle(count: section.items.count, isOpen: $model.showsDone)
                            if model.showsDone { rows(section, now: now) }
                        } else {
                            GroupTitle(title: section.group.title, count: section.items.count, color: section.group == .late ? lateColor : nil)
                            rows(section, now: now)
                        }
                    }
                }
                .padding(.horizontal, 8).padding(.bottom, 8)
                .animation(.easeOut(duration: 0.2), value: store.items)
            }
            .scrollIndicators(.never)
            .padding(.top, 2)
        }
    }

    private func rows(_ section: TaskSection<TodoItem>, now: Date) -> some View {
        ForEach(section.items) { item in
            TodoRow(store: store, model: model, item: item, now: now, group: section.group,
                    showsProject: { if case .project = model.filter { return false } else { return true } }())
        }
    }

    private var empty: some View {
        VStack(spacing: 8) {
            Image(systemName: model.filter == .upcoming ? "calendar" : "checkmark.seal").font(.system(size: 24)).foregroundStyle(.secondary)
            Text(model.filter == .today ? String(localized: "Rien de prévu aujourd'hui") : model.filter == .upcoming ? String(localized: "Rien de prévu ensuite")
                 : String(localized: "Aucune tâche")).font(.system(size: 13, weight: .semibold))
            Text("Écrivez comme vous parlez : « demain 14h », « tous les lundis », « !! » si c'est important, « #projet ».")
                .font(.system(size: 11.5)).foregroundStyle(.secondary).multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 28)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var footer: some View {
        HStack(spacing: 5) {
            if let undo = store.undo {
                Text(undo.message).foregroundStyle(.secondary).lineLimit(1)
                Spacer(minLength: 6)
                Button("Annuler") { store.undoLast() }.buttonStyle(.plain).foregroundStyle(Nacre.glow).fontWeight(.semibold)
            } else {
                Image(systemName: "icloud")
                Text(verbatim: "Tâches.md · \(NotesStorage.cloudName)").lineLimit(1)
                Spacer(minLength: 0)
            }
        }
        .font(.system(size: 11))
        .foregroundStyle(.tertiary)
        .frame(height: 16)
    }
}

/// Ce qui a été compris dans la phrase. Un clic sur une pastille remet les mots dans le titre.
private struct TaskChips: View {
    let info: TaskInfo
    let refuse: (TaskEntry.Kind) -> Void

    var body: some View {
        // Trop de choses pour une ligne : la priorité se réduit à son drapeau et le nom du projet se raccourcit.
        ViewThatFits(in: .horizontal) {
            chips().fixedSize()
            chips(isTight: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: 20)
    }

    private func chips(isTight: Bool = false) -> some View {
        let project = ProjectStore.shared.project(tag: info.tag)
        return HStack(spacing: 5) {
            if info.day == nil && info.tag == nil && info.priority == .normal { Text("Sans date").foregroundStyle(.tertiary) }
            if let day = info.day { chip("calendar", TaskInfo.label(day), info.repeats == nil ? .day : nil) }
            if let time = info.time { chip("bell", TaskInfo.clock(time), .time) }
            if let rule = info.repeats { chip("repeat", rule.label, .repeats) }
            if let tag = info.tag { chip(nil, project?.name ?? tag, nil, project?.color ?? .white.opacity(0.4)).layoutPriority(-1) }
            if info.priority != .normal { chip("flag.fill", isTight ? "" : info.priority.short, .priority, info.priority.color).accessibilityLabel(info.priority.label) }
        }
        .font(.system(size: 11, weight: .medium))
    }

    private func chip(_ icon: String?, _ title: String, _ kind: TaskEntry.Kind?, _ color: Color = .white.opacity(0.75)) -> some View {
        Button { if let kind { refuse(kind) } } label: {
            HStack(spacing: 4) {
                if let icon { Image(systemName: icon).font(.system(size: 9.5, weight: .semibold)).foregroundStyle(color) }
                else { Circle().fill(color).frame(width: 7, height: 7) }
                if !title.isEmpty { Text(title).lineLimit(1) }
                if kind != nil { Image(systemName: "xmark").font(.system(size: 7.5, weight: .bold)).foregroundStyle(.secondary) }
            }
            .padding(.horizontal, 8).frame(height: 20)
            .background(Capsule().fill(Color.white.opacity(0.10)))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .allowsHitTesting(kind != nil)
        .help(kind == nil ? "" : String(localized: "Ne pas en tenir compte"))
    }
}

private struct FilterPill: View {
    let title: String
    let count: Int
    let isOn: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Text(title)
                if count > 0 { Text(verbatim: "\(count)").foregroundStyle(.secondary).monospacedDigit() }
            }
            .font(.system(size: 11.5, weight: .medium))
            .lineLimit(1)
            .padding(.horizontal, 10).padding(.vertical, 4)
            .background(Capsule().fill(Color.white.opacity(isOn ? 0.12 : 0)))
            .overlay(IridescentRim(shape: Capsule(), strength: isOn ? Nacre.full : 0))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .foregroundStyle(isOn ? Color.primary : Color.secondary)
        .fixedSize()
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

private struct GroupTitle: View {
    let title: String
    let count: Int
    var color: Color?

    var body: some View {
        HStack(spacing: 5) {
            Text(title).foregroundStyle(color ?? Color.white.opacity(0.85))
            Text(verbatim: "\(count)").foregroundStyle(.tertiary).monospacedDigit()
        }
        .font(.system(size: 11.5, weight: .semibold))
        .padding(.horizontal, 10).padding(.top, 12).padding(.bottom, 2)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

private struct DoneTitle: View {
    let count: Int
    @Binding var isOpen: Bool

    var body: some View {
        Button { isOpen.toggle() } label: {
            HStack(spacing: 5) {
                Text(TaskGroup.done.title)
                Text(verbatim: "\(count)").foregroundStyle(.tertiary).monospacedDigit()
                Image(systemName: "chevron.right").font(.system(size: 8, weight: .bold)).rotationEffect(.degrees(isOpen ? 90 : 0))
                Spacer(minLength: 0)
            }
            .font(.system(size: 11.5, weight: .semibold)).foregroundStyle(.secondary)
            .padding(.horizontal, 10).padding(.top, 12).padding(.bottom, 2)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

private struct EventRow: View {
    let event: Agenda.Event
    let now: Date

    var body: some View {
        Button { Agenda.open(event) } label: {
            HStack(spacing: 9) {
                RoundedRectangle(cornerRadius: 1.5).fill(Color(nsColor: event.color)).frame(width: 3, height: 24).padding(.horizontal, 6)
                VStack(alignment: .leading, spacing: 1) {
                    Text(event.title).font(.system(size: 12.5)).lineLimit(1)
                    Text([Agenda.hours(event), Agenda.soon(event, now: now)].compactMap { $0 }.joined(separator: " · "))
                        .font(.system(size: 10.5)).foregroundStyle(.secondary).monospacedDigit()
                }
                Spacer(minLength: 0)
                if event.call != nil { Image(systemName: "video.fill").font(.system(size: 10)).foregroundStyle(.secondary) }
            }
            .padding(.horizontal, 6).padding(.vertical, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .nacreHover(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .help(event.call == nil ? String(localized: "Ouvrir dans Calendrier") : String(localized: "Rejoindre la visio"))
    }
}

// MARK: - Ligne

private struct TodoRow: View {
    let store: TodoStore
    @ObservedObject var model: TodoModel
    let item: TodoItem
    let now: Date
    let group: TaskGroup
    let showsProject: Bool
    @ViewState private var title = ""
    @ViewState private var hovers = false
    @ViewState private var picks = false
    @FocusState private var isEditing: Bool

    var body: some View {
        HStack(alignment: .top, spacing: 9) {
            Button { store.toggle(item.id) } label: {
                Image(systemName: item.done ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 15, weight: item.info.priority == .normal || item.done ? .regular : .semibold))
                    .foregroundStyle(item.done ? Nacre.glow : item.info.priority.color)
                    .frame(width: 18, height: 18)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(item.done ? String(localized: "Remettre à faire") : String(localized: "Marquer comme faite"))
            .accessibilityLabel(item.done ? String(localized: "Remettre à faire") : String(localized: "Marquer comme faite"))
            VStack(alignment: .leading, spacing: 2) {
                TextField("", text: $title, axis: .vertical)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13))
                    .strikethrough(item.done)
                    .foregroundStyle(item.done ? Color.secondary : Color.primary)
                    .focused($isEditing)
                    .onSubmit(commit)
                    .onChange(of: isEditing) { if !$0 { commit() } }
                    .accessibilityLabel("Tâche")
                details
            }
            tools
        }
        .padding(.horizontal, 8).padding(.vertical, 5)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.white.opacity(hovers || picks ? 0.06 : 0)))
        .contentShape(Rectangle())
        .onHover { hovers = $0 }
        .contextMenu { menu }
        .popover(isPresented: $picks, arrowEdge: .leading) { DuePicker(store: store, id: item.id) }
        .onAppear { title = item.info.title }
        .onChange(of: item.info.title) { title = $0 }
    }

    private func commit() {
        store.rename(item.id, to: title)
        title = store.item(item.id)?.info.title ?? title
    }

    @ViewBuilder private var details: some View {
        let info = item.info, project = showsProject ? ProjectStore.shared.project(tag: info.tag) : nil
        // Le titre de la partie dit déjà « Demain » ou « Aujourd'hui » : seule l'heure s'ajoute.
        let when = item.done ? nil : info.when(now: now, under: group)
        if model.splitting == item.id {
            HStack(spacing: 5) {
                ProgressView().controlSize(.mini)
                Text("Découpage…")
            }
            .font(.system(size: 10.5)).foregroundStyle(.secondary)
        } else if when != nil || info.repeats != nil || showsProject && info.tag != nil {
            HStack(spacing: 8) {
                if let when {
                    Button { picks = true } label: { Text(when).monospacedDigit() }
                        .buttonStyle(.plain)
                        .foregroundStyle(info.isLate(now: now) ? lateColor : Color.secondary)
                        .help("Changer l'échéance")
                }
                if let rule = info.repeats { Label(rule.label, systemImage: "repeat").labelStyle(.titleAndIcon) }
                if showsProject, let tag = info.tag {
                    Button { model.filter = .project(tag) } label: {
                        HStack(spacing: 4) {
                            Circle().fill(project?.color ?? .white.opacity(0.4)).frame(width: 6, height: 6)
                            Text(project?.name ?? tag)
                        }
                    }
                    .buttonStyle(.plain)
                    .help("Voir les tâches de ce projet")
                }
            }
            .font(.system(size: 10.5)).foregroundStyle(.secondary).lineLimit(1)
        }
    }

    private var tools: some View {
        HStack(spacing: 2) {
            if !item.done {
                Button { store.plan(item.id, on: TaskInfo.calendar.date(byAdding: .day, value: 1, to: now)) } label: {
                    Image(systemName: "arrow.uturn.right").frame(width: 22, height: 18).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Reporter à demain")
                .accessibilityLabel("Reporter à demain")
            }
            Menu { menu } label: { Image(systemName: "ellipsis") }
                .menuStyle(.borderlessButton).menuIndicator(.hidden)
                .frame(width: 22, height: 18)
                .accessibilityLabel("Actions sur la tâche")
        }
        .font(.system(size: 11, weight: .semibold))
        .foregroundStyle(.secondary)
        .opacity(hovers || picks ? 1 : 0)
    }

    @ViewBuilder private var menu: some View {
        let today = TaskInfo.calendar.startOfDay(for: now)
        let day = { (n: Int) in TaskInfo.calendar.date(byAdding: .day, value: n, to: today) }
        if !item.done {
            Button("Aujourd'hui") { store.plan(item.id, on: today) }
            Button("Demain") { store.plan(item.id, on: day(1)) }
            Button("Dans une semaine") { store.plan(item.id, on: day(7)) }
            Button("Choisir une date…") { picks = true }
            if item.info.day != nil { Button("Sans date") { store.plan(item.id, on: nil) } }
            Divider()
            Picker("Priorité", selection: Binding { item.info.priority } set: { new in store.edit(item.id) { $0.priority = new } }) {
                ForEach(TaskInfo.Priority.allCases, id: \.self) { Text($0.label).tag($0) }
            }
            .pickerStyle(.menu)
            Picker("Projet", selection: Binding { ProjectStore.shared.taskTags.first { TaskInfo.sameTag($0.tag, item.info.tag) }?.tag }
                   set: { new in store.edit(item.id) { $0.tag = new } }) {
                Text("Aucun projet").tag(String?.none)
                ForEach(ProjectStore.shared.taskTags, id: \.tag) { Text($0.name).tag(String?.some($0.tag)) }
            }
            .pickerStyle(.menu)
            Menu("Répéter") {
                Button("Jamais") { store.edit(item.id) { $0.repeats = nil } }
                ForEach(TaskInfo.Repeat.Unit.allCases, id: \.self) { unit in
                    let rule = TaskInfo.Repeat(unit)
                    Button(rule.label) { store.edit(item.id) { $0.repeats = rule; $0.day = $0.day ?? today } }
                }
            }
            Divider()
            Menu("Me concentrer dessus") {
                ForEach([25, 50, 90], id: \.self) { minutes in
                    Button("\(minutes) min") { FocusController.shared.startSession(minutes: minutes, task: item.info.title) }
                }
            }
            if OnlineAI.available { Button("Découper en étapes avec l'IA") { Task { await model.split(item) } } }
        }
        Button("Copier") {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(item.info.title, forType: .string)
        }
        Button("Supprimer", role: .destructive) { store.remove(item.id) }
    }
}

/// Le jour, et l'heure du rappel si on en veut une.
private struct DuePicker: View {
    @ObservedObject var store: TodoStore
    let id: UUID

    private var info: TaskInfo { store.item(id)?.info ?? TaskInfo(title: "") }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            DatePicker("", selection: Binding { info.day ?? Date() } set: { store.plan(id, on: $0) }, displayedComponents: .date)
                .datePickerStyle(.graphical).labelsHidden()
            HStack {
                Toggle("Heure et rappel", isOn: Binding { info.time != nil } set: { on in
                    store.edit(id) { info in
                        info.time = on ? min(23, TaskInfo.calendar.component(.hour, from: Date()) + 1) * 60 : nil
                        if on { info.day = info.day ?? TaskInfo.calendar.startOfDay(for: Date()) }
                    }
                })
                .toggleStyle(.checkbox)
                Spacer()
                if info.time != nil {
                    DatePicker("", selection: Binding { info.moment ?? Date() } set: { date in
                        let c = TaskInfo.calendar.dateComponents([.hour, .minute], from: date)
                        store.edit(id) { $0.time = (c.hour ?? 0) * 60 + (c.minute ?? 0) }
                    }, displayedComponents: .hourAndMinute)
                    .labelsHidden().fixedSize()
                }
            }
            .font(.system(size: 12))
        }
        .padding(14)
        .frame(width: 250)
    }
}

// MARK: - Tableau de bord

/// Les tâches du jour dans « Ma journée ».
struct TodayTasks: View {
    @ObservedObject private var store = TodoStore.shared
    @ObservedObject private var focus = FocusController.shared

    var body: some View {
        let sections = store.sections(.today)
        let open = sections.filter { $0.group != .done }.flatMap(\.items), done = sections.first { $0.group == .done }?.items.count ?? 0
        VStack(alignment: .leading, spacing: 4) {
            if done > 0 {
                HStack(spacing: 8) {
                    ProgressView(value: Double(done), total: Double(done + open.count)).tint(Nacre.glow)
                    Text("\(done) sur \(done + open.count)").font(.system(size: 11).monospacedDigit()).foregroundStyle(.secondary)
                }
                .padding(.bottom, 4)
            }
            if open.isEmpty {
                Text(done > 0 ? String(localized: "Tout est fait pour aujourd'hui.") : String(localized: "Rien de prévu aujourd'hui."))
                    .font(.system(size: 12)).foregroundStyle(.secondary)
            }
            ForEach(open.prefix(8)) { item in
                HStack(spacing: 9) {
                    Button { store.toggle(item.id) } label: {
                        Image(systemName: "circle").font(.system(size: 14)).foregroundStyle(item.info.priority.color)
                            .frame(width: 18, height: 18).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).accessibilityLabel("Marquer comme faite")
                    Text(item.info.title).font(.system(size: 12.5)).lineLimit(1)
                    Spacer(minLength: 6)
                    if let project = ProjectStore.shared.project(tag: item.info.tag) {
                        Circle().fill(project.color).frame(width: 6, height: 6).help(project.name)
                    }
                    if let when = item.info.when(under: .today) {
                        Text(when).font(.system(size: 11).monospacedDigit()).foregroundStyle(item.info.isLate() ? lateColor : Color.secondary)
                    }
                    if !focus.isInSession {
                        Button { focus.startSession(task: item.info.title) } label: {
                            Image(systemName: "scope").font(.system(size: 11)).frame(width: 20, height: 18).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain).foregroundStyle(.secondary)
                        .help("Me concentrer dessus")
                        .accessibilityLabel("Me concentrer dessus")
                    }
                }
                .frame(height: 24)
            }
            Button(open.count > 8 ? String(localized: "Voir les \(open.count) tâches") : String(localized: "Ouvrir la liste")) { TodoPanelController.shared.show(.today) }
                .buttonStyle(.borderless).font(.system(size: 11)).padding(.top, 4)
        }
    }
}
