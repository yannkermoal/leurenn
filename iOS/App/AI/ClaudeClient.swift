import Foundation

/// Claude, appelé directement depuis l'iPhone avec la clé de l'utilisateur, sans passer par le Mac.
struct ClaudeClient: Sendable {
    struct Failure: LocalizedError, Equatable {
        var message: String
        /// Pas de réseau, ou l'API est injoignable : le Mac peut prendre le relais.
        var isOffline = false
        /// L'outil de recherche sur le Web est coupé pour cette clé, ou absent de ce modèle.
        var refusesWeb = false
        /// Les fichiers et calculs sont coupés pour cette clé, ou la machine de la discussion a expiré.
        var refusesFiles = false
        var lostContainer = false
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
                    var request = try make(), draft = ClaudeDraft(), pauses = 0
                    while true {
                        let sent = request
                        let (bytes, response) = try await reach { try await session.bytes(for: sent) }
                        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
                        guard status == 200 else {
                            var body = ""
                            for try await line in bytes.lines { body += line }
                            let told = body.lowercased()
                            throw Failure(message: ClaudeWire.errorMessage(status: status, body: body),
                                          refusesWeb: status == 400 && ["web search", "web_search", "web fetch", "web_fetch"].contains { told.contains($0) },
                                          refusesFiles: status == 400 && (told.contains("code execution") || told.contains("code_execution")),
                                          lostContainer: [400, 404].contains(status) && told.contains("container"))
                        }
                        var turn = RawTurn()
                        for try await line in bytes.lines where line.hasPrefix("data:") {
                            guard let event = try? JSONSerialization.jsonObject(with: Data(line.dropFirst(5).utf8)) as? [String: Any] else { continue }
                            turn.receive(event)
                            guard draft.receive(event) else { continue }
                            if let failure = draft.failure { throw Failure(message: failure) }
                            output.yield(draft)
                        }
                        guard draft.isDone else { throw Failure(message: String(localized: "Réponse interrompue : la connexion a été coupée."), isOffline: true) }
                        // Un long travail s'interrompt de lui-même : on lui rend ce qu'il a fait, et il continue.
                        guard draft.isPaused, pauses < 6, let next = turn.resumed(sent, container: draft.container) else { break }
                        pauses += 1
                        draft.resume()
                        request = next
                    }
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

    /// Un fichier que Claude a créé : son nom et son contenu. Il est ensuite effacé de chez Anthropic.
    func collect(_ id: String) async throws -> (name: String, data: Data) {
        func ask(_ path: String, _ method: String = "GET") async throws -> Data {
            var request = URLRequest(url: server.appending(path: "v1/files/" + path))
            request.httpMethod = method
            request.timeoutInterval = 60
            sign(&request)
            let (data, response) = try await session.data(for: request)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard status == 200 else { throw Failure(message: ClaudeWire.errorMessage(status: status, body: String(decoding: data, as: UTF8.self))) }
            return data
        }
        let about = try JSONSerialization.jsonObject(with: await ask(id)) as? [String: Any], data = try await ask(id + "/content")
        _ = try? await ask(id, "DELETE")
        // Un nom, jamais un chemin.
        let name = (about?["filename"] as? String ?? "").split(separator: "/").last.map(String.init) ?? ""
        return (name.isEmpty || name.hasPrefix(".") ? String(localized: "Fichier") : name, data)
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

/// Les blocs d'une réponse tels qu'ils arrivent, pour les rendre à Claude quand il s'est interrompu.
private struct RawTurn {
    private var blocks: [Int: [String: Any]] = [:]
    private var inputs: [Int: String] = [:]

    mutating func receive(_ event: [String: Any]) {
        guard let index = event["index"] as? Int else { return }
        switch event["type"] as? String {
        case "content_block_start": blocks[index] = event["content_block"] as? [String: Any]
        case "content_block_delta":
            guard let delta = event["delta"] as? [String: Any], var block = blocks[index] else { return }
            for key in ["text", "thinking", "signature"] {
                if let more = delta[key] as? String { block[key] = (block[key] as? String ?? "") + more }
            }
            if let more = delta["partial_json"] as? String { inputs[index, default: ""] += more }
            if let citation = delta["citation"] { block["citations"] = (block["citations"] as? [Any] ?? []) + [citation] }
            blocks[index] = block
        default: break
        }
    }

    /// La même demande, avec le début de la réponse à la fin.
    func resumed(_ request: URLRequest, container: String?) -> URLRequest? {
        guard let old = request.httpBody, var body = (try? JSONSerialization.jsonObject(with: old)) as? [String: Any], !blocks.isEmpty else { return nil }
        let content = blocks.keys.sorted().compactMap { index -> [String: Any]? in
            var block = blocks[index]
            if let json = inputs[index], let input = try? JSONSerialization.jsonObject(with: Data(json.utf8)) { block?["input"] = input }
            // Un bloc de texte vide est refusé.
            return block?["type"] as? String == "text" && (block?["text"] as? String ?? "").isEmpty ? nil : block
        }
        body["messages"] = (body["messages"] as? [Any] ?? []) + [["role": "assistant", "content": content]]
        if let container { body["container"] = container }
        var next = request
        next.httpBody = try? JSONSerialization.data(withJSONObject: body)
        return next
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
        /// La page en train d'être lue.
        case reading(String)
        /// Un calcul ou un fichier en cours.
        case working
        /// Les fichiers créés arrivent sur l'iPhone.
        case collecting
    }

    private var segments: [Segment] = []
    private var blocks: [Int: Int] = [:]
    /// L'entrée d'un outil, reçue par morceaux : son étape, et le JSON déjà arrivé.
    private var inputs: [Int: (step: Int, name: String, json: String)] = [:]
    private var calls: [String: Int] = [:]
    private var since: Date?
    private var hasSearched = false
    private(set) var pages: [Page] = []
    var stage: Stage?
    /// Résumé de la réflexion, et le temps qu'elle a pris.
    private(set) var thought = ""
    private(set) var pondered: TimeInterval = 0
    private(set) var steps: [ChatStep] = []
    /// Identifiants des fichiers créés, et de la machine qui les garde.
    private(set) var files: [String] = []
    private(set) var container: String?
    private(set) var author: String?
    private(set) var note: String?
    private(set) var failure: String?
    private(set) var isDone = false
    /// Claude s'est interrompu au milieu d'un long travail.
    private(set) var isPaused = false

    mutating func resume() {
        isDone = false
        isPaused = false
        note = nil
    }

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

    static func == (a: Self, b: Self) -> Bool {
        a.segments == b.segments && a.stage == b.stage && a.thought == b.thought && a.steps == b.steps && a.pages == b.pages && a.files == b.files
            && a.author == b.author && a.note == b.note && a.failure == b.failure && a.isDone == b.isDone
    }

    /// Vrai si l'évènement change quelque chose à montrer.
    mutating func receive(_ event: [String: Any], now: Date = .now) -> Bool {
        let kind = event["type"] as? String
        if let since, kind == "content_block_stop" || kind == "message_stop" {
            pondered += now.timeIntervalSince(since)
            self.since = nil
        }
        for place in ["message", "delta"] {
            if let id = ((event[place] as? [String: Any])?["container"] as? [String: Any])?["id"] as? String { container = id }
        }
        switch kind {
        case "message_start":
            blocks = [:]
            inputs = [:]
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
            case "thinking", "redacted_thinking":
                stage = .thinking
                since = now
                if !thought.isEmpty { thought += "\n\n" }
                thought += block["thinking"] as? String ?? ""
            case "server_tool_use":
                guard let name = block["name"] as? String, let step = Self.step(name, [:]) else { return false }
                steps.append(step)
                inputs[index] = (steps.count - 1, name, "")
                if let id = block["id"] as? String { calls[id] = steps.count - 1 }
                use(name, block["input"] as? [String: Any] ?? [:], at: steps.count - 1)
            case "web_fetch_tool_result":
                stage = nil
                hasSearched = true
                guard let content = block["content"] as? [String: Any], let step = (block["tool_use_id"] as? String).flatMap({ calls[$0] }) else { return true }
                if let code = content["error_code"] as? String { steps[step].detail = String(localized: "Page illisible (\(code)).") }
                if let url = (content["url"] as? String).flatMap(URL.init(string:)), ["http", "https"].contains(url.scheme?.lowercased()) {
                    let title = ((content["content"] as? [String: Any])?["title"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                    if !title.isEmpty { steps[step].detail = title }
                    if !pages.contains(where: { $0.url == url }) { pages.append(Page(url: url, title: title.isEmpty ? url.absoluteString : title)) }
                }
            case "bash_code_execution_tool_result", "text_editor_code_execution_tool_result":
                stage = nil
                hasSearched = true
                guard let content = block["content"] as? [String: Any] else { return true }
                files += (content["content"] as? [[String: Any]] ?? []).compactMap { $0["file_id"] as? String }
                let said = [content["stdout"], content["stderr"]].compactMap { $0 as? String }.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
                let error = (content["error_code"] as? String).map { String(localized: "Échec (\($0)).") }
                if let step = (block["tool_use_id"] as? String).flatMap({ calls[$0] }), let more = error ?? (said.isEmpty ? nil : said) {
                    steps[step].detail = [steps[step].detail, String(more.prefix(2000))].compactMap(\.self).joined(separator: "\n\n")
                }
            case "web_search_tool_result":
                stage = nil
                hasSearched = true
                if let found = block["content"] as? [[String: Any]], let step = (block["tool_use_id"] as? String).flatMap({ calls[$0] }) {
                    steps[step].detail = found.compactMap { $0["title"] as? String }.prefix(8).joined(separator: "\n")
                }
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
            if let index = event["index"] as? Int, let begun = inputs[index] {
                let json = begun.json + ((event["delta"] as? [String: Any])?["partial_json"] as? String ?? "")
                inputs[index]?.json = json
                // Le JSON n'est lisible qu'une fois complet : inutile d'essayer avant l'accolade finale.
                guard json.hasSuffix("}"), let input = (try? JSONSerialization.jsonObject(with: Data(json.utf8))) as? [String: Any] else { return false }
                use(begun.name, input, at: begun.step)
                return true
            }
            if let delta = event["delta"] as? [String: Any], delta["type"] as? String == "thinking_delta" {
                thought += delta["thinking"] as? String ?? ""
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
            case "pause_turn":
                isPaused = true
                note = String(localized: "Travail interrompu avant la fin : la réponse peut être incomplète.")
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

    private mutating func use(_ name: String, _ input: [String: Any], at place: Int) {
        if let step = Self.step(name, input) { steps[place] = step }
        switch name {
        case "web_search": stage = .searching(steps[place].title)
        case "web_fetch": stage = .reading(steps[place].title)
        default: stage = .working
        }
    }

    /// Ce que montre l'appel d'un outil ; nil : un outil que l'app ne connaît pas.
    private static func step(_ name: String, _ input: [String: Any]) -> ChatStep? {
        switch name {
        case "web_search": return ChatStep(kind: .search, title: input["query"] as? String ?? "")
        case "web_fetch":
            let address = input["url"] as? String ?? ""
            return ChatStep(kind: .page, title: URL(string: address).flatMap { $0.host() }?.replacing(#/^www\./#, with: "") ?? address)
        case "bash_code_execution": return ChatStep(kind: .code, title: String(localized: "Calcul"), detail: (input["command"] as? String).map { String($0.prefix(4000)) })
        case "text_editor_code_execution":
            let file = (input["path"] as? String)?.split(separator: "/").last.map(String.init) ?? ""
            return ChatStep(kind: .code, title: file.isEmpty ? String(localized: "Écriture du code") : String(localized: "Écriture de \(file)"),
                            detail: (input["file_text"] as? String ?? input["new_str"] as? String).map { String($0.prefix(4000)) })
        default: return nil
        }
    }
}
