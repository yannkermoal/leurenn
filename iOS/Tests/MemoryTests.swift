import Foundation
import Testing
@testable import TouchPresent

/// L'écoute ne fait pas rédiger deux fois la même réponse, et ne se trompe pas de question.
@MainActor
struct MemoryTests {
    private let library = UUID()
    private let folder = FileManager.default.temporaryDirectory.appending(path: "memoire-\(UUID().uuidString)")

    // MARK: Reconnaître une question

    @Test(arguments: [
        ("Combien coûte l'installation ?", "Quel est le prix de l'installation ?"),
        ("Quelle est la durée de la garantie ?", "La garantie dure combien de temps ?"),
        ("Quels sont les tarifs de l'abonnement ?", "Combien coûte l'abonnement ?"),
        ("How much does the installation cost?", "What is the price of the installation?"),
    ]) func theSameQuestionInOtherWords(_ one: String, _ other: String) { #expect(QuestionShape.sure(one, other)) }

    /// Une réponse à côté est pire qu'une réponse à rédiger : ces questions se ressemblent, et n'ont pas la même réponse.
    @Test(arguments: [
        ("Livrez-vous à Lyon ?", "Livrez-vous à Marseille ?"),
        ("Quel est le chiffre d'affaires de 2025 ?", "Quel est le chiffre d'affaires de 2026 ?"),
        ("Combien coûte l'installation ?", "Combien de temps prend l'installation ?"),
        ("Combien coûte l'installation ?", "Combien coûte l'installation pour les écoles ?"),
        ("Quel est le budget IA ?", "Quel est le budget RH ?"),
        ("Quel est le prix avec installation ?", "Quel est le prix sans installation ?"),
        ("Combien coûte le trajet de Paris à Lyon ?", "Combien coûte le trajet de Lyon à Paris ?"),
        ("Combien coûte l'hébergement par mois ?", "Combien coûte l'hébergement par an ?"),
        ("Quel est le prix du port ?", "Quel est le prix de la porte ?"),
        ("Combien coûte le projet ?", "Combien a coûté le projet ?"),
        ("How much does the project cost?", "How much did the project cost?"),
        ("Quand peut-on payer la facture ?", "Quand faut-il payer la facture ?"),
        ("Quel est le prix de notre offre ?", "Quel est le prix de votre offre ?"),
        ("Quelle est la durée de leur contrat ?", "Quelle est la durée du contrat ?"),
        ("Combien coûte-t-il par mois ?", "Combien coûte-t-elle par mois ?"),
        ("Pourquoi changer d'hébergeur ?", "Comment changer d'hébergeur ?"),
        ("Combien de clients avons-nous ?", "Combien de clients avons-nous perdus ?"),
        ("Quel est le délai de livraison ?", "Quel est le délai de livraison en Suisse ?"),
        ("Quel est le prix HT de la formation ?", "Quel est le prix TTC de la formation ?"),
        ("Et pour les écoles ?", "Et pour les écoles ?"),
        ("Combien ça coûte ?", "Combien ça coûte ?"),
    ]) func closeQuestionsStayApart(_ one: String, _ other: String) { #expect(!QuestionShape.sure(one, other)) }

    @Test func onlyANumberAloneIsAChoice() {
        #expect(MemoryPrompt.pick(in: "[2]", of: 3) == 1 && MemoryPrompt.pick(in: " 1.\n", of: 1) == 0)
        for raw in ["AUCUNE", "[4]", "[0]", "La 2 convient", "", "[1] ou [2]"] { #expect(MemoryPrompt.pick(in: raw, of: 3) == nil) }
    }

    @Test func anExtractSpeaksOfWhatIsAsked() {
        let text = "Pose\nLa pose est faite par nos équipes. Elle coûte 450 € par site. Comptez deux jours de travail. La garantie est de 3 ans."
        #expect(DocumentExtract.fits("Combien coûte la pose ?", text) && DocumentExtract.window(text, for: "Combien coûte la pose ?", limit: 90).contains("450 €"))
        #expect(DocumentExtract.window(text, for: "Quelle est la durée de la garantie ?", limit: 40) == "… La garantie est de 3 ans.")
        #expect(!DocumentExtract.fits("Combien coûte l'abonnement ?", text) && !DocumentExtract.fits("Et ça coûte combien ?", text))
        #expect(!DocumentExtract.fits("Combien coûte la pose ?", "La pose est faite par nos équipes."))
    }

    // MARK: Pendant une écoute

    private func stream(_ text: String) -> String { FakeClaude.stream([FakeClaude.start] + FakeClaude.text(text) + FakeClaude.end) }

    private struct Room {
        var desk: PhoneDesk, memory: AnswerMemory, shelf: Shelf, settings: UserDefaults, name: String
        /// Les demandes de rédaction, et celles qui vérifient seulement.
        var written: Int { FakeClaude.sent(name).filter { !String(decoding: $0.1, as: UTF8.self).contains("claude-haiku") }.count }
        var judged: Int { FakeClaude.sent(name).count - written }
    }

    private func room(_ thrift: AnswerThrift, judge: String = "AUCUNE", meaning: (any Meaning)? = nil) async throws -> Room {
        let shelf = Shelf(file: folder.appending(path: "index.sqlite"), meaning: meaning) { nil }
        await fill(shelf, "L'abonnement est à 40 euros par mois.")
        let settings = try #require(UserDefaults(suiteName: UUID().uuidString))
        settings.set(thrift.rawValue, forKey: AnswerThrift.key)
        let (session, name) = FakeClaude.session(.init(body: stream("Q : Combien coûte l'abonnement ?\nR : Quarante euros par mois.\nS : [1]"), judge: stream(judge)))
        let ai = PhoneAI(store: .init(read: { "sk-ant-essai" }, save: { _ in true }), settings: settings, session: session)
        let memory = AnswerMemory(file: folder.appending(path: "memoire.json"), settings: settings)
        return Room(desk: PhoneDesk(ai: ai, shelf: shelf, memory: memory, settings: settings) { false }, memory: memory, shelf: shelf, settings: settings, name: name)
    }

    private func fill(_ shelf: Shelf, _ price: String) async {
        let documents = [ShelfCatalog.Document(path: "Tarifs.md", stamp: UUID().uuidString, passages: 1), .init(path: "Contrat.md", stamp: "1", passages: 1)]
        _ = await shelf.index.missing(from: ShelfCatalog(libraries: [.init(id: library, name: "Commerce", documents: documents)], cards: []))
        await shelf.index.replace(documents, in: library, with: [
            ShelfPassage(path: "Tarifs.md", title: "Prix", body: price, page: 0, context: ""),
            ShelfPassage(path: "Contrat.md", title: "Contrat", body: "L'abonnement s'arrête à tout moment, sans frais.", page: 0, context: ""),
        ])
        await shelf.load()
    }

    private func ask(_ room: Room, _ question: String, context: String = "", fresh: Bool = false) async -> Suggestion {
        var last = Suggestion(question: question)
        await room.desk.suggest(SuggestionRequest(id: UUID(), question: question, context: context, fresh: fresh), slide: nil) { last = $0 }
        return last
    }

    @Test func offItAlwaysWrites() async throws {
        let room = try await room(.off)
        for _ in 0..<2 { #expect(await ask(room, "Quel est le prix de l'abonnement ?").saved == nil) }
        #expect(room.written == 2 && room.judged == 0 && room.memory.answers.isEmpty)
    }

    @Test func aQuestionAlreadyAnsweredIsNotWrittenAgain() async throws {
        let room = try await room(.memory)
        #expect(await ask(room, "Quel est le prix de l'abonnement ?").saved == nil && room.memory.answers.count == 1)
        let again = await ask(room, "Quels sont les tarifs de l'abonnement ?")
        #expect(again.saved == .memory && again.answer == "Quarante euros par mois." && again.sources.first?.file?.path == "Tarifs.md")
        #expect(room.written == 1 && room.judged == 0 && room.memory.spared == 1)
        // Elle survit à la fermeture de l'app.
        #expect(AnswerMemory(file: folder.appending(path: "memoire.json"), settings: room.settings).answers.count == 1)
    }

    /// Trop différente pour être sûr : Haiku tranche. Dite pareil ensuite, elle est reconnue sans lui.
    @Test func haikuConfirmsAnotherWording() async throws {
        let room = try await room(.memory, judge: "[1]")
        _ = await ask(room, "Quel est le prix de l'abonnement ?")
        let wording = "Est-ce que votre abonnement revient cher chaque mois ?"
        #expect(await ask(room, wording).saved == .memory && room.judged == 1 && room.written == 1)
        #expect(await ask(room, wording).saved == .memory && room.judged == 1)
    }

    /// Aucun mot en commun avec « Combien coûte l'abonnement ? » : seul le sens la rapproche, puis Haiku tranche.
    @Test func theSenseFindsWhatWordsMiss() async throws {
        let blind = try await room(.memory, judge: "[1]"), seeing = try await room(.memory, judge: "[1]", meaning: FakeMeaning())
        for room in [blind, seeing] { _ = await ask(room, "Quel est le prix de l'abonnement ?") }
        #expect(seeing.memory.answers.first?.sense != nil)
        #expect(await ask(blind, "Quels tarifs pratiquez-vous ?").saved == nil && blind.judged == 0)
        #expect(await ask(seeing, "Quels tarifs pratiquez-vous ?").saved == .memory && seeing.judged == 1 && seeing.written == 1)
    }

    @Test func haikuRefusesAndTheAnswerIsWritten() async throws {
        let room = try await room(.memory)
        _ = await ask(room, "Quel est le prix de l'abonnement ?")
        #expect(await ask(room, "Peut-on arrêter l'abonnement ?").saved == nil && room.judged == 1 && room.written == 2)
    }

    /// Le tarif a changé dans le document : l'ancienne réponse ne ressort plus.
    @Test func aChangedDocumentForgetsTheAnswer() async throws {
        let room = try await room(.memory)
        _ = await ask(room, "Quel est le prix de l'abonnement ?")
        await fill(room.shelf, "L'abonnement passe à 50 euros par mois.")
        #expect(await ask(room, "Combien coûte l'abonnement ?").saved == nil && room.written == 2)
    }

    @Test func anotherAnswerReplacesTheOneInMemory() async throws {
        let room = try await room(.memory)
        _ = await ask(room, "Combien coûte l'abonnement ?")
        #expect(await ask(room, "Quel est le prix de l'abonnement ?").saved == .memory && room.memory.spared == 1)
        #expect(await ask(room, "Quel est le prix de l'abonnement ?", fresh: true).saved == nil)
        #expect(room.written == 2 && room.memory.spared == 0 && room.memory.answers.count == 1)
        // L'écran montre la question gardée, pas celle entendue : c'est elle qui revient.
        let shown = await ask(room, "Quel est le tarif de l'abonnement ?"), kept = room.memory.answers.first?.id
        #expect(shown.saved == .memory && shown.question == "Combien coûte l'abonnement ?" && room.memory.spared == 1)
        _ = await ask(room, shown.question, fresh: true)
        #expect(room.memory.spared == 0 && room.memory.answers.count == 1 && room.memory.answers.first?.id != kept)
    }

    @Test func anExtractWaitsForYouToAskForMore() async throws {
        let room = try await room(.extracts)
        let shown = await ask(room, "Combien coûte l'abonnement ?")
        #expect(shown.saved == .extract && shown.answer.isEmpty && shown.sources.first?.text.contains("40 euros") == true && room.written == 0)
        #expect(await ask(room, "Combien coûte l'abonnement ?", fresh: true).answer == "Quarante euros par mois." && room.written == 1 && room.memory.spared == 0)
        // Rédigée une fois, la réponse passe devant l'extrait.
        #expect(await ask(room, "Quel est le prix de l'abonnement ?").saved == .memory && room.written == 1)
        // Rien ne le dit clairement : l'IA rédige.
        #expect(await ask(room, "Et ça coûte combien ?", context: "Parlons de l'abonnement.").saved == nil)
    }

    @Test func theListeningModelIsYours() async throws {
        let room = try await room(.off)
        _ = await ask(room, "Quel est le prix de l'abonnement ?")
        room.settings.set("claude-opus-5-6", forKey: ListeningModel.key)
        _ = await ask(room, "Quel est le prix de l'abonnement ?")
        let models = FakeClaude.sent(room.name).map { String(decoding: $0.1, as: UTF8.self) }
        #expect(models.first?.contains("claude-sonnet-5-6") == true && models.last?.contains("claude-opus-5-6") == true)
    }

    /// Un Mac ou un iPhone resté à l'ancienne version n'envoie pas d'où vient la réponse.
    @Test func anOlderVersionIsStillUnderstood() throws {
        let old = #"{"id":"\#(UUID().uuidString)","question":"Prix ?","date":0,"state":"done","answer":"40","sources":[],"prepared":false}"#
        #expect(try JSONDecoder().decode(Suggestion.self, from: Data(old.utf8)).saved == nil)
    }
}
