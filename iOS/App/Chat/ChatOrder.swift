import Foundation

/// Ce qui part à Claude pour un message d'une discussion.
struct ChatOrder: Sendable {
    /// La discussion, le nouveau message à la fin.
    var parts: [ChatPart]
    /// Extraits des documents, pour ce message.
    var passages: [ClaudeClient.Passage] = []
    var web = false
    /// Claude prend le temps de réfléchir.
    var deep = false
    var instructions = ""

    /// Recherches permises pour une réponse, comme sur le Mac.
    static let searches = 3

    var system: String {
        var text = ChatPrompt.base(app: "une app iPhone", web: web)
        if !passages.isEmpty { text += ChatPrompt.passagesRule }
        text = (text + ChatPrompt.drawingRule).inAppLanguage + " L'écran est étroit : un schéma va de haut en bas (flowchart TD), un tableau a peu de colonnes."
        text += "\n\nNous sommes le \(ChatPrompt.today)."
        if !instructions.isEmpty { text += "\n\nConsignes de la personne, valables dans toutes ses discussions :\n" + instructions }
        return text
    }
}

extension ClaudeClient {
    func chat(_ order: ChatOrder) -> AsyncThrowingStream<ClaudeDraft, any Error> { stream { try request(order) } }

    func request(_ order: ChatOrder) throws -> URLRequest {
        let messages: [[String: Any]] = order.parts.enumerated().map { place, part in
            var content: [[String: Any]] = []
            if place == order.parts.count - 1 {
                content = order.passages.enumerated().map { rank, passage in
                    ["type": "search_result", "source": "touchpresent://passage/\(rank)", "title": passage.title,
                     "content": [["type": "text", "text": passage.text]], "citations": ["enabled": true]]
                }
            }
            for image in part.images {
                content.append(["type": "image", "source": ["type": "base64", "media_type": image.mediaType, "data": image.data]])
            }
            content.append(["type": "text", "text": part.text.isEmpty ? "Regarde l'image jointe." : part.text])
            return ["role": part.user ? "user" : "assistant", "content": content]
        }
        var body: [String: Any] = ["model": model, "max_tokens": order.deep ? 32_000 : 16_000, "stream": true,
                                   "output_config": ["effort": order.deep ? "high" : "low"], "system": order.system, "messages": messages]
        // La suite d'une discussion relit le cache au lieu de repayer tout l'historique.
        if order.parts.count > 1 || order.parts.contains(where: { !$0.images.isEmpty }) { body["cache_control"] = ["type": "ephemeral"] }
        if order.web { body["tools"] = [["type": "web_search_20250305", "name": "web_search", "max_uses": ChatOrder.searches]] }
        return try post(body, timeout: 300)
    }

    /// Un titre court, demandé au modèle le moins cher. nil : rien d'utilisable.
    func title(question: String, answer: String) async -> String? {
        let cheap = ClaudeClient(key: key, model: ClaudeWire.models.first { $0.id.contains("haiku") }?.id ?? model, server: server, session: session)
        return (try? await cheap.complete(system: ChatPrompt.titleRule, prompt: ChatPrompt.titleQuestion(question, answer))).flatMap(ChatPrompt.cleanTitle)
    }
}
