import AppIntents

/// « Dis Siri, ajoute une tâche dans Leurenn » : la phrase est comprise comme dans l'app, date et projet compris.
struct AddTaskIntent: AppIntent {
    static let title: LocalizedStringResource = "Ajouter une tâche"
    static let description = IntentDescription("Ajoute une tâche à la liste, avec sa date si vous la dites, sans ouvrir l'app.")
    static let supportedModes: IntentModes = .background
    /// Même iPhone verrouillé : on ajoute une tâche, on n'en montre aucune.
    static let authenticationPolicy: IntentAuthenticationPolicy = .alwaysAllowed

    @Parameter(title: "Tâche", inputOptions: String.IntentInputOptions(capitalizationType: .sentences, multiline: true),
               requestValueDialog: "Que faut-il faire ?")
    var text: String

    static var parameterSummary: some ParameterSummary { Summary("Ajouter la tâche \(\.$text)") }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let lines = TaskEntry.lines(text).map(TaskEntry.spoken)
        guard !lines.isEmpty else { throw $text.needsValueError("Que faut-il faire ?") }
        let notebook = Notebook.shared
        await notebook.load()
        let added = await notebook.addTask(lines.joined(separator: "\n"))
        if added.isEmpty, let problem = notebook.problem { return .result(dialog: IntentDialog(stringLiteral: problem)) }
        await TaskAlarms.shared.refresh(notebook)
        guard let first = added.first else { return .result(dialog: "Cette tâche est déjà dans votre liste.") }
        guard added.count == 1 else { return .result(dialog: "\(added.count) tâches ajoutées.") }
        // Relue avec ce qui a été compris : on voit ou on entend tout de suite une date mal prise.
        let echo = [first.title, first.when(), notebook.project(first.tag)?.name].compactMap { $0 }.joined(separator: ", ")
        return .result(dialog: "C'est noté : \(echo)")
    }
}

/// « Dis Siri, qu'ai-je à faire dans Leurenn » : les tâches en retard et du jour, lues à voix haute.
struct TodayTasksIntent: AppIntent {
    static let title: LocalizedStringResource = "Mes tâches du jour"
    static let description = IntentDescription("Lit les tâches en retard et celles d'aujourd'hui.")
    static let supportedModes: IntentModes = .background
    /// La liste est personnelle : iPhone verrouillé, iOS demande d'abord de le déverrouiller.
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        await Notebook.shared.load()
        return .result(dialog: IntentDialog(stringLiteral: Self.spoken(Notebook.shared.tasks)))
    }

    static func spoken(_ tasks: [TaskItem], now: Date = .now) -> String {
        let sections = TaskBoard.sections(tasks, filter: .today, now: now) { ($0.info, $0.line.done) }
        func titles(_ group: TaskGroup) -> [String] {
            (sections.first { $0.group == group }?.items ?? []).map { item in
                guard group == .today, let time = item.info.time else { return item.info.title }
                return String(localized: "\(item.info.title) à \(TaskInfo.clock(time))")
            }
        }
        let late = titles(.late), today = titles(.today)
        guard !(late + today).isEmpty else { return String(localized: "Rien de prévu aujourd'hui.") }
        func list(_ titles: [String]) -> String {
            titles.prefix(6).joined(separator: ", ") + (titles.count > 6 ? String(localized: ", et \(titles.count - 6) de plus") : "")
        }
        return [today.isEmpty ? nil : String(localized: "Aujourd'hui : \(list(today))."), late.isEmpty ? nil : String(localized: "En retard : \(list(late)).")]
            .compactMap { $0 }.joined(separator: " ")
    }
}
