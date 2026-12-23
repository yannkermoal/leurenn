import AppIntents

/// « Dis Siri, pose une question à Leurenn » : l'iPhone ou le Mac cherche dans vos bibliothèques, Siri lit la réponse.
struct AskVaultIntent: AppIntent {
    static let title: LocalizedStringResource = "Poser une question"
    static let description = IntentDescription("Cherche la réponse dans vos bibliothèques.")
    static let supportedModes: IntentModes = .background
    /// La réponse vient de vos documents : iPhone verrouillé, iOS demande d'abord de le déverrouiller.
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

    @Parameter(title: "Question", inputOptions: String.IntentInputOptions(capitalizationType: .sentences, multiline: true),
               requestValueDialog: "Quelle est votre question ?")
    var text: String

    static var parameterSummary: some ParameterSummary { Summary("Demander \(\.$text)") }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        await Shelf.shared.load()
        guard PhoneDesk.shared.hasSomeone else { return .result(dialog: "Reliez votre Mac ou ajoutez votre clé Claude dans Leurenn.") }
        guard let id = Vault.shared.ask(text) else { throw $text.needsValueError("Quelle est votre question ?") }
        // Siri abandonne une action trop longue : au-delà, la réponse arrive dans l'app.
        let question = await Vault.shared.wait(for: id, atMost: 20)
        guard let answer = question?.answer else {
            return .result(dialog: "Votre Mac ne répond pas. La question est gardée : elle partira quand vous ouvrirez Leurenn près de lui.")
        }
        guard answer.isOver else { return .result(dialog: "La réponse n'est pas encore prête. Elle vous attend dans Leurenn.") }
        if let message = answer.message, answer.state == .failed { return .result(dialog: IntentDialog(stringLiteral: message)) }
        let spoken = answer.spoken
        if !spoken.isEmpty { return .result(dialog: IntentDialog(stringLiteral: Self.cut(spoken, 700))) }
        guard let first = answer.sources.first else { return .result(dialog: "Rien dans vos bibliothèques sur ce sujet.") }
        return .result(dialog: "Dans \(first.place) : \(Self.cut(first.text, 400))")
    }

    private static func cut(_ text: String, _ length: Int) -> String { text.count > length ? text.prefix(length) + "…" : text }
}
