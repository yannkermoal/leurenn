import AppKit
import Security
import SwiftUI

// MARK: - Réglages et clé

/// Réponses rédigées par Claude à partir des passages trouvés. Désactivé par défaut :
/// chaque utilisateur active l'option et fournit sa propre clé API, rangée dans le Trousseau.
enum ClaudeConfig {
    struct Model { let id: String; let name: String; let note: String }

    static let models = [
        Model(id: "claude-sonnet-5-5", name: "Sonnet 5.5", note: String(localized: "environ 1 centime par réponse")),
        Model(id: "claude-haiku-5-5", name: "Haiku 5.5", note: String(localized: "le plus rapide, moins d'un dixième de centime")),
        Model(id: "claude-opus-5-5", name: "Opus 5.5", note: String(localized: "le plus fin, environ 2 centimes")),
    ]
    static let defaultModel = "claude-sonnet-5-5"
    /// Passages envoyés avec la question.
    static let passageCount = 8

    /// Qui rédige : Claude (API d'Anthropic), Gemini (Google AI Studio) ou un modèle du serveur local (Qwen, Gemma… via Ollama).
    enum Provider: String { case claude, gemini, local }
    static var provider: Provider {
        UserDefaults.standard.string(forKey: "answerProvider").flatMap(Provider.init) ?? .claude
    }
    static var providerTitle: String {
        switch provider {
        case .claude: return "Claude"
        case .gemini: return "Gemini"
        case .local: return String(localized: "Modèle local")
        }
    }

    static var enabled: Bool { UserDefaults.standard.bool(forKey: "claudeEnabled") }
    /// Capture → IA : toujours une API en ligne, jamais le modèle local. Réglage « visionProvider » :
    /// auto (Claude d'abord, Gemini s'il n'y a pas de clé Claude), claude ou gemini.
    enum VisionProvider { case claude, gemini }
    static var visionChoice: String { UserDefaults.standard.string(forKey: "visionProvider") ?? "auto" }
    static var visionProvider: VisionProvider? {
        switch visionChoice {
        case "claude": return KeyVault.has(.claude) ? .claude : nil
        case "gemini": return KeyVault.has(.google) ? .gemini : nil
        default: return KeyVault.has(.claude) ? .claude : KeyVault.has(.google) ? .gemini : nil
        }
    }
    /// Modèle Gemini des réponses, de la capture et du prompteur (offre gratuite d'AI Studio possible).
    static let geminiModel = "gemini-3.8-flash"
    static var model: String { UserDefaults.standard.string(forKey: "claudeModel") ?? defaultModel }
    static var ready: Bool {
        guard enabled else { return false }
        switch provider {
        case .claude: return KeyVault.has(.claude)
        case .gemini: return KeyVault.has(.google)
        case .local: return !LocalServer.baseURL.isEmpty
        }
    }

    /// Vérifie le fournisseur sans rien rédiger ni facturer : la liste des modèles de l'API d'Anthropic
    /// (ce qui valide la clé), ou celle du serveur local (le modèle choisi doit y être).
    static func test() async -> (ok: Bool, message: String) {
        if provider == .local {
            do {
                let names = try await LocalServer.models()
                let model = LocalServer.chatModel
                return names.contains(model)
                    ? (true, String(localized: "Le serveur local répond et propose \(model)."))
                    : (false, String(localized: "Le serveur répond, mais \(model) n'y est pas installé (ollama pull \(model))."))
            } catch {
                return (false, error.localizedDescription)
            }
        }
        if provider == .gemini {
            guard let key = KeyVault.read(.google) else { return (false, String(localized: "Aucune clé Google AI Studio : ajoutez-la ci-dessous.")) }
            // La fiche du modèle : valide la clé sans rien générer ni consommer de quota de génération.
            var request = URLRequest(url: URL(string: "https://generativelanguage.googleapis.com/v1beta/models/\(geminiModel)")!)
            request.timeoutInterval = 15
            request.setValue(key, forHTTPHeaderField: "x-goog-api-key")
            do {
                let (data, response) = try await URLSession.shared.data(for: request)
                let status = (response as? HTTPURLResponse)?.statusCode ?? 0
                guard status == 200 else {
                    return (false, GeminiClient.Failure.http(status, ClaudeAnswer.geminiDetail(String(decoding: data, as: UTF8.self))).localizedDescription)
                }
                return (true, String(localized: "Clé acceptée : \(geminiModel) est disponible. Le test n'a rien coûté."))
            } catch {
                return (false, String(localized: "Google AI Studio est injoignable (\(error.localizedDescription))."))
            }
        }
        guard let key = KeyVault.read(.claude) else { return (false, String(localized: "Aucune clé API Claude : ajoutez-la ci-dessous.")) }
        var request = URLRequest(url: URL(string: "https://api.anthropic.com/v1/models?limit=100")!)
        request.timeoutInterval = 15
        request.setValue(key, forHTTPHeaderField: "x-api-key")
        request.setValue("2026-10-21", forHTTPHeaderField: "anthropic-version")
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard status == 200 else {
                return (false, ClaudeAnswer.errorMessage(status: status, body: String(decoding: data, as: UTF8.self)))
            }
            let ids = ((try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["data"] as? [[String: Any]] ?? [])
                .compactMap { $0["id"] as? String }
            return ids.contains(model)
                ? (true, String(localized: "Clé acceptée : \(name(model)) est disponible. Le test n'a rien coûté."))
                : (true, String(localized: "Clé acceptée. Le test n'a rien coûté."))
        } catch {
            return (false, String(localized: "L'API d'Anthropic est injoignable (\(error.localizedDescription))."))
        }
    }

    static func name(_ id: String) -> String {
        models.first { id.hasPrefix($0.id) }?.name ?? id
    }
}

// MARK: - Réponse en direct

/// Une question, les passages envoyés et la réponse qui arrive au fil de l'eau.
/// Les passages sont transmis comme résultats de recherche : Claude cite ceux qu'il utilise.
final class ClaudeAnswer: ObservableObject {
    enum State: Equatable { case idle, waiting, streaming, done, failed(String) }

    struct Segment {
        var text: String
        /// Indices dans `passages` des sources citées par ce morceau de texte.
        var sources: [Int] = []
    }

    @Published private(set) var state: State = .idle
    @Published private(set) var segments: [Segment] = []
    @Published private(set) var passages: [PassageHit] = []
    @Published private(set) var question = ""
    @Published private(set) var modelName = ""
    @Published private(set) var providerTitle = "Claude"
    /// Capture envoyée avec la question (réponse sur une image, sans passages).
    @Published private(set) var image: CGImage?
    /// Modèle local : texte brut reçu, où les sources sont notées [n].
    private var local = false
    /// Réponse de Gemini (capture sans clé Claude).
    private var gemini = false
    private var raw = ""
    @Published private(set) var note: String?
    /// Réponse étendue ou experte : étape en cours, mode et rapport écrit.
    @Published private(set) var stage: String?
    @Published private(set) var mode: AnswerMode = .simple
    @Published private(set) var reportURL: URL?
    @Published private(set) var deep: DeepResult?

    private var task: Task<Void, Never>?
    /// Index du bloc dans le flux → index du segment.
    private var blocks: [Int: Int] = [:]

    /// Sources citées, dans l'ordre de leur première citation (numérotées 1, 2, 3…).
    var cited: [Int] {
        var seen: [Int] = []
        for index in segments.flatMap(\.sources) where !seen.contains(index) { seen.append(index) }
        return seen
    }

    var plainText: String { segments.map(\.text).joined() }

    func ask(_ question: String, passages: [PassageHit]) {
        begin(question, passages: passages)
        if gemini {
            guard let key = KeyVault.read(.google) else {
                state = .failed(String(localized: "Aucune clé Google AI Studio : ajoutez-la dans Réglages › IA."))
                return
            }
            let request = Self.geminiAnswerRequest(question: question, passages: passages, key: key)
            task = Task { [weak self] in await self?.stream(request) }
            return
        }
        if local {
            do {
                let request = try Self.localRequest(question: question, passages: passages)
                task = Task { [weak self] in await self?.stream(request) }
            } catch {
                state = .failed(error.localizedDescription)
            }
            return
        }
        guard let key = KeyVault.read(.claude) else {
            state = .failed(String(localized: "Aucune clé API : ajoutez-la dans Réglages › IA."))
            return
        }
        let request = Self.request(question: question, passages: passages, key: key)
        task = Task { [weak self] in await self?.stream(request) }
    }

    /// Mode étendu ou expert : analyste, puis contradicteur et vérifications selon les réglages.
    func askDeep(_ question: String, passages: [PassageHit], mode: AnswerMode) {
        begin(question, passages: passages)
        self.mode = mode
        modelName += " · \(mode.title)"
        stage = String(localized: "Préparation des \(passages.count) passages…")
        let model = modelName
        task = Task { [weak self] in
            do {
                let result = try await DeepAnswer.run(question: question, passages: passages, mode: mode) { text in
                    await MainActor.run { self?.stage = text }
                }
                var url: URL?
                var noteText = String(localized: "Étapes : \(result.steps.joined(separator: ", ")).")
                if DeepConfig.writesReport(mode) {
                    do { url = try DeepAnswer.writeReport(result, question: question, passages: passages, model: model) }
                    catch { noteText += " " + String(localized: "Rapport non écrit (\(error.localizedDescription)).") }
                }
                await MainActor.run {
                    guard let self, !Task.isCancelled else { return }
                    self.deep = result
                    self.segments = Self.segments(fromNumbered: result.display, count: passages.count)
                    self.reportURL = url
                    self.note = noteText
                    self.stage = nil
                    self.state = .done
                }
            } catch is CancellationError {
            } catch {
                await MainActor.run {
                    guard let self, !Task.isCancelled else { return }
                    self.stage = nil
                    self.fail(error.localizedDescription)
                }
            }
        }
    }

    /// Une question sur une capture d'écran, toujours par une API en ligne : Claude, ou Gemini à défaut.
    func askImage(_ question: String, image: CGImage) {
        begin(question, passages: [])
        self.image = image
        local = false
        gemini = false
        guard let provider = ClaudeConfig.visionProvider else {
            state = .failed(String(localized: "Aucune clé API pour la capture : ajoutez-la dans Réglages › IA › Capture d'écran."))
            return
        }
        guard let encoded = Self.encode(image) else { state = .failed(String(localized: "La capture n'a pas pu être préparée.")); return }
        let request: URLRequest
        switch provider {
        case .claude:
            providerTitle = "Claude"
            modelName = ClaudeConfig.name(ClaudeConfig.model)
            guard let key = KeyVault.read(.claude) else { state = .failed(String(localized: "Clé Claude illisible dans le trousseau.")); return }
            request = Self.visionRequest(question: question, image: encoded, key: key)
        case .gemini:
            gemini = true
            providerTitle = "Gemini"
            modelName = ClaudeConfig.geminiModel
            guard let key = KeyVault.read(.google) else { state = .failed(String(localized: "Clé Google AI Studio illisible dans le trousseau.")); return }
            request = Self.geminiVisionRequest(question: question, image: encoded, key: key)
        }
        task = Task { [weak self] in await self?.stream(request) }
    }

    /// Image prête à l'envoi : côté long ramené à 1568 points au plus (au-delà, l'API la réduit de toute
    /// façon), PNG pour garder le texte net, JPEG si le PNG dépasse 3,5 Mo.
    static func encode(_ image: CGImage) -> (data: String, mediaType: String)? {
        let longest = CGFloat(max(image.width, image.height))
        let scale = min(1, 1568 / longest)
        var source = image
        if scale < 1 {
            let w = Int(CGFloat(image.width) * scale), h = Int(CGFloat(image.height) * scale)
            guard let context = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                          space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
            context.interpolationQuality = .high
            context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            guard let resized = context.makeImage() else { return nil }
            source = resized
        }
        let rep = NSBitmapImageRep(cgImage: source)
        if let png = rep.representation(using: .png, properties: [:]), png.count < 3_500_000 {
            return (png.base64EncodedString(), "image/png")
        }
        guard let jpeg = rep.representation(using: .jpeg, properties: [.compressionFactor: 0.85]) else { return nil }
        return (jpeg.base64EncodedString(), "image/jpeg")
    }

    private static let visionInstructions = """
    Tu aides quelqu'un qui travaille sur son Mac : il te montre une capture d'écran (code, erreur, schéma, \
    diapositive, page web…) et te pose une question dessus. Réponds en français, directement et brièvement : \
    l'essentiel en quelques phrases, puis, si cela aide, un court exemple de code dans un bloc ```. Pas de titres. \
    Si on te demande le texte de la capture, retranscris-le fidèlement. Si un détail est illisible, dis-le \
    plutôt que de l'inventer.
    """.inAppLanguage

    static func visionRequest(question: String, image: (data: String, mediaType: String), key: String) -> URLRequest {
        let body: [String: Any] = [
            "model": ClaudeConfig.model,
            "max_tokens": 8000,
            "stream": true,
            "fallbacks": "default",
            "output_config": ["effort": "low"],
            "system": visionInstructions,
            "messages": [["role": "user", "content": [
                ["type": "image", "source": ["type": "base64", "media_type": image.mediaType, "data": image.data]],
                ["type": "text", "text": question],
            ]]],
        ]
        var request = URLRequest(url: URL(string: "https://api.anthropic.com/v1/messages")!)
        request.httpMethod = "POST"
        request.timeoutInterval = 120
        request.setValue(key, forHTTPHeaderField: "x-api-key")
        request.setValue("2026-10-21", forHTTPHeaderField: "anthropic-version")
        request.setValue("server-side-fallback-2026-07-01", forHTTPHeaderField: "anthropic-beta")
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        request.httpBody = try? JSONSerialization.data(withJSONObject: body)
        return request
    }

    static func geminiVisionRequest(question: String, image: (data: String, mediaType: String), key: String) -> URLRequest {
        let body: [String: Any] = [
            "system_instruction": ["parts": [["text": visionInstructions]]],
            "contents": [["role": "user", "parts": [
                ["inline_data": ["mime_type": image.mediaType, "data": image.data]],
                ["text": question],
            ]]],
            "generationConfig": ["maxOutputTokens": 8000],
        ]
        let model = ClaudeConfig.geminiModel
        var request = URLRequest(url: URL(string:
            "https://generativelanguage.googleapis.com/v1beta/models/\(model):streamGenerateContent?alt=sse")!)
        request.httpMethod = "POST"
        request.timeoutInterval = 120
        request.setValue(key, forHTTPHeaderField: "x-goog-api-key")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try? JSONSerialization.data(withJSONObject: body)
        return request
    }

    /// Remet à zéro pour une nouvelle question, sans rien envoyer.
    func begin(_ question: String, passages: [PassageHit]) {
        cancel()
        image = nil
        self.question = question
        self.passages = passages
        local = ClaudeConfig.provider == .local
        gemini = ClaudeConfig.provider == .gemini
        raw = ""
        stage = nil
        mode = .simple
        reportURL = nil
        deep = nil
        providerTitle = ClaudeConfig.providerTitle
        modelName = local ? LocalServer.chatModel : gemini ? ClaudeConfig.geminiModel : ClaudeConfig.name(ClaudeConfig.model)
        state = .waiting
    }

    func cancel() {
        task?.cancel()
        task = nil
        state = .idle
        segments = []
        blocks = [:]
        note = nil
    }

    // MARK: Requête

    private static let instructions = """
    Tu aides quelqu'un qui code à retrouver une notion dans ses propres documents (cours, documentation, notes). \
    Tu reçois sa question et les passages que sa recherche a trouvés. Réponds en français, directement et brièvement : \
    l'essentiel en quelques phrases, puis, si cela aide, un court exemple de code dans un bloc ```. Pas de titres. \
    Appuie-toi uniquement sur les passages fournis. S'ils ne permettent pas de répondre, dis-le en une phrase \
    et propose un mot à chercher à la place, plutôt que de compléter avec tes connaissances. \
    S'ils ne répondent qu'en partie, réponds à cette partie et dis clairement ce qui manque. \
    Si deux passages se contredisent, signale-le et indique d'où vient chaque version. \
    Les premiers passages sont les plus pertinents ; certains sont précédés ou suivis d'un extrait de leurs voisins, \
    marqué par « … », pour le contexte.
    """.inAppLanguage

    /// Les trois meilleurs passages, reclassés ou non, partent avec leurs voisins.
    static let passagesWithNeighbors = 3
    static func text(of hit: PassageHit, rank: Int) -> String {
        LibraryStore.shared.answerText(of: hit, neighbors: rank < passagesWithNeighbors)
    }

    static func request(question: String, passages: [PassageHit], key: String) -> URLRequest {
        var content: [[String: Any]] = passages.enumerated().map { rank, hit in
            let page = hit.page > 0 ? ", p. \(hit.page)" : ""
            return [
                "type": "search_result",
                "source": "touchpresent://passage/\(hit.id)",
                "title": "\(hit.title) (\(hit.fileName)\(page))",
                "content": [["type": "text", "text": text(of: hit, rank: rank)]],
                "citations": ["enabled": true],
            ]
        }
        content.append(["type": "text", "text": question])
        let body: [String: Any] = [
            "model": ClaudeConfig.model,
            "max_tokens": 8000,
            "stream": true,
            "fallbacks": "default",
            "output_config": ["effort": "low"],
            "system": instructions,
            "messages": [["role": "user", "content": content]],
        ]
        var request = URLRequest(url: URL(string: "https://api.anthropic.com/v1/messages")!)
        request.httpMethod = "POST"
        request.timeoutInterval = 120
        request.setValue(key, forHTTPHeaderField: "x-api-key")
        request.setValue("2026-10-21", forHTTPHeaderField: "anthropic-version")
        request.setValue("server-side-fallback-2026-07-01", forHTTPHeaderField: "anthropic-beta")
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        request.httpBody = try? JSONSerialization.data(withJSONObject: body)
        return request
    }

    // MARK: Flux

    /// Pour un modèle local : passages numérotés dans le message, sources rendues sous la forme [n].
    private static let localInstructions = instructions + """
     Après chaque phrase qui s'appuie sur un passage, indique son numéro entre crochets, par exemple [2].     N'utilise que les numéros des passages fournis.
    """

    /// Passages numérotés [1], [2]… pour les modèles qui citent leurs sources par numéro (local, Gemini).
    static func numbered(_ passages: [PassageHit]) -> String {
        passages.enumerated().map { i, hit in
            let page = hit.page > 0 ? ", p. \(hit.page)" : ""
            return "[\(i + 1)] \(hit.title) (\(hit.fileName)\(page))\n\(text(of: hit, rank: i))"
        }.joined(separator: "\n\n")
    }

    /// Réponse de Gemini à partir des passages numérotés, en flux (`streamGenerateContent?alt=sse`).
    static func geminiAnswerRequest(question: String, passages: [PassageHit], key: String) -> URLRequest {
        let body: [String: Any] = [
            "system_instruction": ["parts": [["text": localInstructions]]],
            "contents": [["role": "user", "parts": [["text": "Passages :\n\n\(numbered(passages))\n\nQuestion : \(question)"]]]],
            "generationConfig": ["maxOutputTokens": 8000],
        ]
        var request = URLRequest(url: URL(string:
            "https://generativelanguage.googleapis.com/v1beta/models/\(ClaudeConfig.geminiModel):streamGenerateContent?alt=sse")!)
        request.httpMethod = "POST"
        request.timeoutInterval = 120
        request.setValue(key, forHTTPHeaderField: "x-goog-api-key")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try? JSONSerialization.data(withJSONObject: body)
        return request
    }

    static func localRequest(question: String, passages: [PassageHit]) throws -> URLRequest {
        let numbered = numbered(passages)
        let model = LocalServer.chatModel
        // Qwen 3 : réponse directe, sans phase de réflexion (plus rapide sur un Mac).
        let noThink = model.lowercased().contains("qwen3") ? " /no_think" : ""
        return try LocalServer.request("/chat/completions", body: [
            "model": model,
            "stream": true,
            "messages": [
                ["role": "system", "content": localInstructions],
                ["role": "user", "content": "Passages :\n\n\(numbered)\n\nQuestion : \(question)\(noThink)"],
            ],
        ])
    }

    private func stream(_ request: URLRequest) async {
        let local = self.local, gemini = self.gemini
        do {
            let (bytes, response) = try await URLSession.shared.bytes(for: request)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            if status != 200 {
                var raw = ""
                for try await line in bytes.lines { raw += line }
                let message = gemini ? GeminiClient.Failure.http(status, Self.geminiDetail(raw)).localizedDescription
                    : local ? LocalServer.Failure.http(status, LocalServer.detail(Data(raw.utf8))).localizedDescription
                    : Self.errorMessage(status: status, body: raw)
                await MainActor.run { self.fail(message) }
                return
            }
            for try await line in bytes.lines {
                if Task.isCancelled { return }
                await MainActor.run { self.receive(line) }
            }
            await MainActor.run {
                if self.state == .waiting || self.state == .streaming { self.state = .done }
            }
        } catch {
            if Task.isCancelled || (error as? URLError)?.code == .cancelled { return }
            if local {
                let message = LocalServer.Failure.unreachable(LocalServer.baseURL).localizedDescription
                await MainActor.run { self.fail(message) }
                return
            }
            let message = (error as? URLError)?.code == .notConnectedToInternet
                ? String(localized: "Pas de connexion à Internet. La recherche par mots reste disponible.")
                : String(localized: "La réponse n'a pas pu arriver (\(error.localizedDescription)).")
            await MainActor.run { self.fail(message) }
        }
    }

    private func fail(_ message: String) {
        state = .failed(message)
    }

    /// Une ligne du flux SSE : seules les lignes « data: » portent un évènement.
    func receive(_ line: String) {
        if local { receiveLocal(line); return }
        if gemini { receiveGemini(line); return }
        guard line.hasPrefix("data:"),
              let data = line.dropFirst(5).trimmingCharacters(in: .whitespaces).data(using: .utf8),
              let event = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return }
        handle(event)
    }

    /// Flux de Gemini (`streamGenerateContent?alt=sse`) : chaque évènement porte un morceau de texte.
    private func receiveGemini(_ line: String) {
        guard state != .idle, line.hasPrefix("data:"),
              let event = try? JSONSerialization.jsonObject(with: Data(line.dropFirst(5).trimmingCharacters(in: .whitespaces).utf8))
                as? [String: Any] else { return }
        if let error = event["error"] as? [String: Any] {
            let detail = error["message"] as? String ?? String(localized: "erreur")
            fail(String(localized: "Gemini : \(detail)."))
            return
        }
        guard let candidate = (event["candidates"] as? [[String: Any]])?.first else { return }
        let parts = (candidate["content"] as? [String: Any])?["parts"] as? [[String: Any]] ?? []
        let text = parts.filter { $0["thought"] as? Bool != true }.compactMap { $0["text"] as? String }.joined()
        if !text.isEmpty {
            raw += text
            // Réponse sur des passages : les numéros [n] deviennent des sources ; sur une capture, texte brut.
            segments = passages.isEmpty
                ? [Segment(text: raw.replacingOccurrences(of: "^\\s+", with: "", options: .regularExpression))]
                : Self.segments(fromNumbered: raw, count: passages.count)
            state = .streaming
        }
        switch candidate["finishReason"] as? String {
        case "MAX_TOKENS": note = String(localized: "Réponse coupée : elle dépassait la longueur prévue.")
        case "SAFETY", "PROHIBITED_CONTENT", "BLOCKLIST": note = String(localized: "Gemini a refusé de répondre sur cette capture.")
        default: break
        }
    }

    static func geminiDetail(_ body: String) -> String {
        let json = try? JSONSerialization.jsonObject(with: Data(body.utf8)) as? [String: Any]
        return (json?["error"] as? [String: Any])?["message"] as? String ?? ""
    }

    /// Flux d'un serveur compatible OpenAI : morceaux de texte, puis « [DONE] ».
    private func receiveLocal(_ line: String) {
        guard state != .idle, line.hasPrefix("data:") else { return }
        let payload = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
        if payload == "[DONE]" { state = .done; return }
        guard let event = try? JSONSerialization.jsonObject(with: Data(payload.utf8)) as? [String: Any] else { return }
        if let error = event["error"] as? [String: Any] {
            let detail = error["message"] as? String ?? String(localized: "erreur")
            fail(String(localized: "Serveur local : \(detail)."))
            return
        }
        guard let choice = (event["choices"] as? [[String: Any]])?.first else { return }
        if let text = (choice["delta"] as? [String: Any])?["content"] as? String, !text.isEmpty {
            raw += text
            segments = Self.segments(fromNumbered: raw, count: passages.count)
            if !segments.isEmpty { state = .streaming }
        }
        if choice["finish_reason"] as? String == "length" { note = String(localized: "Réponse coupée : elle dépassait la longueur prévue.") }
    }

    /// Texte où les sources sont notées [2] ou [1, 3] → morceaux de texte et leurs sources.
    /// La réflexion éventuelle (<think>…</think>) n'est pas affichée.
    static func segments(fromNumbered raw: String, count: Int) -> [Segment] {
        var text = raw.replacingOccurrences(of: "(?s)<think>.*?</think>", with: "", options: .regularExpression)
        if let open = text.range(of: "<think>") { text = String(text[..<open.lowerBound]) }
        text = text.replacingOccurrences(of: "^\\s+", with: "", options: .regularExpression)
        guard let regex = try? NSRegularExpression(pattern: "\\s?\\[(\\d+(?:\\s*[,;]\\s*\\d+)*)\\]") else { return [Segment(text: text)] }
        let ns = text as NSString
        var result: [Segment] = []
        var cursor = 0
        for match in regex.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            let before = ns.substring(with: NSRange(location: cursor, length: match.range.location - cursor))
            let numbers = ns.substring(with: match.range(at: 1))
                .components(separatedBy: CharacterSet(charactersIn: ",; ")).compactMap { Int($0) }
                .map { $0 - 1 }.filter { (0..<count).contains($0) }
            var unique: [Int] = []
            for n in numbers where !unique.contains(n) { unique.append(n) }
            result.append(Segment(text: before, sources: unique))
            cursor = match.range.location + match.range.length
        }
        if cursor < ns.length { result.append(Segment(text: ns.substring(from: cursor))) }
        return result
    }

    /// Un évènement du flux : début de bloc, morceau de texte, citation, fin.
    func handle(_ event: [String: Any]) {
        guard state != .idle else { return }
        switch event["type"] as? String {
        case "message_start":
            if let model = (event["message"] as? [String: Any])?["model"] as? String {
                modelName = ClaudeConfig.name(model)
            }
        case "content_block_start":
            guard let index = event["index"] as? Int, let block = event["content_block"] as? [String: Any] else { return }
            switch block["type"] as? String {
            case "text":
                segments.append(Segment(text: block["text"] as? String ?? ""))
                blocks[index] = segments.count - 1
                state = .streaming
            case "fallback":
                if let to = (block["to"] as? [String: Any])?["model"] as? String {
                    modelName = ClaudeConfig.name(to)
                    note = String(localized: "Réponse reprise par \(ClaudeConfig.name(to)).")
                }
            default:
                break
            }
        case "content_block_delta":
            guard let index = event["index"] as? Int, let segment = blocks[index],
                  let delta = event["delta"] as? [String: Any] else { return }
            switch delta["type"] as? String {
            case "text_delta":
                segments[segment].text += delta["text"] as? String ?? ""
            case "citations_delta":
                if let source = (delta["citation"] as? [String: Any])?["search_result_index"] as? Int,
                   passages.indices.contains(source), !segments[segment].sources.contains(source) {
                    segments[segment].sources.append(source)
                }
            default:
                break
            }
        case "message_delta":
            let delta = event["delta"] as? [String: Any]
            switch delta?["stop_reason"] as? String {
            case "refusal":
                let details = delta?["stop_details"] as? [String: Any]
                let why = details?["explanation"] as? String
                fail(String(localized: "Claude n'a pas répondu à cette question.") + (why.map { " \($0)" } ?? ""))
            case "max_tokens":
                note = String(localized: "Réponse coupée : elle dépassait la longueur prévue.")
            default:
                break
            }
        case "message_stop":
            if state == .waiting || state == .streaming { state = .done }
        case "error":
            let message = (event["error"] as? [String: Any])?["message"] as? String
            fail(message.map { String(localized: "Claude a renvoyé une erreur : \($0)") } ?? String(localized: "Claude a renvoyé une erreur."))
        default:
            break
        }
    }

    static func errorMessage(status: Int, body: String) -> String {
        let detail = (try? JSONSerialization.jsonObject(with: Data(body.utf8)) as? [String: Any])
            .flatMap { $0["error"] as? [String: Any] }?["message"] as? String ?? ""
        if detail.lowercased().contains("credit balance") {
            return String(localized: "Plus de crédit API sur ce compte : ajoutez-en dans la Console Claude.")
        }
        switch status {
        case 401: return String(localized: "Clé API refusée : vérifiez-la dans Réglages › IA.")
        case 403: return String(localized: "Cette clé n'a pas accès à ce modèle. Choisissez-en un autre dans les réglages.")
        case 429: return String(localized: "Trop de demandes d'un coup : réessayez dans un instant.")
        case 500, 502, 503, 529: return String(localized: "Claude est surchargé pour le moment : réessayez dans un instant.")
        default: return detail.isEmpty ? String(localized: "Erreur \(status) de l'API Claude.") : String(localized: "Erreur de l'API Claude : \(detail)")
        }
    }
}

// MARK: - Affichage

struct ClaudeAnswerView: View {
    @ObservedObject var answer: ClaudeAnswer
    let open: (Int) -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                header
                if let image = answer.image {
                    Image(decorative: image, scale: 2).resizable().interpolation(.high).aspectRatio(contentMode: .fit)
                        .frame(maxHeight: 110, alignment: .leading)
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.white.opacity(0.12)))
                }
                switch answer.state {
                case .failed(let message):
                    if !answer.segments.isEmpty { content }
                    Label(message, systemImage: "exclamationmark.triangle.fill")
                        .font(.system(size: 12.5)).foregroundStyle(.orange)
                case .waiting:
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text(answer.image != nil ? String(localized: "\(answer.providerTitle) regarde la capture…")
                             : answer.stage ?? String(localized: "\(answer.providerTitle) lit les \(answer.passages.count) passages trouvés…"))
                            .font(.system(size: 12.5)).foregroundStyle(.secondary)
                    }
                default:
                    content
                }
                if let note = answer.note {
                    Text(note).font(.system(size: 11)).foregroundStyle(.secondary)
                }
                if let report = answer.reportURL {
                    HStack(spacing: 8) {
                        Button { NSWorkspace.shared.open(report) } label: {
                            Label("Ouvrir le rapport", systemImage: "doc.richtext")
                        }
                        Button { NSWorkspace.shared.activateFileViewerSelecting([report]) } label: {
                            Label("Afficher", systemImage: "folder")
                        }
                    }
                    .buttonStyle(NacreButtonStyle(prominent: false)).font(.system(size: 12))
                }
                if !answer.cited.isEmpty { sources }
            }
            .padding(.horizontal, 20).padding(.vertical, 16)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .environment(\.openURL, OpenURLAction { url in
            guard url.scheme == "tpsource", let n = Int(url.host ?? "") else { return .systemAction }
            open(n - 1)
            return .handled
        })
    }

    private var header: some View {
        HStack(spacing: 8) {
            Image(systemName: "sparkles").font(.system(size: 12, weight: .semibold)).foregroundStyle(.white)
                .frame(width: 24, height: 24).background(Circle().fill(Color.orange.opacity(0.55)))
            Text(answer.providerTitle).font(.system(size: 13, weight: .semibold))
            Text(answer.modelName).font(.system(size: 11.5)).foregroundStyle(.secondary)
            if answer.state == .streaming { ProgressView().controlSize(.mini) }
            Spacer()
            Text("« \(answer.question) »").font(.system(size: 11.5)).foregroundStyle(.secondary).lineLimit(1)
        }
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(Array(ClaudeRender.blocks(answer).enumerated()), id: \.offset) { _, block in
                switch block {
                case .prose(let text):
                    Text(text).font(.system(size: 13.5)).lineSpacing(3).textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                case .code(let code):
                    Text(code).font(.system(size: 12, design: .monospaced)).textSelection(.enabled)
                        .padding(12).frame(maxWidth: .infinity, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.black.opacity(0.35)))
                        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.white.opacity(0.08)))
                }
            }
        }
    }

    private var sources: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("SOURCES").font(.system(size: 10.5, weight: .semibold)).tracking(0.6).foregroundStyle(.secondary)
            ForEach(Array(answer.cited.enumerated()), id: \.element) { number, index in
                let hit = answer.passages[index]
                Button { open(number) } label: {
                    HStack(spacing: 10) {
                        Text("\(number + 1)").font(.system(size: 11, weight: .bold, design: .rounded))
                            .frame(width: 20, height: 20).background(Circle().fill(Nacre.cyan.opacity(0.35)))
                        VStack(alignment: .leading, spacing: 1) {
                            Text(hit.title).font(.system(size: 12.5, weight: .semibold)).lineLimit(1)
                            Text([hit.fileName, hit.page > 0 ? "p. \(hit.page)" : nil].compactMap { $0 }.joined(separator: " · "))
                                .font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                        }
                        Spacer(minLength: 0)
                        if number < 9 { KeyCap(text: "⌘\(number + 1)") }
                    }
                    .padding(.horizontal, 8).padding(.vertical, 6)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .nacreHover(RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
            let others = answer.passages.count - answer.cited.count
            if others > 0, answer.state == .done {
                Text(others > 1 ? String(localized: "\(others) autres passages lus sans être cités.")
                     : String(localized: "\(others) autre passage lu sans être cité."))
                    .font(.system(size: 11)).foregroundStyle(.secondary).padding(.leading, 8)
            }
        }
    }
}

/// Mise en forme de la réponse : texte (Markdown en ligne) et blocs de code,
/// avec un numéro cliquable après chaque passage cité.
enum ClaudeRender {
    enum Block { case prose(AttributedString), code(String) }

    private static let open: Character = "\u{E000}", close: Character = "\u{E001}"

    static func blocks(_ answer: ClaudeAnswer) -> [Block] {
        let numbers = Dictionary(uniqueKeysWithValues: answer.cited.enumerated().map { ($1, $0 + 1) })
        var raw = ""
        for segment in answer.segments {
            raw += segment.text
            for source in segment.sources { if let n = numbers[source] { raw += "\(open)\(n)\(close)" } }
        }
        var result: [Block] = []
        for (i, part) in raw.components(separatedBy: "```").enumerated() {
            if i % 2 == 1 {
                // Bloc de code : la première ligne peut nommer le langage.
                var lines = part.components(separatedBy: "\n")
                if let first = lines.first, !first.contains(" "), lines.count > 1 { lines.removeFirst() }
                let code = lines.joined(separator: "\n").trimmingCharacters(in: .newlines)
                    .replacingOccurrences(of: "\u{E000}[0-9]+\u{E001}", with: "", options: .regularExpression)
                if !code.isEmpty { result.append(.code(code)) }
            } else {
                let text = part.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !text.isEmpty else { continue }
                // Numéros seuls après un bloc de code : les rattacher au texte qui précède.
                let onlyMarkers = text.replacingOccurrences(of: "\u{E000}[0-9]+\u{E001}", with: "", options: .regularExpression)
                    .trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                if onlyMarkers, let last = result.lastIndex(where: { if case .prose = $0 { return true } else { return false } }),
                   case .prose(let previous) = result[last] {
                    result[last] = .prose(previous + prose(text))
                } else {
                    result.append(.prose(prose(text)))
                }
            }
        }
        return result
    }

    private static func prose(_ text: String) -> AttributedString {
        var result = AttributedString()
        var buffer = ""
        var marker: String?
        func flush() {
            guard !buffer.isEmpty else { return }
            let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
            result += (try? AttributedString(markdown: buffer, options: options)) ?? AttributedString(buffer)
            buffer = ""
        }
        for ch in text {
            if ch == open { flush(); marker = "" }
            else if ch == close, let n = marker {
                var chip = AttributedString(" \(n)")
                chip.font = .system(size: 10, weight: .bold, design: .rounded)
                chip.foregroundColor = Nacre.cyan
                chip.baselineOffset = 5
                chip.link = URL(string: "tpsource://\(n)")
                result += chip
                marker = nil
            } else if marker != nil { marker!.append(ch) }
            else { buffer.append(ch) }
        }
        flush()
        return result
    }
}

// MARK: - IA en ligne, sans flux

/// Une demande ponctuelle à l'IA en ligne choisie pour la capture et le prompteur :
/// Claude d'abord, Gemini (Google AI Studio) à défaut, ou celle fixée dans Réglages › IA.
enum OnlineAI {
    struct Failure: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    /// Remplace l'appel réseau dans les essais hors ligne : (consigne, message) → texte.
    static var override: ((String, String) async throws -> String)?
    /// Une IA en ligne est prête à répondre (clé Claude ou Gemini).
    static var available: Bool { override != nil || ClaudeConfig.visionProvider != nil }

    static var title: String? {
        switch ClaudeConfig.visionProvider {
        case .claude: return "Claude"
        case .gemini: return "Gemini"
        case nil: return nil
        }
    }

    static func complete(system: String, prompt: String, maxTokens: Int = 4000,
                         using chosen: ClaudeConfig.VisionProvider? = nil) async throws -> String {
        if let override { return try await override(system, prompt) }
        guard let provider = chosen ?? ClaudeConfig.visionProvider else {
            throw Failure(message: String(localized: "Aucune clé API : ajoutez une clé Claude ou Gemini dans Réglages › IA."))
        }
        let request = provider == .claude ? try claudeRequest(system: system, prompt: prompt, maxTokens: maxTokens)
            : try geminiRequest(system: system, prompt: prompt, maxTokens: maxTokens)
        let data: Data, response: URLResponse
        do { (data, response) = try await URLSession.shared.data(for: request) } catch {
            throw Failure(message: (error as? URLError)?.code == .notConnectedToInternet
                          ? String(localized: "Pas de connexion à Internet.") : String(localized: "L'IA n'a pas répondu (\(error.localizedDescription))."))
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        let body = String(decoding: data, as: UTF8.self)
        guard status == 200 else {
            throw Failure(message: provider == .claude ? ClaudeAnswer.errorMessage(status: status, body: body)
                          : GeminiClient.Failure.http(status, ClaudeAnswer.geminiDetail(body)).localizedDescription)
        }
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        let text: String
        if provider == .claude {
            if json["stop_reason"] as? String == "refusal" { throw Failure(message: String(localized: "Claude a refusé de répondre à cette demande.")) }
            text = (json["content"] as? [[String: Any]] ?? []).filter { $0["type"] as? String == "text" }
                .compactMap { $0["text"] as? String }.joined()
        } else {
            let candidate = (json["candidates"] as? [[String: Any]])?.first
            let parts = (candidate?["content"] as? [String: Any])?["parts"] as? [[String: Any]] ?? []
            text = parts.filter { $0["thought"] as? Bool != true }.compactMap { $0["text"] as? String }.joined()
        }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw Failure(message: String(localized: "L'IA a renvoyé une réponse vide.")) }
        return trimmed
    }

    private static func claudeRequest(system: String, prompt: String, maxTokens: Int) throws -> URLRequest {
        guard let key = KeyVault.read(.claude) else { throw Failure(message: String(localized: "Clé Claude illisible dans le trousseau.")) }
        let body: [String: Any] = [
            "model": ClaudeConfig.model,
            "max_tokens": maxTokens,
            "fallbacks": "default",
            "output_config": ["effort": "low"],
            "system": system,
            "messages": [["role": "user", "content": prompt]],
        ]
        var request = URLRequest(url: URL(string: "https://api.anthropic.com/v1/messages")!)
        request.httpMethod = "POST"
        request.timeoutInterval = 180
        request.setValue(key, forHTTPHeaderField: "x-api-key")
        request.setValue("2026-10-21", forHTTPHeaderField: "anthropic-version")
        request.setValue("server-side-fallback-2026-07-01", forHTTPHeaderField: "anthropic-beta")
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        return request
    }

    private static func geminiRequest(system: String, prompt: String, maxTokens: Int) throws -> URLRequest {
        guard let key = KeyVault.read(.google) else { throw Failure(message: String(localized: "Clé Google AI Studio illisible dans le trousseau.")) }
        let body: [String: Any] = [
            "system_instruction": ["parts": [["text": system]]],
            "contents": [["role": "user", "parts": [["text": prompt]]]],
            "generationConfig": ["maxOutputTokens": maxTokens],
        ]
        var request = URLRequest(url: URL(string:
            "https://generativelanguage.googleapis.com/v1beta/models/\(ClaudeConfig.geminiModel):generateContent")!)
        request.httpMethod = "POST"
        request.timeoutInterval = 180
        request.setValue(key, forHTTPHeaderField: "x-goog-api-key")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        return request
    }
}
