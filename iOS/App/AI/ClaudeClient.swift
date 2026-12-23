import Foundation

/// Claude, appelé directement depuis l'iPhone avec la clé de l'utilisateur, sans passer par le Mac.
struct ClaudeClient: Sendable {
    struct Failure: LocalizedError, Equatable {
        var message: String
        /// Pas de réseau, ou l'API est injoignable : le Mac peut prendre le relais.
        var isOffline = false
        /// L'outil de recherche sur le Web est coupé pour cette clé, ou absent de ce modèle.
        var refusesWeb = false
        var errorDescription: String? { message }
    }

    let key: String
    let model: String
    var server = ClaudeClient.home
    var session = URLSession.shared

    /// L'API d'Anthropic. Les essais parlent à une fausse IA, sur cette machine.
    static let home: URL = {
        #if DEBUG
        if let fake = ProcessInfo.processInfo.environment["FAUSSE_IA"].flatMap(URL.init(string:)), fake.host() == "127.0.0.1" { return fake }
        #endif
        return URL(string: "https://api.anthropic.com")!
    }()

    /// Un passage de document remis à Claude, qui cite ceux dont il se sert.
    struct Passage: Sendable {
        var title: String
        var text: String
    }

    /// Une question, ses passages, et la réponse déjà donnée s'il y en a une.
    struct Turn: Sendable {
        var question: String
        var passages: [Passage] = []
        var answer: String?
    }

    /// La réponse, morceau par morceau.
    func stream(system: String, turns: [Turn], maxTokens: Int = 8000) -> AsyncThrowingStream<ClaudeDraft, any Error> {
        stream { try request(system: system, turns: turns, maxTokens: maxTokens) }
    }

    func stream(_ make: @escaping @Sendable () throws -> URLRequest) -> AsyncThrowingStream<ClaudeDraft, any Error> {
        AsyncThrowingStream { output in
            let task = Task {
                do {
                    let request = try make()
                    let (bytes, response) = try await reach { try await session.bytes(for: request) }
                    let status = (response as? HTTPURLResponse)?.statusCode ?? 0
                    guard status == 200 else {
                        var body = ""
                        for try await line in bytes.lines { body += line }
                        let told = body.lowercased()
                        throw Failure(message: ClaudeWire.errorMessage(status: status, body: body),
                                      refusesWeb: status == 400 && (told.contains("web search") || told.contains("web_search")))
                    }
                    var draft = ClaudeDraft()
                    for try await line in bytes.lines where line.hasPrefix("data:") {
                        guard let event = try? JSONSerialization.jsonObject(with: Data(line.dropFirst(5).utf8)) as? [String: Any],
                              draft.receive(event) else { continue }
                        if let failure = draft.failure { throw Failure(message: failure) }
                        output.yield(draft)
                    }
                    guard draft.isDone else { throw Failure(message: String(localized: "Réponse interrompue : la connexion a été coupée."), isOffline: true) }
                    output.finish()
                } catch let error as URLError where error.code != .cancelled {
                    output.finish(throwing: Failure(message: Self.offline(error), isOffline: true))
                } catch { output.finish(throwing: error) }
            }
            output.onTermination = { _ in task.cancel() }
        }
    }

    /// Une réponse courte, d'un bloc.
    func complete(system: String, prompt: String, maxTokens: Int = 1200) async throws -> String {
        var text = ""
        for try await draft in stream(system: system, turns: [Turn(question: prompt)], maxTokens: maxTokens) { text = draft.plain }
        return text
    }

    /// Demande à l'API si la clé est bonne. Ne coûte rien.
    func check() async throws {
        var request = URLRequest(url: server.appending(path: "v1/models"))
        request.timeoutInterval = 15
        sign(&request)
        do {
            let (data, response) = try await session.data(for: request)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard status == 200 else { throw Failure(message: ClaudeWire.errorMessage(status: status, body: String(decoding: data, as: UTF8.self))) }
        } catch let error as URLError { throw Failure(message: Self.offline(error), isOffline: true) }
    }

    /// Un réseau qui hésite au moment de se connecter : un second essai, rien n'est encore facturé.
    private func reach<T>(_ connect: () async throws -> T) async throws -> T {
        do { return try await connect() } catch let error as URLError where [.networkConnectionLost, .cannotConnectToHost, .timedOut].contains(error.code) {
            try await Task.sleep(for: .milliseconds(400))
            return try await connect()
        }
    }

    private static func offline(_ error: URLError) -> String {
        error.code == .notConnectedToInternet ? String(localized: "Pas de connexion Internet.")
            : String(localized: "L'API d'Anthropic est injoignable (\(error.localizedDescription)).")
    }

    private func sign(_ request: inout URLRequest) {
        request.setValue(key, forHTTPHeaderField: "x-api-key")
        request.setValue("2026-10-21", forHTTPHeaderField: "anthropic-version")
    }

    /// Les passages partent comme des résultats de recherche : Claude cite de lui-même ceux qui appuient sa réponse, et les
    /// numérote sur toute la conversation, dans l'ordre où ils y apparaissent.
    func request(system: String, turns: [Turn], maxTokens: Int) throws -> URLRequest {
        var messages: [[String: Any]] = []
        for (number, turn) in turns.enumerated() {
            var content: [[String: Any]] = turn.passages.enumerated().map { rank, passage in
                ["type": "search_result", "source": "touchpresent://passage/\(number)-\(rank)", "title": passage.title,
                 "content": [["type": "text", "text": passage.text]], "citations": ["enabled": true]]
            }
            content.append(["type": "text", "text": turn.question])
            messages.append(["role": "user", "content": content])
            if let answer = turn.answer { messages.append(["role": "assistant", "content": [["type": "text", "text": answer]]]) }
        }
        return try post(["model": model, "max_tokens": maxTokens, "stream": true, "output_config": ["effort": "low"],
                         "system": system, "messages": messages], timeout: 60)
    }

    /// Une demande à Claude, signée.
    func post(_ body: [String: Any], timeout: TimeInterval) throws -> URLRequest {
        var body = body
        var request = URLRequest(url: server.appending(path: "v1/messages"))
        request.httpMethod = "POST"
        request.timeoutInterval = timeout
        sign(&request)
        // Refus par excès de prudence : un modèle voisin reprend la question. Haiku n'a pas de relais.
        if !model.hasPrefix("claude-haiku") {
            body["fallbacks"] = "default"
            request.setValue("server-side-fallback-2026-07-01", forHTTPHeaderField: "anthropic-beta")
        }
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        return request
    }
}

/// La réponse en train de s'écrire, reconstruite évènement par évènement.
struct ClaudeDraft: Sendable, Equatable {
    private struct Segment: Equatable {
        var text = ""
        var sources: [Int] = []
        /// Rangs dans `pages`.
        var pages: [Int] = []
    }

    /// Une page Web citée.
    struct Page: Equatable, Sendable {
        var url: URL
        var title: String
        var host: String { (url.host() ?? url.absoluteString).replacing(#/^www\./#, with: "") }
    }

    /// Ce que fait Claude quand il n'écrit pas.
    enum Stage: Equatable, Sendable {
        case thinking
        /// La recherche en cours sur le Web ; vide tant qu'elle n'est pas formulée.
        case searching(String)
    }

    private var segments: [Segment] = []
    private var blocks: [Int: Int] = [:]
    private var queries: [Int: String] = [:]
    private var hasSearched = false
    private(set) var pages: [Page] = []
    private(set) var stage: Stage?
    private(set) var author: String?
    private(set) var note: String?
    private(set) var failure: String?
    private(set) var isDone = false

    /// Les passages cités, dans l'ordre de leur première citation.
    var cited: [Int] {
        var seen = Set<Int>()
        return segments.flatMap(\.sources).filter { seen.insert($0).inserted }
    }

    /// Le texte seul.
    var plain: String { segments.map(\.text).joined() }

    /// Le texte et les numéros de ses sources, tels que l'app les affiche : les passages d'abord, puis les pages Web.
    var marked: String {
        let numbers = Dictionary(uniqueKeysWithValues: cited.enumerated().map { ($1, $0 + 1) })
        return segments.map { segment in
            segment.text + segment.sources.compactMap { numbers[$0].map(ClaudeRender.marker) }.joined()
                + segment.pages.map { ClaudeRender.marker(numbers.count + $0 + 1) }.joined()
        }.joined()
    }

    /// Vrai si l'évènement change quelque chose à montrer.
    mutating func receive(_ event: [String: Any]) -> Bool {
        switch event["type"] as? String {
        case "message_start":
            author = ((event["message"] as? [String: Any])?["model"] as? String).map(ClaudeWire.name)
        case "content_block_start":
            guard let index = event["index"] as? Int, let block = event["content_block"] as? [String: Any] else { return false }
            switch block["type"] as? String {
            case "text":
                // Après une recherche, la réponse commence un nouveau paragraphe.
                let gap = hasSearched && !plain.isEmpty && !plain.hasSuffix("\n") ? "\n\n" : ""
                hasSearched = false
                stage = nil
                segments.append(Segment(text: gap + (block["text"] as? String ?? "")))
                blocks[index] = segments.count - 1
            case "thinking", "redacted_thinking": stage = .thinking
            case "server_tool_use":
                guard block["name"] as? String == "web_search" else { return false }
                queries[index] = ""
                stage = .searching((block["input"] as? [String: Any])?["query"] as? String ?? "")
            case "web_search_tool_result":
                stage = nil
                hasSearched = true
                // Limite de recherches atteinte : Claude conclut avec ce qu'il a. Le reste est une panne.
                if let code = (block["content"] as? [String: Any])?["error_code"] as? String, code != "max_uses_exceeded" {
                    note = String(localized: "La recherche sur le Web n'a pas abouti (\(code)).")
                }
            case "fallback":
                guard let to = (block["to"] as? [String: Any])?["model"] as? String else { return false }
                author = ClaudeWire.name(to)
                note = String(localized: "Réponse reprise par \(ClaudeWire.name(to)).")
            default: return false
            }
        case "content_block_delta":
            if let index = event["index"] as? Int, let begun = queries[index] {
                let json = begun + ((event["delta"] as? [String: Any])?["partial_json"] as? String ?? "")
                queries[index] = json
                guard let query = ((try? JSONSerialization.jsonObject(with: Data(json.utf8))) as? [String: Any])?["query"] as? String else { return false }
                stage = .searching(query)
                return true
            }
            guard let place = (event["index"] as? Int).flatMap({ blocks[$0] }), let delta = event["delta"] as? [String: Any] else { return false }
            switch delta["type"] as? String {
            case "text_delta": segments[place].text += delta["text"] as? String ?? ""
            case "citations_delta":
                let citation = delta["citation"] as? [String: Any]
                if let source = citation?["search_result_index"] as? Int {
                    guard !segments[place].sources.contains(source) else { return false }
                    segments[place].sources.append(source)
                } else {
                    guard citation?["type"] as? String == "web_search_result_location", let url = (citation?["url"] as? String).flatMap(URL.init(string:)),
                          ["http", "https"].contains(url.scheme?.lowercased()) else { return false }
                    let title = (citation?["title"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                    let page = pages.firstIndex { $0.url == url } ?? pages.count
                    if page == pages.count { pages.append(Page(url: url, title: title.isEmpty ? url.absoluteString : title)) }
                    guard !segments[place].pages.contains(page) else { return false }
                    segments[place].pages.append(page)
                }
            default: return false
            }
        case "message_delta":
            let delta = event["delta"] as? [String: Any]
            switch delta?["stop_reason"] as? String {
            case "refusal":
                let why = (delta?["stop_details"] as? [String: Any])?["explanation"] as? String
                failure = String(localized: "Claude n'a pas répondu à cette question.") + (why.map { " \($0)" } ?? "")
            case "max_tokens": note = String(localized: "Réponse coupée : elle dépassait la longueur prévue.")
            case "pause_turn": note = String(localized: "Recherche interrompue avant la fin : la réponse peut être incomplète.")
            default: return false
            }
        case "message_stop":
            stage = nil
            isDone = true
        case "error":
            let message = (event["error"] as? [String: Any])?["message"] as? String
            failure = message.map { String(localized: "Claude a renvoyé une erreur : \($0)") } ?? String(localized: "Claude a renvoyé une erreur.")
        default: return false
        }
        return true
    }
}
