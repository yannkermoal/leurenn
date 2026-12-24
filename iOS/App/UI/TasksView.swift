import SwiftUI

/// Les tâches, partagées avec le Mac par « Tâches.md » : rangées par échéance, filtrées par jour ou par projet.
struct TasksView: View {
    @Environment(Notebook.self) private var notebook
    @Environment(Router.self) private var router
    @State private var opened: TaskItem?
    @State private var showsDone = false

    var body: some View {
        @Bindable var router = router
        NavigationStack {
            // Relu chaque minute : « Aujourd'hui » devient « En retard » à minuit, app ouverte.
            TimelineView(.everyMinute) { _ in list(now: .now) }
                .background(Nacre.ink)
                .navigationTitle("Tâches")
                .navigationSubtitle(headline)
                .safeAreaInset(edge: .bottom, spacing: 0) { TaskComposer(filter: router.tasks) }
                .toolbar {
                    if notebook.tasks.contains(where: \.line.done) {
                        Menu("Plus", systemImage: "ellipsis") {
                            Button("Effacer les tâches faites", systemImage: "checkmark.circle.badge.xmark") { Task { await notebook.clearDone() } }
                        }
                    }
                }
                .sheet(item: $opened) { TaskSheet(item: $0) }
        }
    }

    private var headline: String {
        let (late, today) = notebook.due
        let parts = [late > 0 ? String(localized: "\(late) en retard") : nil, today > 0 ? String(localized: "\(today) aujourd'hui") : nil].compactMap { $0 }
        if !parts.isEmpty { return parts.joined(separator: " · ") }
        return notebook.remaining == 0 ? "" : String(localized: "\(notebook.remaining) à faire")
    }

    private func list(now: Date) -> some View {
        let sections = TaskBoard.sections(notebook.tasks, filter: router.tasks, now: now) { ($0.info, $0.line.done) }
        let open = sections.filter { $0.group != .done }, done = sections.first { $0.group == .done }?.items ?? []
        return List {
            FilterBar().listRowInsets(EdgeInsets()).listRowBackground(Color.clear).listRowSeparator(.hidden)
            ForEach(open, id: \.group) { section in
                Section {
                    ForEach(section.items) { row($0, in: section.group, now: now) }
                } header: {
                    HStack(spacing: 6) {
                        Text(section.group.title).foregroundStyle(section.group == .late ? Nacre.late : .white)
                        Text(section.items.count, format: .number).foregroundStyle(Nacre.secondary).monospacedDigit()
                    }
                    .font(.subheadline.weight(.semibold)).textCase(nil)
                }
            }
            if !done.isEmpty {
                Section {
                    if showsDone { ForEach(done) { row($0, in: .done, now: now) } }
                } header: {
                    Button { withAnimation { showsDone.toggle() } } label: {
                        HStack(spacing: 6) {
                            Text("Faites")
                            Text(done.count, format: .number).monospacedDigit()
                            Image(systemName: "chevron.right").font(.caption.weight(.semibold)).rotationEffect(.degrees(showsDone ? 90 : 0))
                        }
                        .font(.subheadline.weight(.semibold)).foregroundStyle(Nacre.secondary).textCase(nil)
                        .frame(minHeight: 32).contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .listSectionSpacing(14)
        .scrollContentBackground(.hidden)
        .scrollDismissesKeyboard(.interactively)
        .animation(.default, value: notebook.tasks)
        .animation(.default, value: router.tasks)
        .refreshable { await notebook.load() }
        .overlay { if open.isEmpty { empty(hasDone: !done.isEmpty) } }
    }

    private func row(_ item: TaskItem, in group: TaskGroup, now: Date) -> some View {
        TaskRow(item: item, group: group, now: now) { opened = item }.listRowBackground(Nacre.card)
    }

    @ViewBuilder private func empty(hasDone: Bool) -> some View {
        ContentUnavailableView {
            Label(hasDone ? "Tout est fait" : "Rien à faire ici", systemImage: hasDone ? "checkmark.circle" : "checklist")
        } description: {
            Text("Écrivez comme vous parlez : « Appeler Paul demain à 14h ».")
        }
        .allowsHitTesting(false)
    }
}

// MARK: - Vues de la liste

private struct FilterBar: View {
    @Environment(Notebook.self) private var notebook
    @Environment(Router.self) private var router

    var body: some View {
        let (late, today) = notebook.due
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                pill(Text("Toutes"), count: notebook.remaining, .all)
                pill(Text("Aujourd'hui"), count: late + today, .today)
                pill(Text("À venir"), count: 0, .upcoming)
                ForEach(notebook.taskProjects) { project in
                    pill(Text(verbatim: project.name), dot: project.tint, count: 0, .project(project.tag))
                }
            }
            .padding(.vertical, 2)
            .padding(.trailing, 24)
        }
        .scrollIndicators(.hidden)
        // Le dernier filtre s'efface au bord : on voit qu'il y en a d'autres.
        .mask { HStack(spacing: 0) { Color.black; LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing).frame(width: 24) } }
    }

    private func pill(_ title: Text, dot: Color? = nil, count: Int, _ filter: TaskFilter) -> some View {
        let isOn = router.tasks == filter
        return Button { router.tasks = filter } label: {
            HStack(spacing: 6) {
                if let dot { Circle().fill(dot).frame(width: 8, height: 8) }
                title.lineLimit(1)
                if count > 0 { Text(count, format: .number).foregroundStyle(Nacre.secondary).monospacedDigit() }
            }
            .font(.subheadline.weight(.medium))
            .foregroundStyle(isOn ? .white : Nacre.secondary)
            .padding(.horizontal, 14).frame(minHeight: 36)
            .card(active: isOn, radius: 18, fill: isOn ? Color.white.opacity(0.10) : Nacre.card)
            .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

struct TaskRow: View {
    @Environment(Notebook.self) private var notebook
    @Environment(PhoneAI.self) private var ai
    let item: TaskItem
    let group: TaskGroup
    let now: Date
    let open: () -> Void
    @State private var isSplitting = false

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            TaskCheck(item: item)
            VStack(alignment: .leading, spacing: 3) {
                Text(item.info.title).strikethrough(item.line.done).foregroundStyle(item.line.done ? Nacre.secondary : .white)
                TaskDetails(info: item.info, isLate: !item.line.done && item.info.isLate(now: now), under: group, now: now)
            }
            .padding(.vertical, 3)
            Spacer(minLength: 0)
            if isSplitting { ProgressView().controlSize(.small).padding(.top, 4) }
        }
        .contentShape(.rect)
        .onTapGesture(perform: open)
        .accessibilityElement(children: .contain)
        .accessibilityAction(named: "Modifier", open)
        .swipeActions(edge: .leading, allowsFullSwipe: true) {
            Button(item.line.done ? "À refaire" : "Fait", systemImage: item.line.done ? "arrow.uturn.backward" : "checkmark") { Task { await notebook.toggle(item) } }
                .tint(Nacre.glow)
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            // Sans teinte à lui, le bouton prend le violet de l'app.
            Button("Supprimer", systemImage: "trash", role: .destructive) { Task { await notebook.remove(item) } }.tint(.red)
            if !item.line.done, group != .tomorrow { Button("Demain", systemImage: "sunrise") { plan(1) }.tint(.indigo) }
            if !item.line.done, group != .today { Button("Aujourd'hui", systemImage: "sun.max") { plan(0) }.tint(.orange) }
        }
        .contextMenu { if !item.line.done { menu } }
        .sensoryFeedback(.selection, trigger: item.line.done)
    }

    @ViewBuilder private var menu: some View {
        Section("Échéance") {
            Button("Aujourd'hui", systemImage: "sun.max") { plan(0) }
            Button("Demain", systemImage: "sunrise") { plan(1) }
            Button("Dans une semaine", systemImage: "calendar") { plan(7) }
            if item.info.day != nil { Button("Sans date", systemImage: "calendar.badge.minus") { plan(nil) } }
        }
        Menu("Priorité", systemImage: "flag") {
            ForEach(TaskInfo.Priority.allCases, id: \.self) { priority in
                Button(priority.label) { Task { await notebook.edit(item) { $0.priority = priority } } }
            }
        }
        if !notebook.taskProjects.isEmpty {
            Menu("Projet", systemImage: "folder") {
                ForEach(notebook.taskProjects) { project in Button(project.name) { Task { await notebook.edit(item) { $0.tag = project.tag } } } }
                if item.info.tag != nil { Button("Aucun projet") { Task { await notebook.edit(item) { $0.tag = nil } } } }
            }
        }
        if ai.hasKey { Button("Découper en étapes", systemImage: "sparkles") { Task { await split() } } }
        Button("Supprimer", systemImage: "trash", role: .destructive) { Task { await notebook.remove(item) } }.tint(.red)
    }

    private func plan(_ days: Int?) { Task { await notebook.plan(item, inDays: days) } }

    private func split() async {
        guard let client = ai.client, !isSplitting else { return }
        isSplitting = true
        defer { isSplitting = false }
        do {
            let steps = TaskPrompt.steps(in: try await client.complete(system: TaskPrompt.split, prompt: item.info.title, maxTokens: 2000), of: item.info)
            if steps.isEmpty { notebook.problem = String(localized: "Cette tâche tient déjà en une seule étape.") } else { await notebook.insert(steps, before: item) }
        } catch {
            notebook.problem = error.localizedDescription
        }
    }
}

/// Le rond à cocher : sa couleur dit la priorité.
struct TaskCheck: View {
    @Environment(Notebook.self) private var notebook
    let item: TaskItem

    var body: some View {
        Button { Task { await notebook.toggle(item) } } label: {
            Image(systemName: item.line.done ? "checkmark.circle.fill" : "circle")
                .font(.title3)
                .foregroundStyle(item.line.done ? Nacre.glow : item.info.priority.tint)
                .contentTransition(.symbolEffect(.replace))
                .frame(width: 30, height: 30)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(item.line.done ? "Remettre à faire" : "Marquer comme faite")
        .accessibilityValue(item.info.title)
    }
}

/// « Demain à 14:00 · toutes les semaines · Refonte site »
struct TaskDetails: View {
    @Environment(Notebook.self) private var notebook
    let info: TaskInfo
    let isLate: Bool
    var under: TaskGroup?
    let now: Date

    var body: some View {
        let when = info.when(now: now, under: under), project = notebook.project(info.tag)
        if when != nil || project != nil || info.repeats != nil {
            HStack(spacing: 10) {
                if let when { Text(when).foregroundStyle(isLate ? Nacre.late : Nacre.secondary).monospacedDigit() }
                if let rule = info.repeats { Image(systemName: "repeat").accessibilityLabel(rule.label) }
                if let project {
                    HStack(spacing: 5) {
                        Circle().fill(project.tint).frame(width: 7, height: 7)
                        Text(project.name).lineLimit(1)
                    }
                }
            }
            .font(.footnote).foregroundStyle(Nacre.secondary)
        }
    }
}

// MARK: - Écrire une tâche

/// Le champ du bas : ce qui est compris s'affiche en pastilles, un appui sur l'une d'elles la refuse.
private struct TaskComposer: View {
    @Environment(Notebook.self) private var notebook
    let filter: TaskFilter
    @State private var draft = ""
    @State private var refused: Set<TaskEntry.Kind> = []
    @FocusState private var isWriting: Bool

    var body: some View {
        VStack(spacing: 10) {
            if let undo = notebook.undo { undoBar(undo) }
            if isWriting || !draft.isEmpty { chips }
            HStack(spacing: 12) {
                Image(systemName: "plus").font(.body.weight(.semibold)).foregroundStyle(Nacre.glow)
                TextField("Appeler Paul demain à 14h", text: $draft, axis: .vertical)
                    .lineLimit(1...4)
                    .focused($isWriting)
                    .submitLabel(.done)
                    .onChange(of: draft) { old, new in
                        if new.isEmpty { refused = [] }
                        // Champ sur plusieurs lignes : « Terminé » insère un retour, il sert à valider.
                        if new.hasSuffix("\n"), new.dropLast() == old { draft = old; add() }
                    }
                    .accessibilityLabel("Nouvelle tâche")
                if !isBlank {
                    Button(action: add) {
                        Image(systemName: "arrow.up").font(.body.weight(.bold)).foregroundStyle(.black)
                            .frame(width: 34, height: 34).background(.white, in: .circle)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Ajouter la tâche")
                }
            }
            .padding(.leading, 18).padding(.trailing, 9)
            .frame(minHeight: 52)
            .glassEffect(.regular.interactive(), in: .rect(cornerRadius: 26))
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        // La liste s'efface sous la saisie : rien ne se lit au travers.
        .background {
            VStack(spacing: 0) {
                LinearGradient(colors: [Nacre.ink.opacity(0), Nacre.ink], startPoint: .top, endPoint: .bottom).frame(height: 28)
                Nacre.ink
            }
            .padding(.top, -22)
            .ignoresSafeArea()
        }
        .animation(.snappy(duration: 0.2), value: isWriting)
        .animation(.snappy(duration: 0.2), value: notebook.undo)
    }

    private var isBlank: Bool { draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    private func add() {
        let text = draft, ignoring = refused
        draft = ""
        // Le clavier reste ouvert : on note souvent plusieurs tâches d'affilée.
        isWriting = !text.isEmpty
        Task { await notebook.addTask(text, ignoring: ignoring, in: filter) }
    }

    @ViewBuilder private var chips: some View {
        let count = TaskEntry.lines(draft).count
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                if count > 1 {
                    chip("checklist", String(localized: "\(count) tâches"))
                } else {
                    let info = isBlank ? TaskInfo(title: "") : TaskEntry(draft, ignoring: refused, in: filter).info
                    understood(info)
                    suggestions(info)
                }
            }
        }
        .scrollIndicators(.hidden)
        .scrollClipDisabled()
    }

    @ViewBuilder private func understood(_ info: TaskInfo) -> some View {
        if let day = info.day { chip("calendar", TaskInfo.label(day), refuse: info.repeats == nil ? .day : nil) }
        if let time = info.time { chip("bell", TaskInfo.clock(time), refuse: .time) }
        if let rule = info.repeats { chip("repeat", rule.label, refuse: .repeats) }
        if let project = notebook.project(info.tag) { chip(nil, project.name, tint: project.tint) }
        if info.priority != .normal { chip("flag.fill", info.priority.short, tint: info.priority.tint, refuse: .priority) }
    }

    /// Ce qui manque, à portée de pouce. Un appui écrit le mot dans la phrase.
    @ViewBuilder private func suggestions(_ info: TaskInfo) -> some View {
        if info.day == nil {
            suggestion("Aujourd'hui") { write(String(localized: "aujourd'hui")) }
            suggestion("Demain") { write(String(localized: "demain")) }
        }
        if info.tag == nil, !notebook.taskProjects.isEmpty {
            Menu {
                ForEach(notebook.taskProjects) { project in Button(project.name) { write("#" + project.tag) } }
            } label: { outline("Projet") }
        }
        if info.priority == .normal { suggestion("Priorité") { refused.remove(.priority); write("!!") } }
    }

    private func write(_ word: String) {
        if word != "!!" { refused.subtract([.day]) }
        draft = draft.trimmingCharacters(in: .whitespaces)
        draft += (draft.isEmpty ? "" : " ") + word + " "
        isWriting = true
    }

    private func chip(_ icon: String?, _ title: String, tint: Color = .white, refuse kind: TaskEntry.Kind? = nil) -> some View {
        Button { if let kind { refused.insert(kind) } } label: {
            HStack(spacing: 6) {
                if let icon { Image(systemName: icon).foregroundStyle(tint) } else { Circle().fill(tint).frame(width: 8, height: 8) }
                Text(title).lineLimit(1)
                if kind != nil { Image(systemName: "xmark").font(.caption2.weight(.bold)).foregroundStyle(Nacre.secondary) }
            }
            .font(.footnote.weight(.semibold))
            .padding(.horizontal, 12).frame(minHeight: 34)
            .background(Color(white: 0.2), in: .capsule)
        }
        .buttonStyle(.plain)
        .allowsHitTesting(kind != nil)
        .accessibilityHint(kind == nil ? Text(verbatim: "") : Text("Ne pas en tenir compte"))
    }

    private func suggestion(_ title: LocalizedStringKey, action: @escaping () -> Void) -> some View {
        Button(action: action) { outline(title) }.buttonStyle(.plain)
    }

    private func outline(_ title: LocalizedStringKey) -> some View {
        Text(title).font(.footnote.weight(.medium)).foregroundStyle(Nacre.secondary)
            .padding(.horizontal, 12).frame(minHeight: 34)
            .background(Nacre.ink, in: .capsule)
            .overlay { Capsule().strokeBorder(Color.white.opacity(0.18), lineWidth: 0.5) }
            .contentShape(.capsule)
    }

    private func undoBar(_ undo: Notebook.Undo) -> some View {
        HStack {
            Text(undo.message).lineLimit(1)
            Spacer()
            Button("Annuler") { Task { await notebook.undoLast() } }.fontWeight(.semibold).foregroundStyle(Nacre.glow)
        }
        .font(.subheadline)
        .padding(.horizontal, 18).frame(minHeight: 44)
        .background(Color(white: 0.16), in: .capsule)
        .transition(.opacity)
        .task(id: undo.id) {
            try? await Task.sleep(for: .seconds(5))
            if !Task.isCancelled { notebook.forget(undo) }
        }
    }
}

// MARK: - Une tâche

/// La fiche d'une tâche. Elle s'enregistre en se fermant.
private struct TaskSheet: View {
    @Environment(Notebook.self) private var notebook
    @Environment(\.dismiss) private var dismiss
    let item: TaskItem
    @State private var info: TaskInfo
    @State private var isDeleted = false

    init(item: TaskItem) {
        self.item = item
        _info = State(initialValue: item.info)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section { TextField("Tâche", text: $info.title, axis: .vertical).font(.title3.weight(.semibold)).lineLimit(1...5) }
                Section {
                    Toggle("Date", systemImage: "calendar", isOn: hasDay)
                    if info.day != nil {
                        DatePicker("Jour", selection: Binding { info.day ?? today } set: { info.day = TaskInfo.calendar.startOfDay(for: $0) }, displayedComponents: .date)
                        Toggle("Heure", systemImage: "bell", isOn: hasTime)
                        if info.time != nil { DatePicker("Rappel", selection: time, displayedComponents: .hourAndMinute) }
                        Picker("Répéter", systemImage: "repeat", selection: $info.repeats) {
                            Text("Jamais").tag(TaskInfo.Repeat?.none)
                            ForEach(rules, id: \.self) { Text($0.label).tag(Optional($0)) }
                        }
                    }
                }
                Section {
                    Picker("Priorité", systemImage: "flag", selection: $info.priority) {
                        ForEach(TaskInfo.Priority.allCases, id: \.self) { Text($0.short).tag($0) }
                    }
                    if !notebook.taskProjects.isEmpty {
                        Picker("Projet", systemImage: "folder", selection: tag) {
                            Text("Aucun").tag(String?.none)
                            ForEach(notebook.taskProjects) { Text($0.name).tag(Optional($0.tag)) }
                        }
                    }
                }
                Section {
                    Button("Supprimer la tâche", role: .destructive) {
                        isDeleted = true
                        dismiss()
                        Task { await notebook.remove(item) }
                    }
                }
            }
            .animation(.default, value: info.day == nil)
            .animation(.default, value: info.time == nil)
            .scrollContentBackground(.hidden)
            .background(Nacre.ink)
            .navigationTitle("Modifier la tâche")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Terminé") { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
        .onDisappear(perform: save)
    }

    private func save() {
        guard !isDeleted else { return }
        var new = info
        new.title = info.title.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard !new.title.isEmpty else { return }
        Task { await notebook.edit(item) { $0 = new } }
    }

    private var today: Date { TaskInfo.calendar.startOfDay(for: .now) }

    /// Une règle qui n'est pas dans la liste (« toutes les 6 semaines ») y reste tant qu'elle est choisie.
    private var rules: [TaskInfo.Repeat] {
        let usual: [TaskInfo.Repeat] = [.init(.day), .init(.weekday), .init(.week), .init(.week, count: 2), .init(.month), .init(.year)]
        return usual + (item.info.repeats.map { usual.contains($0) ? [] : [$0] } ?? [])
    }

    private var tag: Binding<String?> {
        Binding { notebook.project(info.tag)?.tag } set: { info.tag = $0 }
    }

    private var hasDay: Binding<Bool> {
        Binding { info.day != nil } set: { isOn in
            info.day = isOn ? today : nil
            if !isOn { info.time = nil; info.repeats = nil }
        }
    }

    private var hasTime: Binding<Bool> {
        Binding { info.time != nil } set: { isOn in
            // La prochaine heure ronde.
            info.time = isOn ? min(23, TaskInfo.calendar.component(.hour, from: .now) + 1) * 60 : nil
        }
    }

    private var time: Binding<Date> {
        Binding { TaskInfo.calendar.date(byAdding: .minute, value: info.time ?? 0, to: today) ?? today } set: { date in
            let parts = TaskInfo.calendar.dateComponents([.hour, .minute], from: date)
            info.time = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
        }
    }
}

// MARK: - Accueil

/// Les tâches du jour sur l'accueil : trois au plus, à cocher d'un appui.
struct TodayCard: View {
    @Environment(Notebook.self) private var notebook
    @Environment(Router.self) private var router

    var body: some View {
        TimelineView(.everyMinute) { _ in
            let now = Date.now
            let items = TaskBoard.sections(notebook.tasks, filter: .today, now: now) { ($0.info, $0.line.done) }.filter { $0.group != .done }.flatMap(\.items)
            if !items.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    Button { router.show(.today) } label: {
                        HStack {
                            Text("À faire aujourd'hui").font(.headline)
                            Spacer()
                            Text(items.count, format: .number).foregroundStyle(Nacre.secondary).monospacedDigit()
                            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Nacre.secondary)
                        }
                        .frame(minHeight: 28).contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    ForEach(items.prefix(3)) { item in
                        HStack(alignment: .top, spacing: 10) {
                            TaskCheck(item: item)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.info.title).lineLimit(2)
                                TaskDetails(info: item.info, isLate: item.info.isLate(now: now), under: .today, now: now)
                            }
                            .padding(.top, 3)
                        }
                    }
                }
                .padding(18)
                .frame(maxWidth: .infinity, alignment: .leading)
                .card()
            }
        }
    }
}

// MARK: - Couleurs

extension TaskInfo.Priority {
    var tint: Color {
        switch self {
        case .high: Color(red: 1, green: 0.42, blue: 0.40)
        case .medium: Color(red: 1, green: 0.74, blue: 0.36)
        case .low: Color(red: 0.45, green: 0.70, blue: 1)
        case .normal: Nacre.secondary
        }
    }
}

extension ProjectTag {
    /// La couleur du projet sur le Mac ; gris pour un projet que seules les tâches connaissent.
    var tint: Color {
        guard color.count == 6, let value = Int(color, radix: 16) else { return Nacre.secondary }
        return Color(red: Double(value >> 16 & 255) / 255, green: Double(value >> 8 & 255) / 255, blue: Double(value & 255) / 255)
    }
}
