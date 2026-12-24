import Foundation
import Testing
@testable import TouchPresent

/// Un « sens » d'essai : trois idées, reconnues à leurs mots.
struct FakeMeaning: Meaning {
    let model = "essai"
    var isReady: Bool { true }
    func vector(of text: String) async -> [Float]? {
        let text = SpeechText.fold(text), ideas = [["prix", "tarif", "coute", "euros"], ["resilier", "arreter", "quitter"], ["bureau", "adresse", "lyon"]]
        return ideas.map { idea in Float(idea.filter(text.contains).count) + 0.01 }
    }
}

struct ShelfTests {
    private let library = UUID()
    private let file = FileManager.default.temporaryDirectory.appending(path: "etagere-\(UUID().uuidString)/index.sqlite")

    private func document(_ path: String, _ stamp: String = "1", _ count: Int = 1) -> ShelfCatalog.Document { .init(path: path, stamp: stamp, passages: count) }
    private func passage(_ path: String, _ body: String, title: String = "", page: Int = 0) -> ShelfPassage {
        ShelfPassage(path: path, title: title, body: body, page: page, context: "")
    }
    private func catalog(_ documents: [ShelfCatalog.Document], _ name: String = "Commerce") -> ShelfCatalog {
        ShelfCatalog(libraries: [.init(id: library, name: name, documents: documents)], cards: [])
    }

    private func filled(meaning: (any Meaning)? = nil) async -> ShelfIndex {
        let index = ShelfIndex(file: file, meaning: meaning)
        let documents = [document("Offre/Tarifs.md", "1", 2), document("Contrat.pdf", "1", 2), document("Équipe.md")]
        _ = await index.missing(from: catalog(documents))
        await index.replace(documents, in: library, with: [
            passage("Offre/Tarifs.md", "L'abonnement est à 40 euros par mois.", title: "Prix"),
            passage("Offre/Tarifs.md", "Remise de dix pour cent aux écoles.", title: "Remises"),
            passage("Contrat.pdf", "On peut arrêter à tout moment, sans frais.", title: "Contrat", page: 1),
            passage("Contrat.pdf", "Le siège est à Lyon.", title: "Contrat", page: 2),
            passage("Équipe.md", "Cinq personnes.", title: "Équipe"),
        ])
        return index
    }

    @Test func onlyWhatChangedIsAskedAndWhatIsGoneLeaves() async {
        let index = await filled()
        let next = await index.missing(from: catalog([document("Offre/Tarifs.md", "2", 2), document("Contrat.pdf", "1", 2), document("Neuf.md")], "Ventes"))
        #expect(next.first?.documents.map(\.path) == ["Offre/Tarifs.md", "Neuf.md"])
        let held = await index.held()
        #expect(held.map(\.library.name) == ["Ventes"] && held.first?.passages == 4)
        #expect(await index.byWords("personnes", in: nil, limit: 5).isEmpty)
        // La copie survit à la fermeture de l'app, et la nouvelle version remplace l'ancienne.
        let reopened = ShelfIndex(file: file, meaning: nil)
        await reopened.replace([document("Offre/Tarifs.md", "2")], in: library, with: [passage("Offre/Tarifs.md", "Désormais 50 euros.")])
        #expect(await reopened.byWords("abonnement", in: nil, limit: 5).isEmpty)
        #expect(await reopened.byWords("euros", in: nil, limit: 5).map(\.body) == ["Désormais 50 euros."])
        _ = await reopened.missing(from: ShelfCatalog(libraries: [], cards: []))
        #expect(await reopened.held().isEmpty)
    }

    @Test func wordsAreFoundWithoutAccentsAndTheBestComesFirst() async {
        let index = await filled()
        #expect(await index.byWords("ARRETER", in: nil, limit: 5).first?.page == 1)
        #expect(await index.byWords("Combien coûte l'abonnement par mois ?", in: nil, limit: 5).first?.path == "Offre/Tarifs.md")
        #expect(await index.byWords("abonnement", in: UUID(), limit: 5).isEmpty)
        // Un mot qui ressemble à une commande de recherche reste un mot.
        #expect(await index.byWords("NEAR(\" OR *", in: nil, limit: 5).isEmpty)
    }

    /// « Résilier » n'est écrit nulle part : le sens retrouve « arrêter à tout moment ».
    @Test func aQuestionIsFoundByItsMeaning() async {
        let index = await filled(meaning: FakeMeaning())
        #expect(await index.byWords("résilier", in: nil, limit: 3).isEmpty)
        #expect(await index.learn(2) == 3)
        while await index.learn(2) > 0 {}
        #expect(await index.search("Puis-je résilier ?", limit: 3).first?.body.contains("arrêter") == true)
        #expect(await index.search("Puis-je résilier ?", in: UUID(), limit: 3).isEmpty)
        // Un document remplacé perd son ancien vecteur.
        await index.replace([document("Contrat.pdf", "2")], in: library, with: [passage("Contrat.pdf", "Rien à voir.", page: 1)])
        #expect(await index.search("Puis-je résilier ?", limit: 9).contains { $0.body.contains("arrêter") } == false)
    }

    @Test func aDocumentIsReadWithoutTheMac() async throws {
        let index = await filled()
        let pdf = try #require(await index.text(of: VaultFile(library: library, path: "Contrat.pdf")))
        #expect(pdf.contains("sans frais") && pdf.contains("Lyon") && pdf.contains("1") && pdf.contains("2"))
        #expect(await index.text(of: VaultFile(library: library, path: "Absent.md")) == nil)
        #expect(await index.files(about: "tarifs", in: [library]).map(\.path) == ["Offre/Tarifs.md"])
        #expect(await index.files(about: "siège", in: [library]).first?.excerpt?.contains("Lyon") == true)
        let from = VaultFile(library: library, path: "Offre/Tarifs.md")
        #expect(await index.linked("../Contrat.pdf", from: from)?.path == "Contrat.pdf")
        #expect(await index.linked("Équipe", from: from)?.path == "Équipe.md")
        #expect(await index.linked("Inconnu", from: from) == nil)
        let first = try #require(await index.byWords("abonnement", in: nil, limit: 1).first)
        #expect(await index.widened(first).contains("écoles"))
    }

    @MainActor @Test func requestsStaySmall() {
        let many = (0..<450).map { document("\($0).md", "1", 1) }
        #expect(Shelf.parts(many).map(\.count) == [200, 200, 50])
        #expect(Shelf.parts([document("a", "1", 200), document("b", "1", 900), document("c", "1", 100), document("d", "1", 100)]).map { $0.map(\.path) } == [["a"], ["b"], ["c", "d"]])
        #expect(Shelf.parts([]).isEmpty)
    }

    // MARK: L'iPhone répond lui-même

    @MainActor private func desk(_ reply: FakeClaude.Reply, answersHere: Bool = true) async throws -> (PhoneDesk, sent: () -> [(URLRequest, Data)]) {
        _ = await filled()
        let shelf = Shelf(file: file, meaning: nil) { nil }
        await shelf.load()
        let (session, name) = FakeClaude.session(reply)
        let settings = try #require(UserDefaults(suiteName: UUID().uuidString))
        let ai = PhoneAI(store: .init(read: { "sk-ant-essai" }, save: { _ in true }), settings: settings, session: session)
        ai.answersHere = answersHere
        return (PhoneDesk(ai: ai, shelf: shelf, memory: AnswerMemory(file: file.appendingPathExtension("memoire"), settings: settings), settings: settings) { true }, { FakeClaude.sent(name) })
    }

    private static let priced = FakeClaude.Reply(body: FakeClaude.stream([FakeClaude.start] + FakeClaude.text("Quarante euros par mois.", citing: [0]) + FakeClaude.end))

    @MainActor @Test func aQuestionIsAnsweredWithoutTheMac() async throws {
        let (desk, sent) = try await desk(Self.priced)
        let vault = Vault(file: file.appendingPathExtension("json"), client: { nil }, desk: desk)
        let id = try #require(vault.ask("Quel est le prix de l'abonnement ?"))
        let answer = try #require(await vault.wait(for: id, atMost: 5)?.answer)
        #expect(answer.state == .done && answer.cited && answer.spoken == "Quarante euros par mois.")
        #expect(answer.sources.first?.file?.path == "Offre/Tarifs.md" && answer.author == "Sonnet 5.6")
        // La question et les passages partent ; ni le nom de la bibliothèque, ni son numéro.
        let data = try #require(sent().first?.1), body = String(decoding: data, as: UTF8.self)
        #expect(sent().count == 1 && body.contains("40 euros") && !body.contains("Commerce") && !body.contains(library.uuidString))
    }

    /// Le Mac est préféré mais se tait : l'iPhone prend le relais au lieu de laisser la question attendre.
    @MainActor @Test func thePhoneTakesOverWhenTheMacIsSilent() async throws {
        let (desk, _) = try await desk(Self.priced, answersHere: false)
        let away = MacClient(link: RemoteLink(host: "127.0.0.1", port: 9, secret: "abcdefghijkmnpqrstuvwxyz"))
        #expect(!desk.leads && desk.canAnswer)
        let vault = Vault(file: file.appendingPathExtension("json"), client: { away }, desk: desk)
        let id = try #require(vault.ask("Quel est le prix de l'abonnement ?"))
        #expect(await vault.wait(for: id, atMost: 8)?.answer?.state == .done)
    }

    @MainActor @Test func aFailedAnswerSaysWhyAndCanBeAskedAgain() async throws {
        let (desk, _) = try await desk(.init(status: 529))
        let vault = Vault(file: file.appendingPathExtension("json"), client: { nil }, desk: desk)
        let id = try #require(vault.ask("Quel est le prix ?")), answer = await vault.wait(for: id, atMost: 5)?.answer
        #expect(answer?.state == .failed && answer?.message == ClaudeWire.errorMessage(status: 529, body: ""))
    }

    @MainActor @Test func aHeardQuestionGetsAnAnswerToSay() async throws {
        let raw = "Q : Combien coûte l'abonnement ?\nR : Quarante euros par mois.\nS : [1]"
        let (desk, sent) = try await desk(.init(body: FakeClaude.stream([FakeClaude.start] + FakeClaude.text(raw) + FakeClaude.end)))
        let listening = Listening(client: { nil }, desk: desk, slide: { "Notre offre" })
        listening.hear("L'abonnement, ça coûte combien par mois ?", final: true)
        for _ in 0..<50 where listening.latest?.isOver != true { try await Task.sleep(for: .milliseconds(50)) }
        #expect(listening.latest?.answer == "Quarante euros par mois." && listening.latest?.sources.first?.file?.path == "Offre/Tarifs.md")
        let data = try #require(sent().first?.1)
        #expect(String(decoding: data, as: UTF8.self).contains("Notre offre"))
    }

    /// Repérée toute seule, une fausse question s'efface ; posée exprès, elle garde un mot d'explication.
    @MainActor @Test func aProposedQuestionNeverVanishes() async throws {
        let (desk, _) = try await desk(.init(body: FakeClaude.stream([FakeClaude.start] + FakeClaude.text("AUCUNE") + FakeClaude.end)))
        let listening = Listening(client: { nil }, desk: desk)
        listening.hear("Et ça va bien, tout le monde ?", final: true)
        listening.propose("Bonjour")
        for _ in 0..<50 where listening.suggestions.contains(where: { !$0.isOver }) { try await Task.sleep(for: .milliseconds(50)) }
        #expect(listening.suggestions.map(\.question) == ["Bonjour"] && listening.latest?.state == .failed && listening.latest?.message != nil)
    }
}
