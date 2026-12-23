import Foundation
import Testing
@testable import TouchPresent

@MainActor
struct VaultTests {
    private let file = FileManager.default.temporaryDirectory.appending(path: "questions-\(UUID().uuidString).json")
    /// Un port où personne ne répond.
    private let away = MacClient(link: RemoteLink(host: "127.0.0.1", port: 9, secret: "abcdefghijkmnpqrstuvwxyz"))

    @Test func aQuestionWaitsForTheMacAndSurvivesARelaunch() async throws {
        let vault = Vault(file: file, client: { away })
        let id = try #require(vault.ask("  Quel tarif ?\n"))
        let question = await vault.wait(for: id, atMost: 5)
        #expect(question?.text == "Quel tarif ?" && question?.answer == nil && !vault.isWorking)
        #expect(Vault(file: file, client: { nil }).question(id)?.text == "Quel tarif ?")
    }

    @Test func anEmptyQuestionIsNotAsked() {
        let vault = Vault(file: file, client: { nil })
        #expect(vault.ask(" \n ") == nil && vault.questions.isEmpty)
    }

    @Test func askingAgainIsANewRequestToTheMac() throws {
        let vault = Vault(file: file, client: { nil })
        let id = try #require(vault.ask("Quel tarif ?")), before = vault.question(id)?.request
        vault.retry(id)
        #expect(vault.question(id)?.request != before && vault.questions.count == 1)
        vault.delete(id)
        #expect(Vault(file: file, client: { nil }).questions.isEmpty)
    }

    /// La suite part avec ce qui s'est déjà dit, et la conversation se présente et s'efface d'un bloc.
    @Test func aFollowUpCarriesTheConversation() throws {
        let vault = Vault(file: file, client: { nil })
        let first = try #require(vault.ask("Quel tarif ?"))
        #expect(!vault.canFollow(first))
        let next = try #require(vault.ask("Et pour dix ?", thread: first)), other = try #require(vault.ask("Autre chose"))
        #expect(vault.threads.map(\.id) == [other, first] && vault.thread(first).map(\.id) == [first, next])
        #expect(vault.request(for: try #require(vault.question(next))).history.isEmpty)
        vault.delete(first)
        #expect(vault.questions.map(\.id) == [other])
    }

    @Test func anAnswerIsReadWithoutCodeNorSourceNumbers() {
        let one = ClaudeRender.marker(1)
        let answer = VaultAnswer(state: .done, text: "Le tarif est de **40 euros**\(one).\n\n```swift\nlet a = 1\n```",
                                 sources: [.init(id: 1, title: "Tarifs", place: "Offre commerciale", text: "")], cited: true)
        #expect(answer.spoken == "Le tarif est de 40 euros.")
        #expect(answer.note(question: "Quel tarif ?")
            == "# Quel tarif ?\n\nLe tarif est de **40 euros** [1].\n\n```swift\nlet a = 1\n```\n\n- [1] Offre commerciale")
    }

    @Test("La copie donne la liste des bibliothèques sans le Mac, et garde l'ordre du Mac")
    func adopte() {
        let vault = Vault(file: file, client: { nil }), a = VaultLibrary(id: UUID(), name: "A"), b = VaultLibrary(id: UUID(), name: "B")
        vault.adopt([])
        #expect(vault.libraries.isEmpty)
        vault.adopt([b, a])
        vault.adopt([a, b])
        #expect(vault.libraries == [b, a])
        vault.adopt([a])
        #expect(Vault(file: file, client: { nil }).libraries == [a])
    }
}
