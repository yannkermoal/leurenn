import Foundation
import Testing
@testable import TouchPresent

/// Une fausse API Claude : aucune demande ne sort de la machine.
final class FakeClaude: URLProtocol, @unchecked Sendable {
    struct Reply: Sendable {
        var status = 200
        var body = ""
        /// Ce que répond Haiku, quand on ne lui demande qu'un numéro.
        var judge: String?
        /// Les réponses suivantes, dans l'ordre ; la dernière se répète.
        var next: [Reply] = []
        /// Un fichier créé par Claude : son nom et son contenu.
        var file: (name: String, text: String)?

        init(status: Int = 200, body: String = "", judge: String? = nil, next: [Reply] = [], file: (name: String, text: String)? = nil) {
            (self.status, self.body, self.judge, self.next, self.file) = (status, body, judge, next, file)
        }
    }

    nonisolated(unsafe) private static var replies: [String: Reply] = [:]
    nonisolated(unsafe) private static var requests: [String: [(URLRequest, Data)]] = [:]
    private static let lock = NSLock()

    /// Une session qui reçoit toujours `reply`, et le nom sous lequel relire ses demandes.
    static func session(_ reply: Reply) -> (URLSession, name: String) {
        let name = UUID().uuidString, configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [FakeClaude.self]
        configuration.httpAdditionalHeaders = ["x-essai": name]
        lock.withLock { replies[name] = reply }
        return (URLSession(configuration: configuration), name)
    }

    static func sent(_ name: String) -> [(URLRequest, Data)] { lock.withLock { requests[name] ?? [] } }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        let name = request.value(forHTTPHeaderField: "x-essai") ?? ""
        var body = Data()
        if let stream = request.httpBodyStream {
            stream.open()
            var bytes = [UInt8](repeating: 0, count: 65536)
            while case let count = stream.read(&bytes, maxLength: bytes.count), count > 0 { body.append(contentsOf: bytes.prefix(count)) }
        }
        let reply = Self.lock.withLock {
            Self.requests[name, default: []].append((request, body))
            var reply = Self.replies[name] ?? Reply(status: 500)
            if let file = reply.file, request.url!.path.contains("/files/") {
                return Reply(body: request.url!.path.hasSuffix("/content") ? file.text : #"{"filename":"\#(file.name)"}"#)
            }
            if body.range(of: Data("claude-haiku".utf8)) != nil { if let judge = reply.judge { reply.body = judge } } else if var next = reply.next.first {
                (next.judge, next.file) = (reply.judge, reply.file)
                next.next = Array(reply.next.dropFirst())
                Self.replies[name] = next
            }
            return reply
        }
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: reply.status, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(reply.body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    static func stream(_ events: [String]) -> String { events.map { "event: x\ndata: \($0)\n\n" }.joined() }
    static func text(_ text: String, citing: [Int] = [], at index: Int = 0) -> [String] {
        let quoted = String(decoding: try! JSONEncoder().encode(text), as: UTF8.self)
        return [#"{"type":"content_block_start","index":\#(index),"content_block":{"type":"text","text":""}}"#,
                #"{"type":"content_block_delta","index":\#(index),"delta":{"type":"text_delta","text":\#(quoted)}}"#]
            + citing.map { #"{"type":"content_block_delta","index":\#(index),"delta":{"type":"citations_delta","citation":{"type":"search_result_location","search_result_index":\#($0)}}}"# }
    }
    static let start = #"{"type":"message_start","message":{"model":"claude-sonnet-5-6"}}"#
    static let end = [#"{"type":"message_delta","delta":{"stop_reason":"end_turn"}}"#, #"{"type":"message_stop"}"#]
}

struct ClaudeTests {
    private func client(_ reply: FakeClaude.Reply, model: String = "claude-sonnet-5-6") -> (ClaudeClient, String) {
        let (session, name) = FakeClaude.session(reply)
        return (ClaudeClient(key: "sk-ant-essai", model: model, session: session), name)
    }

    private func answer(_ client: ClaudeClient) async throws -> ClaudeDraft {
        var last = ClaudeDraft()
        for try await draft in client.stream(system: "Consigne", turns: [.init(question: "Quel tarif ?")]) { last = draft }
        return last
    }

    @Test func sourcesAreNumberedInTheOrderTheyAreCited() async throws {
        let events = [FakeClaude.start] + FakeClaude.text("Quarante euros", citing: [2, 0]) + FakeClaude.text(", sans engagement.", citing: [2], at: 1) + FakeClaude.end
        let draft = try await answer(client(.init(body: FakeClaude.stream(events))).0)
        #expect(draft.cited == [2, 0] && draft.author == "Sonnet 5.6" && draft.isDone)
        #expect(draft.plain == "Quarante euros, sans engagement.")
        #expect(draft.marked == "Quarante euros\(ClaudeRender.marker(1))\(ClaudeRender.marker(2)), sans engagement.\(ClaudeRender.marker(1))")
    }

    @Test func aRefusalAndACutAnswerAreSaid() async throws {
        let refused = client(.init(body: FakeClaude.stream([FakeClaude.start, #"{"type":"message_delta","delta":{"stop_reason":"refusal"}}"#, FakeClaude.end[1]]))).0
        await #expect(throws: ClaudeClient.Failure.self) { try await answer(refused) }
        let long = client(.init(body: FakeClaude.stream([FakeClaude.start] + FakeClaude.text("Début") + [#"{"type":"message_delta","delta":{"stop_reason":"max_tokens"}}"#, FakeClaude.end[1]]))).0
        #expect(try await answer(long).note != nil)
    }

    /// La connexion tombe au milieu : la réponse n'est pas prise pour entière.
    @Test func anInterruptedAnswerIsNotAWholeOne() async throws {
        let cut = client(.init(body: FakeClaude.stream([FakeClaude.start] + FakeClaude.text("Quarante")))).0
        do {
            _ = try await answer(cut)
            Issue.record("une réponse coupée est passée pour finie")
        } catch let error as ClaudeClient.Failure { #expect(error.isOffline) }
    }

    @Test func aRefusedKeyIsExplained() async {
        let bad = client(.init(status: 401, body: #"{"error":{"message":"invalid x-api-key"}}"#)).0
        await #expect(throws: ClaudeClient.Failure(message: ClaudeWire.errorMessage(status: 401, body: ""))) { try await bad.check() }
        await #expect(throws: ClaudeClient.Failure(message: ClaudeWire.errorMessage(status: 401, body: ""))) { try await answer(bad) }
    }

    @Test(arguments: ClaudeWire.models.map(\.id)) func theRequestSuitsEachModel(_ model: String) throws {
        let client = ClaudeClient(key: "sk-ant-essai", model: model)
        let turns = [ClaudeClient.Turn(question: "Quel tarif ?", answer: "Quarante euros."),
                     ClaudeClient.Turn(question: "Et pour dix ?", passages: [.init(title: "Tarifs", text: "Dix : 70 euros")])]
        let request = try client.request(system: "Consigne", turns: turns, maxTokens: 500)
        let data = try #require(request.httpBody)
        let body = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        let isHaiku = model.contains("haiku")
        #expect((body["fallbacks"] as? String) == (isHaiku ? nil : "default"))
        #expect((request.value(forHTTPHeaderField: "anthropic-beta") == nil) == isHaiku)
        #expect(request.url?.absoluteString == "https://api.anthropic.com/v1/messages" && request.value(forHTTPHeaderField: "x-api-key") == "sk-ant-essai")
        let messages = try #require(body["messages"] as? [[String: Any]])
        #expect(messages.map { $0["role"] as? String } == ["user", "assistant", "user"])
        let last = try #require(messages.last?["content"] as? [[String: Any]])
        #expect(last.map { $0["type"] as? String } == ["search_result", "text"] && (last[0]["citations"] as? [String: Bool]) == ["enabled": true])
    }

    @MainActor @Test func onlyAnAcceptedKeyIsKept() async throws {
        nonisolated(unsafe) var kept: String?
        let store = PhoneAI.KeyStore { kept } save: { kept = $0; return true }
        let settings = try #require(UserDefaults(suiteName: UUID().uuidString))
        let refusing = FakeClaude.session(.init(status: 401)), ai = PhoneAI(store: store, settings: settings, session: refusing.0)
        await #expect(throws: ClaudeClient.Failure.self) { try await ai.use("mot de passe") }
        #expect(FakeClaude.sent(refusing.name).isEmpty)
        await #expect(throws: ClaudeClient.Failure.self) { try await ai.use("sk-ant-refusée") }
        #expect(kept == nil && !ai.hasKey && FakeClaude.sent(refusing.name).count == 1)
        let accepting = PhoneAI(store: store, settings: settings, session: FakeClaude.session(.init(body: "{}")).0)
        try await accepting.use("  sk-ant-bonne\n")
        #expect(kept == "sk-ant-bonne" && accepting.hasKey && accepting.client?.key == "sk-ant-bonne")
        accepting.forgetKey()
        #expect(kept == nil && accepting.client == nil)
    }
}
