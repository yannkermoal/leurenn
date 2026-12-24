import Foundation
import PDFKit
import Testing
@testable import TouchPresent

/// Versions, réflexion, fichiers, projets, discussions éphémères et voix, face à la fausse API.
@MainActor
struct ChatExpertTests {
    private func store(_ reply: FakeClaude.Reply = said("Bonjour !"), folder: URL? = nil) -> (Talks, String) {
        let (session, name) = FakeClaude.session(reply), settings = UserDefaults(suiteName: "essai-" + UUID().uuidString)!
        return (Talks(folder: folder ?? URL.temporaryDirectory.appending(path: "discussions-" + UUID().uuidString), settings: settings) { model in
            ClaudeClient(key: "sk-ant-essai", model: model ?? "claude-sonnet-5-6", session: session)
        } search: { _ in [] }, name)
    }
    private nonisolated static func said(_ text: String) -> FakeClaude.Reply { .init(body: FakeClaude.stream([FakeClaude.start] + FakeClaude.text(text) + FakeClaude.end)) }

    private func settle(_ talks: Talks, _ id: UUID) async throws {
        for _ in 0..<400 where talks.live[id] != nil { try await Task.sleep(for: .milliseconds(10)) }
        #expect(talks.live[id] == nil)
    }
    /// Les demandes de réponse, sans celles des titres ni des fichiers.
    private func asked(_ name: String) -> [[String: Any]] {
        FakeClaude.sent(name).compactMap { try? JSONSerialization.jsonObject(with: $0.1) as? [String: Any] }.filter { $0["model"] as? String != "claude-haiku-5-5" }
    }

    @Test func anyQuestionCanBeCorrectedAndItsVersionsFoundAgain() async throws {
        var reply = Self.said("Un")
        reply.next = [Self.said("Deux"), Self.said("Trois"), Self.said("Quatre")]
        let (talks, name) = store(reply)
        let id = try #require(talks.send("A", options: ChatOptions(web: false)))
        try await settle(talks, id)
        talks.send("B", options: ChatOptions(web: false), in: id)
        try await settle(talks, id)
        let first = try #require(talks.talk(id)?.messages.first)
        #expect(talks.talk(id)?.version(of: first.id) == nil)
        talks.resend(id, message: first.id, text: "A corrigé", options: ChatOptions(web: false))
        try await settle(talks, id)
        #expect(talks.talk(id)?.messages.map(\.text) == ["A corrigé", "Trois"])
        // L'ancienne suite n'est pas envoyée.
        #expect((asked(name).last?["messages"] as? [Any])?.count == 1)
        var shown = try #require(talks.talk(id)?.messages.first)
        #expect(talks.talk(id)?.version(of: shown.id) ?? (0, 0) == (2, 2))
        talks.turn(id, shown.id, by: -1)
        #expect(talks.talk(id)?.messages.map(\.text) == ["A", "Un", "B", "Deux"])
        // Refaire la dernière réponse, puis revenir en arrière sans rien perdre du reste.
        talks.retry(id)
        try await settle(talks, id)
        let last = try #require(talks.talk(id)?.messages.last)
        #expect(last.text == "Quatre" && talks.talk(id)?.version(of: last.id) ?? (0, 0) == (2, 2))
        talks.turn(id, last.id, by: -1)
        #expect(talks.talk(id)?.messages.last?.text == "Deux")
        shown = try #require(talks.talk(id)?.messages.first)
        talks.turn(id, shown.id, by: 1)
        #expect(talks.talk(id)?.messages.map(\.text) == ["A corrigé", "Trois"])
        talks.turn(id, talks.talk(id)!.messages[0].id, by: 1)
        #expect(talks.talk(id)?.messages.map(\.text) == ["A corrigé", "Trois"])
        talks.flush()
        let again = store(folder: talks.folder).0
        await again.load()
        #expect(again.talk(id)?.messages.map(\.text) == ["A corrigé", "Trois"] && again.talk(id)?.branches?.map(\.tail.count) == talks.talk(id)?.branches?.map(\.tail.count))
        #expect(again.talk(id)?.version(of: talks.talk(id)!.messages[0].id) ?? (0, 0) == (2, 2))
    }

    @Test func thinkingSearchesAndPagesAreKept() {
        var draft = ClaudeDraft()
        let now = Date.now
        func get(_ json: String, _ seconds: Double = 0) {
            _ = draft.receive(try! JSONSerialization.jsonObject(with: Data(json.utf8)) as! [String: Any], now: now + seconds)
        }
        get(#"{"type":"content_block_start","index":0,"content_block":{"type":"thinking","thinking":""}}"#)
        get(#"{"type":"content_block_delta","index":0,"delta":{"type":"thinking_delta","thinking":"Je compare."}}"#, 3)
        get(#"{"type":"content_block_stop","index":0}"#, 8)
        #expect(draft.thought == "Je compare." && draft.pondered == 8)
        get(#"{"type":"content_block_start","index":1,"content_block":{"type":"server_tool_use","id":"a","name":"web_search","input":{}}}"#)
        get(#"{"type":"content_block_delta","index":1,"delta":{"type":"input_json_delta","partial_json":"{\"query\":\"phares\"}"}}"#)
        get(#"{"type":"content_block_start","index":2,"content_block":{"type":"web_search_tool_result","tool_use_id":"a","content":[{"title":"Phares de Bretagne"}]}}"#)
        get(#"{"type":"content_block_start","index":3,"content_block":{"type":"server_tool_use","id":"b","name":"web_fetch","input":{}}}"#)
        get(#"{"type":"content_block_delta","index":3,"delta":{"type":"input_json_delta","partial_json":"{\"url\":\"https://www.exemple.fr/phares\"}"}}"#)
        #expect(draft.stage == .reading("exemple.fr"))
        get(#"{"type":"content_block_start","index":4,"content_block":{"type":"web_fetch_tool_result","tool_use_id":"b","content":{"type":"web_fetch_result","url":"https://www.exemple.fr/phares","content":{"title":"Les phares"}}}}"#)
        #expect(draft.steps == [ChatStep(kind: .search, title: "phares", detail: "Phares de Bretagne"), ChatStep(kind: .page, title: "exemple.fr", detail: "Les phares")])
        #expect(draft.pages.map(\.title) == ["Les phares"] && draft.stage == nil)
    }

    @Test func aFileMadeByClaudeArrivesInTheTalkAndIsErasedThere() async throws {
        let work = [#"{"type":"message_start","message":{"model":"claude-sonnet-5-6","container":{"id":"boite-1"}}}"#,
                    #"{"type":"content_block_start","index":0,"content_block":{"type":"server_tool_use","id":"c","name":"bash_code_execution","input":{}}}"#,
                    #"{"type":"content_block_delta","index":0,"delta":{"type":"input_json_delta","partial_json":"{\"command\":\"python budget.py\"}"}}"#,
                    #"{"type":"content_block_start","index":1,"content_block":{"type":"bash_code_execution_tool_result","tool_use_id":"c","content":{"stdout":"ok","content":[{"file_id":"file_1"}]}}}"#]
        var reply = FakeClaude.Reply(body: FakeClaude.stream(work + FakeClaude.text("Voici le budget.", at: 2) + FakeClaude.end), file: ("../Budget.xlsx", "tableau"))
        reply.next = [.init(status: 400, body: #"{"error":{"message":"container boite-1 has expired"}}"#), Self.said("Suite")]
        let (talks, name) = store(reply)
        let id = try #require(talks.send("Fais un budget", options: ChatOptions(web: false, files: true)))
        try await settle(talks, id)
        let answer = try #require(talks.talk(id)?.messages.last), made = try #require(answer.attachments.first)
        #expect(made.name == "Budget.xlsx" && (try? String(contentsOf: talks.url(made, in: id), encoding: .utf8)) == "tableau")
        #expect(talks.export(made, in: id)?.lastPathComponent == "Budget.xlsx")
        #expect(answer.steps?.first?.kind == .code && talks.talk(id)?.container == "boite-1")
        #expect(FakeClaude.sent(name).contains { $0.0.httpMethod == "DELETE" && $0.0.url?.path.hasSuffix("/files/file_1") == true })
        // La machine a expiré : la demande repart sans elle.
        talks.send("Et ensuite ?", options: ChatOptions(web: false, files: true), in: id)
        try await settle(talks, id)
        let sent = asked(name)
        #expect(sent.count == 3 && sent[1]["container"] as? String == "boite-1" && sent[2]["container"] == nil && talks.talk(id)?.messages.last?.text == "Suite")
        #expect(((sent[2]["messages"] as? [[String: Any]])?[1]["content"] as? [[String: Any]])?.first?["text"] as? String ?? "" ~= "Budget.xlsx")
    }

    @Test func aLongWorkGoesOnAfterAPause() async throws {
        let half = [FakeClaude.start] + FakeClaude.text("Première moitié, ") + [#"{"type":"message_delta","delta":{"stop_reason":"pause_turn"}}"#, #"{"type":"message_stop"}"#]
        var reply = FakeClaude.Reply(body: FakeClaude.stream(half))
        reply.next = [Self.said("seconde moitié.")]
        let (talks, name) = store(reply)
        let id = try #require(talks.send("Raconte", options: ChatOptions(web: true)))
        try await settle(talks, id)
        let last = try #require(talks.talk(id)?.messages.last), sent = asked(name)
        #expect(last.text == "Première moitié, seconde moitié." && last.note == nil && sent.count == 2)
        #expect((sent[1]["messages"] as? [[String: Any]])?.last?["role"] as? String == "assistant")
    }

    @Test func aPassingTalkLeavesNothing() async throws {
        let (talks, _) = store()
        let paper = ChatUpload(kind: .document, name: "Secret.txt", data: Data("secret".utf8), fileExtension: "txt")
        let id = try #require(talks.send("Entre nous", uploads: [paper], options: ChatOptions(web: false), passes: true))
        try await settle(talks, id)
        let place = talks.folder(of: id)
        #expect(talks.isPassing(id) && talks.kept.isEmpty && talks.found("nous").isEmpty && FileManager.default.fileExists(atPath: place.path))
        talks.forgetPassing()
        talks.flush()
        #expect(talks.talk(id) == nil && !FileManager.default.fileExists(atPath: place.path))
        let again = store(folder: talks.folder).0
        await again.load()
        #expect(again.talks.isEmpty)
    }

    @Test func aProjectGivesItsInstructionsAndOutlivesItsTalks() async throws {
        let (talks, name) = store()
        let project = ChatProject(name: "Durand", instructions: "Le client s'appelle Durand.")
        talks.save(project)
        let id = try #require(talks.send("Bonjour", options: ChatOptions(web: false, style: "concise"), project: project.id))
        try await settle(talks, id)
        let system = try #require(asked(name).first?["system"] as? String)
        #expect(system.contains("Le client s'appelle Durand.") && system.contains("concis") && talks.talks(in: project.id).map(\.id) == [id])
        talks.deleteAll()
        talks.flush()
        let again = store(folder: talks.folder).0
        await again.load()
        #expect(again.projects == [project] && again.talks.isEmpty)
        again.delete(project)
        #expect(again.projects.isEmpty)
    }

    @Test func aShortPDFIsSentWhole() async throws {
        let pdf = PDFDocument()
        pdf.insert(PDFPage(), at: 0)
        let url = URL.temporaryDirectory.appending(path: UUID().uuidString + ".pdf")
        #expect(pdf.write(to: url))
        let upload = try ChatUpload.file(url).get()
        #expect(upload.whole != nil)
        let (talks, name) = store()
        let id = try #require(talks.send("Résume", uploads: [upload], options: ChatOptions(web: false)))
        try await settle(talks, id)
        let content = try #require((asked(name).first?["messages"] as? [[String: Any]])?.first?["content"] as? [[String: Any]])
        #expect(content.map { $0["type"] as? String } == ["document", "text"] && (content[0]["source"] as? [String: String])?["media_type"] == "application/pdf")
    }

    @Test func creationsAreRecognisedAndTheirVersionsFollowed() throws {
        let page = "Voici :\n\n```html\n<!DOCTYPE html>\n<html><head><title>Jeu</title></head><body>1</body></html>\n```\nBon jeu."
        let made = try #require(Creation.all(in: page).first)
        #expect(made.kind == .page && made.title == "Jeu" && made.page.contains("viewport"))
        #expect(Creation(language: "html", code: "<b>court</b>") == nil && Creation(language: "swift", code: "let a = 1") == nil)
        #expect(Creation(language: "svg", code: "<svg><title>Phare</title></svg>")?.title == "Phare")
        let messages = [ChatMessage(role: .assistant, text: page), ChatMessage(role: .assistant, text: page.replacing("<body>1", with: "<body>2"))]
        #expect(Creation.versions(of: made, in: messages).count == 2)
    }

    @Test func sentencesAreSaidAsTheyArrive() {
        let start = Phrases.ready("Bonjour à tous. Le prix est de 3.5 euros, dit M. Durand hier. La sui", after: 0, isDone: false)
        #expect(start.phrases == ["Bonjour à tous.", "Le prix est de 3.5 euros, dit M. Durand hier."])
        let end = Phrases.ready("Bonjour à tous. Le prix est de 3.5 euros, dit M. Durand hier. La suite demain", after: start.said, isDone: true)
        #expect(end.phrases == ["La suite demain"] && Phrases.ready("…", after: 0, isDone: true).phrases.isEmpty)
    }

    @Test func codeKeepsItsTextWhenPainted() {
        let code = "let a = \"b\" // fin\nfor i in 0..<3 { print(i) }"
        let pieces = CodePaint.pieces(code, language: "swift")
        #expect(pieces.map(\.text).joined() == code && pieces.contains { $0.text == "let" && $0.color != nil } && pieces.contains { $0.text.contains("// fin") && $0.color != nil })
        #expect(CodePaint.pieces("\"jamais fermé", language: "js").map(\.text).joined() == "\"jamais fermé")
    }

    @Test func aLongPasteBecomesAnAttachment() {
        let draft = ChatDraft(options: ChatOptions()), pasted = String(repeating: "mot ", count: 1200)
        draft.text = "Résume " + pasted + "merci"
        #expect(draft.fold(from: "Résume merci") && draft.text == "Résume merci" && draft.uploads.map(\.data.count) == [pasted.utf8.count])
        draft.text = "Résume merci bien"
        #expect(!draft.fold(from: "Résume merci") && draft.uploads.count == 1)
    }

    @Test func oldTalksStillOpen() throws {
        let old = #"{"id":"6F1E2C1E-0000-4000-8000-000000000001","role":"assistant","text":"Bonjour","date":"2026-12-20T10:00:00Z","attachments":[],"sources":[]}"#
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        #expect(try decoder.decode(ChatMessage.self, from: Data(old.utf8)).steps == nil)
    }
}

private func ~= (whole: String, part: String) -> Bool { whole.contains(part) }
