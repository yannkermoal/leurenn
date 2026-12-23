import Foundation
import Testing
@testable import TouchPresent

struct MarkdownTests {
    @Test func aNoteIsCutIntoBlocks() {
        let text = """
            ---
            tags: [client]
            ---
            # Dupont **SA**

            Voir [[Offre commerciale|l'offre]]
            et ==vite==.

            - un
              - [x] deux
            3. trois

            > [!tip] À savoir
            > Il paie tard.

            | Mois | Prix |
            |------|-----:|
            | Mai  | 40 € |

            ```swift
            # pas un titre
            ```
            ***
            ![plan](plan.png) Légende
            """
        #expect(MarkdownBlock.parse(text) == [
            .heading(1, "Dupont **SA**"),
            .paragraph("Voir [l'offre](tpnote://Offre%20commerciale)\net **vite**."),
            .item(level: 0, mark: "•", done: nil, "un"),
            .item(level: 1, mark: "•", done: true, "deux"),
            .item(level: 0, mark: "3.", done: nil, "trois"),
            .quote("**À savoir**\nIl paie tard."),
            .table([["Mois", "Prix"], ["Mai", "40 €"]]),
            .code("# pas un titre"),
            .rule,
            .image(target: "plan.png", title: "plan"),
            .paragraph("Légende"),
        ])
    }

    @Test func aLinkNamesItsTarget() throws {
        let block = MarkdownBlock.inline("[[Été/Réunion n°2#Budget]]")
        let link = try #require(block.split(separator: "(").last?.dropLast())
        #expect(MarkdownBlock.target(of: try #require(URL(string: String(link)))) == "Été/Réunion n°2#Budget")
        #expect(MarkdownBlock.target(of: try #require(URL(string: "../Contrat%20A.pdf"))) == "../Contrat A.pdf")
        #expect(MarkdownBlock.target(of: try #require(URL(string: "https://example.com"))) == nil)
    }

    @Test func anEmbeddedNoteIsALinkAndAnEmbeddedImageAnImage() {
        #expect(MarkdownBlock.parse("![[Autre note]]") == [.paragraph("[Autre note](tpnote://Autre%20note)")])
        #expect(MarkdownBlock.parse("![[schéma.png|300]]") == [.image(target: "schéma.png", title: "")])
    }

    @Test func aPreviewHidesTheMarks() {
        #expect(MarkdownText.plain("## Offre\n\nCoûte **40 euros**, voir [[Tarifs|le tarif]] et [site](https://a.b).\n- [ ] `rappeler`")
            == "Offre\nCoûte 40 euros, voir le tarif et site.\n☐ rappeler")
        #expect(MarkdownText.plain("Prix : 3 * 4 = 12, a_b_c") == "Prix : 3 * 4 = 12, a_b_c")
    }

    @Test func aBrokenDocumentStillOpens() {
        #expect(MarkdownBlock.parse("---\npas de fin") == [.rule, .paragraph("pas de fin")])
        #expect(MarkdownBlock.parse("```\nlet a = 1") == [.code("let a = 1")])
        #expect(MarkdownBlock.parse("").isEmpty && MarkdownBlock.parse("\n\n").isEmpty)
        #expect(MarkdownBlock.parse("#hashtag") == [.paragraph("#hashtag")])
    }

    @Test func aLongDocumentIsReadQuickly() {
        let text = String(repeating: "Un paragraphe avec [[un lien]], une ![image](a.png) et du **gras**.\n\n- point\n\n", count: 8000)
        let start = Date()
        #expect(MarkdownBlock.parse(text).count == 32000)
        #expect(Date().timeIntervalSince(start) < 6)
    }
}

struct FolderTests {
    @Test func pathsAreSortedIntoFolders() {
        let id = UUID(), paths = ["Lisez-moi.md", "Clients/Été/Dupont.md", "Clients/Contrat 10.pdf", "Clients/Contrat 2.pdf", "Archives/a.md"]
        let root = VaultFolder.at("", of: paths, in: id)
        #expect(root.folders == [.init(name: "Archives", count: 1), .init(name: "Clients", count: 3)] && root.files.map(\.path) == ["Lisez-moi.md"])
        let clients = VaultFolder.at("Clients", of: paths, in: id)
        #expect(clients.folders.map(\.name) == ["Été"] && clients.files.map(\.name) == ["Contrat 2", "Contrat 10"])
        #expect(VaultFolder.at("Cli", of: paths, in: id).isEmpty)
    }
}

@MainActor
struct DocumentsTests {
    private let folder = FileManager.default.temporaryDirectory.appending(path: "docs-\(UUID().uuidString)")

    @Test func farFromTheMacNothingIsInvented() async {
        let documents = Documents(folder: folder) { nil }
        await #expect(throws: MacClient.Failure.unreachable) { try await documents.fetch(VaultFile(library: UUID(), path: "a.md")) }
        #expect(documents.recents.isEmpty)
    }
}
