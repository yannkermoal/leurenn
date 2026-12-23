import AppIntents

/// « Dis Siri, note une idée dans Leurenn » : Siri demande l'idée et la range en post-it, sans ouvrir l'app.
struct AddIdeaIntent: AppIntent {
    static let title: LocalizedStringResource = "Noter une idée"
    static let description = IntentDescription("Ajoute un post-it au carnet, sans ouvrir l'app.")
    static let supportedModes: IntentModes = .background
    /// Même iPhone verrouillé : on ajoute une idée, on n'en montre aucune.
    static let authenticationPolicy: IntentAuthenticationPolicy = .alwaysAllowed

    @Parameter(title: "Idée", inputOptions: String.IntentInputOptions(capitalizationType: .sentences, multiline: true),
               requestValueDialog: "Quelle est votre idée ?")
    var text: String

    static var parameterSummary: some ParameterSummary { Summary("Noter \(\.$text)") }

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let idea = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !idea.isEmpty else { throw $text.needsValueError("Quelle est votre idée ?") }
        try await Notebook.shared.receive(idea)
        // Relue à voix haute quand on ne regarde pas l'écran, en voiture par exemple.
        let echo = idea.count > 90 ? idea.prefix(90) + "…" : idea[...]
        return .result(dialog: IntentDialog(full: "C'est noté : \(String(echo))", supporting: "C'est noté."))
    }
}

/// Raccourcis proposés d'office dans Siri, Spotlight, l'app Raccourcis et le bouton Action.
/// Apple impose le nom de l'app dans chaque phrase. Traductions : `AppShortcuts.strings`.
struct TouchPresentShortcuts: AppShortcutsProvider {
    static let shortcutTileColor: ShortcutTileColor = .purple

    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: AddIdeaIntent(),
            phrases: [
                "Note une idée dans \(.applicationName)",
                "Noter une idée dans \(.applicationName)",
                "Ajoute une idée dans \(.applicationName)",
                "Ajoute une idée à \(.applicationName)",
                "Nouvelle idée dans \(.applicationName)",
            ],
            shortTitle: "Noter une idée",
            systemImageName: "lightbulb"
        )
        AppShortcut(
            intent: AddTaskIntent(),
            phrases: [
                "Ajoute une tâche dans \(.applicationName)",
                "Ajoute une tâche à \(.applicationName)",
                "Ajouter une tâche dans \(.applicationName)",
                "Nouvelle tâche dans \(.applicationName)",
            ],
            shortTitle: "Ajouter une tâche",
            systemImageName: "checklist"
        )
        AppShortcut(
            intent: TodayTasksIntent(),
            phrases: [
                "Qu'ai-je à faire dans \(.applicationName)",
                "Mes tâches du jour dans \(.applicationName)",
                "Lis mes tâches dans \(.applicationName)",
            ],
            shortTitle: "Mes tâches du jour",
            systemImageName: "sun.max"
        )
        AppShortcut(
            intent: AskVaultIntent(),
            phrases: [
                "Pose une question à \(.applicationName)",
                "Poser une question à \(.applicationName)",
                "Demande à \(.applicationName)",
                "Interroge \(.applicationName)",
                "Cherche dans \(.applicationName)",
            ],
            shortTitle: "Poser une question",
            systemImageName: "sparkle.magnifyingglass"
        )
    }
}
