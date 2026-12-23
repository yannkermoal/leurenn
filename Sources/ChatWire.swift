import AppKit
import Foundation

// Discussions avec l'IA : qui répond, et ce qui part à chaque message.

enum ChatConfig {
    /// La fenêtre de discussion, son raccourci, son bouton dans le dock (activée par défaut ; rien ne part sans message).
    static var enabled: Bool { UserDefaults.standard.object(forKey: "chatEnabled") as? Bool ?? true }
    /// Ce que l'IA doit savoir dans toutes les discussions (« Je suis architecte, réponds court »).
    static var instructions: String {
        (UserDefaults.standard.string(forKey: "chatInstructions") ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// Le modèle qui répond dans une discussion.
struct ChatEngine: Identifiable, Equatable {
    enum Maker { case claude, gemini, local }

    /// « claude-sonnet-5-6 », « gemini » ou « local » : c'est ce que la discussion retient.
    let id: String

    var maker: Maker { id == "gemini" ? .gemini : id == "local" ? .local : .claude }
    var name: String {
        switch maker {
        case .claude: return ClaudeConfig.name(id)
        case .gemini: return "Gemini"
        case .local: return LocalServer.chatModel
        }
    }
    var makerTitle: String {
        switch maker {
        case .claude: return "Claude"
        case .gemini: return "Gemini"
        case .local: return String(localized: "Modèle local")
        }
    }
    var note: String {
        switch maker {
        case .claude: return ClaudeConfig.models.first { $0.id == id }?.note ?? ""
        case .gemini: return "Google AI Studio"
        case .local: return String(localized: "rien ne sort de votre réseau")
        }
    }

    static var all: [ChatEngine] {
        var list: [ChatEngine] = []
        if KeyVault.has(.claude) { list += ClaudeConfig.models.map { ChatEngine(id: $0.id) } }
        if KeyVault.has(.google) { list.append(ChatEngine(id: "gemini")) }
        // Le serveur local a une adresse par défaut : on ne le propose que s'il a été choisi ou réglé.
        if ClaudeConfig.provider == .local || UserDefaults.standard.object(forKey: "localChatModel") != nil { list.append(ChatEngine(id: "local")) }
        return list
    }

    static let lastKey = "chatEngine"
    /// Celui de la dernière discussion, sinon celui des réponses du lanceur ; nil : aucune IA réglée.
    static var preferred: ChatEngine? {
        let usual: String
        switch ClaudeConfig.provider {
        case .claude: usual = ClaudeConfig.model
        case .gemini: usual = "gemini"
        case .local: usual = "local"
        }
        return available(UserDefaults.standard.string(forKey: lastKey)) ?? available(usual) ?? all.first
    }

    /// Le modèle demandé s'il est encore utilisable (un modèle Claude retiré laisse place à l'actuel de sa famille).
    static func available(_ id: String?) -> ChatEngine? {
        guard let id else { return nil }
        let current = id.hasPrefix("claude-") ? ClaudeConfig.offered(id) : id
        return all.first { $0.id == current }
    }
}

enum ChatWire {
    /// Un message prêt à partir.
    struct Part {
        var user: Bool
        var text: String
        var images: [(name: String, data: String, mediaType: String)] = []
    }

    /// Bornes de ce qui repart à chaque message : au-delà, les plus anciens restent dans l'historique sans être renvoyés.
    static func textLimit(_ maker: ChatEngine.Maker) -> Int { maker == .local ? 24_000 : 160_000 }
    static let imageBytes = 14_000_000
    static let imageCount = 20

    /// Les messages d'une discussion, du plus ancien au plus récent, dans la limite de ce qui se renvoie. Lit les pièces jointes.
    static func parts(_ messages: [ChatMessage], folder: URL, maker: ChatEngine.Maker) -> [Part] {
        var out: [Part] = [], letters = 0, bytes = 0, count = 0
        for message in messages.reversed() {
            var part = Part(user: message.role == .user, text: message.role == .user ? message.text : ClaudeRender.unmarked(message.text))
            var before = ""
            for item in message.attachments {
                let file = folder.appendingPathComponent(item.file)
                switch item.kind {
                case .document:
                    let text = (try? String(contentsOf: file, encoding: .utf8)) ?? ""
                    before += "Document joint « \(item.name) » :\n\"\"\"\n\(text)\n\"\"\"\n\n"
                case .image:
                    if count < imageCount, let data = try? Data(contentsOf: file), bytes + data.count * 4 / 3 <= imageBytes {
                        count += 1
                        bytes += data.count * 4 / 3
                        part.images.append((item.name, data.base64EncodedString(), item.file.hasSuffix(".jpg") ? "image/jpeg" : "image/png"))
                    } else {
                        before += "(Image « \(item.name) » envoyée plus tôt dans la discussion, plus jointe.)\n"
                    }
                }
            }
            part.text = (before + part.text).trimmingCharacters(in: .whitespacesAndNewlines)
            letters += part.text.count
            if !out.isEmpty, letters > textLimit(maker) { break }
            // Une question restée sans réponse, puis une autre : un seul message, les modèles attendent une alternance.
            if let next = out.last, next.user == part.user {
                out[out.count - 1].text = part.text + "\n\n" + next.text
                out[out.count - 1].images = part.images + next.images
            } else {
                out.append(part)
            }
        }
        out.reverse()
        if let first = out.first, !first.user { out.removeFirst() }
        return out
    }

    // MARK: Consigne

    static func system(maker: ChatEngine.Maker, web: Bool, passages: Bool) -> String {
        var text = """
        Tu es l'assistant de discussion de Leurenn, une app Mac. Réponds dans la langue du dernier message de la \
        personne ; dans le doute, en français. Va droit au but : quelques phrases pour une question simple, une réponse \
        complète et structurée quand le sujet le demande. Mets en forme en Markdown (titres courts, listes, gras, tableaux, \
        blocs de code avec leur langage) quand cela aide à lire, pas pour une réponse courte. N'écris pas de LaTeX : note les \
        formules en texte simple. Regarde vraiment les images jointes et appuie-toi dessus ; si un détail est illisible, \
        dis-le plutôt que de l'inventer.
        """
        text += web
            ? " Tu peux chercher sur le Web : fais-le pour un fait récent, qui change souvent ou dont tu n'es pas sûr, et réponds sans chercher quand tes connaissances suffisent. N'annonce pas ta recherche."
            : " Tu n'as pas accès au Web : pour un fait récent ou dont tu n'es pas sûr, dis-le en une phrase."
        if passages {
            text += " Des passages des documents de la personne accompagnent son message : s'ils y répondent, appuie-toi d'abord sur eux et cite-les ; sinon n'en parle pas."
            if maker != .claude { text += ClaudeAnswer.numberingRule }
        }
        text = text.inAppLanguage + ClaudeAnswer.visualRule(weather: true)
        text += "\n\nNous sommes le \(today)."
        if !ChatConfig.instructions.isEmpty { text += "\n\nConsignes de la personne, valables dans toutes ses discussions :\n" + ChatConfig.instructions }
        return text
    }

    private static var today: String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "fr_FR")
        f.dateFormat = "EEEE d MMMM yyyy"
        return f.string(from: Date())
    }

    // MARK: Requêtes

    /// `parts` : la discussion, le nouveau message à la fin ; `passages` : extraits des documents pour ce message.
    /// `deep` : l'IA prend le temps de réfléchir (Claude).
    static func request(_ engine: ChatEngine, parts: [Part], passages: [PassageHit] = [], web: Bool = false, deep: Bool = false,
                        system: String? = nil, short: Bool = false) throws -> URLRequest {
        let system = system ?? Self.system(maker: engine.maker, web: web, passages: !passages.isEmpty)
        switch engine.maker {
        case .claude:
            guard let key = KeyVault.read(.claude) else { throw OnlineAI.Failure(message: String(localized: "Clé Claude illisible dans le trousseau.")) }
            return try claude(engine.id, parts, passages, web: web, deep: deep, system: system, short: short, key: key)
        case .gemini:
            guard let key = KeyVault.read(.google) else { throw OnlineAI.Failure(message: String(localized: "Clé Google AI Studio illisible dans le trousseau.")) }
            return try gemini(parts, passages, system: system, short: short, key: key)
        case .local: return try local(parts, passages, system)
        }
    }

    static func claude(_ model: String, _ parts: [Part], _ passages: [PassageHit] = [], web: Bool, deep: Bool,
                       system: String, short: Bool = false, key: String) throws -> URLRequest {
        let messages: [[String: Any]] = parts.enumerated().map { i, part in
            var content: [[String: Any]] = i == parts.count - 1 ? ClaudeAnswer.searchResults(passages) : []
            for image in part.images {
                content.append(["type": "image", "source": ["type": "base64", "media_type": image.mediaType, "data": image.data]])
            }
            content.append(["type": "text", "text": part.text.isEmpty ? "Regarde l'image jointe." : part.text])
            return ["role": part.user ? "user" : "assistant", "content": content]
        }
        var body: [String: Any] = [
            "model": model,
            "max_tokens": short ? 2000 : deep ? 32_000 : 16_000,
            "stream": true,
            "output_config": ["effort": deep ? "high" : "low"],
            "system": system,
            "messages": messages,
        ]
        // Haiku n'a pas de modèle de reprise côté serveur.
        let fallback = !model.contains("haiku")
        if fallback { body["fallbacks"] = "default" }
        // La suite d'une discussion relit le cache au lieu de repayer tout l'historique.
        if !short, parts.count > 1 || parts.contains(where: { !$0.images.isEmpty }) { body["cache_control"] = ["type": "ephemeral"] }
        if web { body["tools"] = [["type": "web_search_20250305", "name": "web_search", "max_uses": ClaudeConfig.webSearchCount]] }
        var request = URLRequest(url: URL(string: "https://api.anthropic.com/v1/messages")!)
        request.httpMethod = "POST"
        request.timeoutInterval = 300
        request.setValue(key, forHTTPHeaderField: "x-api-key")
        request.setValue("2026-10-21", forHTTPHeaderField: "anthropic-version")
        if fallback { request.setValue("server-side-fallback-2026-07-01", forHTTPHeaderField: "anthropic-beta") }
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        return request
    }

    private static func withPassages(_ text: String, _ passages: [PassageHit]) -> String {
        passages.isEmpty ? text : "Passages :\n\n\(ClaudeAnswer.numbered(passages))\n\nQuestion : \(text)"
    }

    static func gemini(_ parts: [Part], _ passages: [PassageHit] = [], system: String, short: Bool = false, key: String) throws -> URLRequest {
        let contents: [[String: Any]] = parts.enumerated().map { i, part in
            let images: [[String: Any]] = part.images.map { ["inline_data": ["mime_type": $0.mediaType, "data": $0.data]] }
            let text = i == parts.count - 1 ? withPassages(part.text, passages) : part.text
            return ["role": part.user ? "user" : "model", "parts": images + [["text": text.isEmpty ? "Regarde l'image jointe." : text]]]
        }
        let body: [String: Any] = ["system_instruction": ["parts": [["text": system]]], "contents": contents,
                                   "generationConfig": ["maxOutputTokens": short ? 2000 : 16_000]]
        var request = URLRequest(url: URL(string:
            "https://generativelanguage.googleapis.com/v1beta/models/\(ClaudeConfig.geminiModel):streamGenerateContent?alt=sse")!)
        request.httpMethod = "POST"
        request.timeoutInterval = 300
        request.setValue(key, forHTTPHeaderField: "x-goog-api-key")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        return request
    }

    private static func local(_ parts: [Part], _ passages: [PassageHit], _ system: String) throws -> URLRequest {
        let model = LocalServer.chatModel
        let noThink = model.lowercased().contains("qwen3") ? " /no_think" : ""
        let messages: [[String: Any]] = parts.enumerated().map { i, part in
            let last = i == parts.count - 1
            let text = (last ? withPassages(part.text, passages) : part.text) + (last ? noThink : "")
            guard !part.images.isEmpty else { return ["role": part.user ? "user" : "assistant", "content": text] }
            let images: [[String: Any]] = part.images.map { ["type": "image_url", "image_url": ["url": "data:\($0.mediaType);base64,\($0.data)"]] }
            return ["role": "user", "content": images + [["type": "text", "text": text]]]
        }
        return try LocalServer.request("/chat/completions", body: ["model": model, "stream": true,
                                                                   "messages": [["role": "system", "content": system]] + messages])
    }

    // MARK: Titre

    /// La demande de titre part au même fournisseur que la discussion ; chez Claude, au modèle le moins cher.
    static func titleRequest(_ engine: ChatEngine, question: String, answer: String) throws -> URLRequest {
        let model = engine.maker == .claude ? ChatEngine(id: ClaudeConfig.models.first { $0.id.contains("haiku") }?.id ?? engine.id) : engine
        let ask = "Premier message :\n\(question.prefix(1500))\n\nDébut de la réponse :\n\(ClaudeRender.unmarked(answer).prefix(800))"
        return try request(model, parts: [Part(user: true, text: ask)],
                           system: "Donne un titre de 2 à 6 mots à cette discussion, dans la langue du premier message. Réponds seulement par le titre : pas de guillemets, pas de point final, pas de Markdown.",
                           short: true)
    }

    static func cleanTitle(_ raw: String) -> String? {
        let line = raw.components(separatedBy: "\n").map { $0.trimmingCharacters(in: CharacterSet(charactersIn: " \t#*\"«»“”.`")) }.first { !$0.isEmpty }
        guard let line, line.count <= 80 else { return nil }
        return line
    }
}
