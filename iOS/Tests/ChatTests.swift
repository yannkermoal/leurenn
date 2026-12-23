import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import TouchPresent

/// Les discussions avec l'IA, face à une fausse API : rien ne sort de la machine.
@MainActor
struct ChatTests {
    /// Un historique neuf dans un dossier à lui.
    private func store(_ reply: FakeClaude.Reply = .init(body: FakeClaude.stream([FakeClaude.start] + FakeClaude.text("Bonjour !") + FakeClaude.end)),
                       folder: URL? = nil, hits: [ShelfHit] = [], hasKey: Bool = true) -> (Talks, String) {
        let (session, name) = FakeClaude.session(reply), settings = UserDefaults(suiteName: "essai-" + UUID().uuidString)!
        let folder = folder ?? URL.temporaryDirectory.appending(path: "discussions-" + UUID().uuidString)
        return (Talks(folder: folder, settings: settings) { model in
            hasKey ? ClaudeClient(key: "sk-ant-essai", model: model ?? "claude-sonnet-5-6", session: session) : nil
        } search: { _ in hits.map { .init(hit: $0, passage: .init(title: $0.fullTitle, text: $0.body)) } }, name)
    }

    private func settle(_ talks: Talks, _ id: UUID) async throws {
        for _ in 0..<400 where talks.live[id] != nil { try await Task.sleep(for: .milliseconds(10)) }
        #expect(talks.live[id] == nil)
    }

    private func bodies(_ name: String) -> [[String: Any]] {
        FakeClaude.sent(name).compactMap { try? JSONSerialization.jsonObject(with: $0.1) as? [String: Any] }
    }

    private func picture(_ width: Int, _ height: Int, _ type: UTType = .png) -> Data {
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        context.setFillColor(CGColor(red: 0.2, green: 0.6, blue: 0.9, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let data = NSMutableData(), output = CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(output, context.makeImage()!, nil)
        CGImageDestinationFinalize(output)
        return data as Data
    }

    @Test func aTalkIsAnsweredThenFoundAgainAfterARestart() async throws {
        let (talks, name) = store()
        let id = try #require(talks.send("  Dis bonjour  ", options: ChatOptions(web: false)))
        try await settle(talks, id)
        let talk = try #require(talks.talk(id))
        #expect(talk.messages.map(\.text) == ["Dis bonjour", "Bonjour !"] && talk.messages[1].author == "Sonnet 5.6")
        // Le titre est demandé au modèle le moins cher.
        for _ in 0..<300 where talks.talk(id)?.titled == false { try await Task.sleep(for: .milliseconds(10)) }
        #expect(talks.talk(id)?.title == "Bonjour !" && bodies(name).last?["model"] as? String == "claude-haiku-5-5")
        talks.flush()
        let again = store(folder: talks.folder).0
        await again.load()
        #expect(again.talks.map(\.id) == [id] && again.talk(id)?.messages.map(\.text) == ["Dis bonjour", "Bonjour !"])
    }

    @Test func theRequestCarriesImagesDocumentsHistoryAndOptions() async throws {
        let (talks, name) = store()
        let image = try ChatUpload.image(picture(3000, 1500, .jpeg), name: "Photo").get()
        let paper = ChatUpload(kind: .document, name: "Devis.pdf", data: Data("Total : 40 euros".utf8), fileExtension: "txt")
        let id = try #require(talks.send("Que vois-tu ?", uploads: [image, paper], options: ChatOptions(engine: "claude-opus-5-6", web: true, deep: true)))
        try await settle(talks, id)
        talks.send("Et ensuite ?", options: ChatOptions(web: false), in: id)
        try await settle(talks, id)
        let sent = bodies(name).filter { $0["model"] as? String != "claude-haiku-5-5" }
        #expect(sent.count == 2)
        let first = sent[0], content = try #require((first["messages"] as? [[String: Any]])?.last?["content"] as? [[String: Any]])
        #expect(first["model"] as? String == "claude-opus-5-6" && (first["output_config"] as? [String: String]) == ["effort": "high"])
        #expect(((first["tools"] as? [[String: Any]])?.first?["name"] as? String) == "web_search")
        #expect(content.map { $0["type"] as? String } == ["image", "text"])
        #expect((content[0]["source"] as? [String: String])?["media_type"] == "image/jpeg")
        #expect((content[1]["text"] as? String)?.contains("Devis.pdf") == true && (content[1]["text"] as? String)?.contains("40 euros") == true)
        let messages = try #require(sent[1]["messages"] as? [[String: Any]])
        #expect(messages.map { $0["role"] as? String } == ["user", "assistant", "user"] && sent[1]["tools"] == nil)
        // L'image repart avec la suite, relue depuis le dossier de la discussion.
        #expect((messages[0]["content"] as? [[String: Any]])?.first?["type"] as? String == "image" && sent[1]["cache_control"] != nil)
    }

    @Test func webPagesAndDocumentsAreNumberedTogether() async throws {
        let web = #"{"type":"content_block_delta","index":3,"delta":{"type":"citations_delta","citation":{"type":"web_search_result_location","url":"https://www.exemple.fr/a","title":"Exemple"}}}"#
        let search = [#"{"type":"content_block_start","index":1,"content_block":{"type":"server_tool_use","name":"web_search","input":{}}}"#,
                      #"{"type":"content_block_delta","index":1,"delta":{"type":"input_json_delta","partial_json":"{\"query\":\"tarif 2026\"}"}}"#,
                      #"{"type":"content_block_start","index":2,"content_block":{"type":"web_search_tool_result","content":[]}}"#]
        let events = [FakeClaude.start] + FakeClaude.text("Le contrat dit 40.", citing: [1]) + search + FakeClaude.text("Le Web aussi.", at: 3) + [web, web] + FakeClaude.end
        let hits = ["Guide.md", "Contrat.pdf"].enumerated().map { ShelfHit(id: Int64($0), library: UUID(), path: $1, page: $0 * 3, title: "", context: "", body: "Texte \($0)") }
        let (talks, name) = store(.init(body: FakeClaude.stream(events)), hits: hits)
        let id = try #require(talks.send("Quel tarif ?", options: ChatOptions(library: "all")))
        try await settle(talks, id)
        let answer = try #require(talks.talk(id)?.messages.last)
        #expect(answer.text == "Le contrat dit 40.\(ClaudeRender.marker(1))\n\nLe Web aussi.\(ClaudeRender.marker(2))")
        #expect(answer.sources.map(\.place) == ["Contrat, p. 3", "exemple.fr"] && answer.sources[0].file?.path == "Contrat.pdf" && answer.sources[1].url != nil)
        #expect(answer.plain == "Le contrat dit 40.\n\nLe Web aussi.")
        let content = (bodies(name)[0]["messages"] as? [[String: Any]])?.last?["content"] as? [[String: Any]]
        #expect(content?.filter { $0["type"] as? String == "search_result" }.count == 2)
    }

    @Test func theDraftSaysWhatItIsDoing() {
        var draft = ClaudeDraft()
        _ = draft.receive(["type": "content_block_start", "index": 0, "content_block": ["type": "thinking"]])
        #expect(draft.stage == .thinking)
        _ = draft.receive(["type": "content_block_start", "index": 1, "content_block": ["type": "server_tool_use", "name": "web_search"]])
        #expect(draft.stage == .searching(""))
        _ = draft.receive(["type": "content_block_delta", "index": 1, "delta": ["type": "input_json_delta", "partial_json": #"{"query":"#]])
        _ = draft.receive(["type": "content_block_delta", "index": 1, "delta": ["type": "input_json_delta", "partial_json": #""météo"}"#]])
        #expect(draft.stage == .searching("météo"))
        _ = draft.receive(["type": "content_block_start", "index": 2, "content_block": ["type": "text", "text": "Beau temps"]])
        #expect(draft.stage == nil && draft.marked == "Beau temps")
    }

    @Test func aFailureKeepsTheQuestionAndSaysWhy() async throws {
        let (talks, _) = store(.init(status: 529, body: "{}"))
        let id = try #require(talks.send("Bonjour", options: ChatOptions()))
        try await settle(talks, id)
        #expect(talks.talk(id)?.messages.count == 1 && talks.failures[id]?.isEmpty == false)
        let (keyless, _) = store(hasKey: false)
        let other = try #require(keyless.send("Bonjour", options: ChatOptions()))
        #expect(keyless.live[other] == nil && keyless.failures[other] != nil)
    }

    @Test func aCutAnswerKeepsWhatWasWritten() async throws {
        let (talks, _) = store(.init(body: FakeClaude.stream([FakeClaude.start] + FakeClaude.text("Début de réponse"))))
        let id = try #require(talks.send("Raconte", options: ChatOptions()))
        try await settle(talks, id)
        let last = talks.talk(id)?.messages.last
        #expect(last?.text == "Début de réponse" && last?.note?.isEmpty == false && talks.failures[id] == nil)
    }

    @Test func redoingEditingAndForking() async throws {
        let (talks, name) = store()
        let id = try #require(talks.send("Une", options: ChatOptions(web: false)))
        try await settle(talks, id)
        talks.retry(id, options: ChatOptions(engine: "claude-opus-5-6", web: false))
        try await settle(talks, id)
        #expect(talks.talk(id)?.messages.count == 2 && bodies(name).contains { $0["model"] as? String == "claude-opus-5-6" })
        talks.resend(id, text: "Une autre", options: ChatOptions(web: false))
        try await settle(talks, id)
        #expect(talks.talk(id)?.messages.map(\.text) == ["Une autre", "Bonjour !"])
        let image = try ChatUpload.image(picture(40, 40), name: "Capture").get()
        talks.send("Deux", uploads: [image], options: ChatOptions(web: false), in: id)
        try await settle(talks, id)
        let third = try #require(talks.talk(id)?.messages[2])
        let copy = try #require(talks.fork(id, through: third.id))
        #expect(talks.talk(copy)?.messages.count == 3 && talks.talk(id)?.messages.count == 4 && talks.talks.first?.id == copy)
        #expect(FileManager.default.fileExists(atPath: talks.url(third.attachments[0], in: copy).path))
    }

    @Test func aRedoneAnswerComesBackIfTheNewOneFails() async throws {
        let folder = URL.temporaryDirectory.appending(path: "discussions-" + UUID().uuidString)
        let (talks, _) = store(folder: folder)
        let id = try #require(talks.send("Une", options: ChatOptions(web: false)))
        try await settle(talks, id)
        talks.flush()
        let (broken, _) = store(.init(status: 500, body: "{}"), folder: folder)
        await broken.load()
        broken.retry(id)
        try await settle(broken, id)
        #expect(broken.talk(id)?.messages.map(\.text) == ["Une", "Bonjour !"] && broken.failures[id] != nil)
    }

    @Test func deletingCanBeUndone() async throws {
        let (talks, _) = store()
        let id = try #require(talks.send("À garder", options: ChatOptions()))
        try await settle(talks, id)
        talks.flush()
        talks.delete(id)
        #expect(talks.talks.isEmpty && talks.deleted?.id == id && !FileManager.default.fileExists(atPath: talks.folder(of: id).path))
        talks.undoDelete()
        #expect(talks.talks.map(\.id) == [id] && talks.deleted == nil && FileManager.default.fileExists(atPath: talks.folder(of: id).path))
        talks.delete(id, for: .milliseconds(20))
        for _ in 0..<200 where talks.deleted != nil { try await Task.sleep(for: .milliseconds(10)) }
        talks.undoDelete()
        #expect(talks.talks.isEmpty)
    }

    @Test func searchingIgnoresAccentsAndLooksInMessages() async throws {
        let (talks, _) = store()
        let id = try #require(talks.send("Prépare la réunion d'été", options: ChatOptions()))
        try await settle(talks, id)
        #expect(talks.found("REUNION ete").count == 1 && talks.found("bonjour").count == 1 && talks.found("hiver").isEmpty)
        talks.rename(id, "Budget")
        #expect(talks.found("budget").count == 1 && talks.talk(id)?.titled == true)
    }

    @Test func imagesAreReducedAndPhotosBecomeJPEG() throws {
        let photo = try ChatUpload.image(picture(4000, 2000, .jpeg), name: "Photo").get(), shot = try ChatUpload.image(picture(300, 200), name: "Capture").get()
        #expect(photo.fileExtension == "jpg" && shot.fileExtension == "png")
        let source = try #require(CGImageSourceCreateWithData(photo.data as CFData, nil)), image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        #expect(image.width == ChatUpload.side && image.height == ChatUpload.side / 2)
        #expect(throws: ChatUpload.Refusal.self) { try ChatUpload.image(Data("rien".utf8), name: "x").get() }
    }

    @Test func textFilesAreReadAndOthersRefused() throws {
        let folder = URL.temporaryDirectory.appending(path: "fichiers-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        func file(_ name: String, _ data: Data) throws -> Result<ChatUpload, ChatUpload.Refusal> {
            let url = folder.appending(path: name)
            try data.write(to: url)
            return ChatUpload.file(url)
        }
        #expect(try file("notes.md", Data("# Été".utf8)).get().data == Data("# Été".utf8))
        let long = try file("long.txt", Data(String(repeating: "a", count: 70_000).utf8)).get()
        #expect(long.data.count > ChatUpload.documentLimit && long.data.count < ChatUpload.documentLimit + 100)
        #expect(throws: ChatUpload.Refusal.self) { try file("app.bin", Data([0, 1, 2, 0])).get() }
        #expect(throws: ChatUpload.Refusal.self) { try file("faux.docx", Data("pas une archive".utf8)).get() }
        // Un vrai .docx minuscule, compressé.
        let word = try #require(Data(base64Encoded: Self.word))
        #expect(try String(decoding: file("lettre.docx", word).get().data, as: UTF8.self) == "Bonjour à tous\nDeuxième\tligne\n")
    }

    @Test func diagramsChartsAndTablesAreDrawn() {
        let raw = "Voici :\n\n```mermaid\nflowchart TD\nA[Client] --> B[API]\n```\n\n| Offre | Prix |\n|---|--:|\n| Solo | 10 |\n\n```swift\nlet a = 1\n```"
        let kinds = ChatText.blocks(raw).map { block -> String in
            switch block {
            case .paragraph: "texte"
            case .drawn(.visual): "schéma"
            case .drawn(.table): "tableau"
            case .code(let language, _): language
            default: "?"
            }
        }
        #expect(kinds == ["texte", "schéma", "tableau", "swift"])
        guard case .drawn(.pending) = ChatText.blocks("```mermaid\nflowchart TD\nA --", streaming: true).first else { Issue.record("dessin en attente"); return }
    }

    private static let word = "UEsDBBQAAAAIAEGtl13HHBc8CgAAAAgAAAATAAAAW0NvbnRlbnRfVHlwZXNdLnhtbLMJqSxILda3AwBQSwMEFAAAAAgAQa2XXR7q7s63AAAAHwEAABEAAAB3b3JkL2RvY3VtZW50LnhtbG2PTQrCMBBGrxKy16kuREpbQcQT6AH6M9ZIM1OS1OptXHqPXswEK1Zw8w3D+3jMJJubbsQVjVVMqVzMIymQSq4U1ak8HvaztdxkSR9XXHYayQnfJxv3qTw718YAtjyjzu2cWyTPTmx07vxqaujZVK3hEq31Ot3AMopWoHNFMigLru5htiFMCJdtmS7cGZFA2EKaCR0ewnFnfyCMgqllh91NDU+NY9NHXsCbNaom/GOAz0HwfTZ7AVBLAQIUAxQAAAAIAEGtl13HHBc8CgAAAAgAAAATAAAAAAAAAAAAAACAAQAAAABbQ29udGVudF9UeXBlc10ueG1sUEsBAhQDFAAAAAgAQa2XXR7q7s63AAAAHwEAABEAAAAAAAAAAAAAAIABOwAAAHdvcmQvZG9jdW1lbnQueG1sUEsFBgAAAAACAAIAgAAAACEBAAAAAA=="
}
