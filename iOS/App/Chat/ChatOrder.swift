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
    /// Calculs et fichiers, sur une machine d'Anthropic ; `container` : celle qui a déjà servi à cette discussion.
    var files = false
    var container: String?
    var style: ChatStyle?
    /// La réponse sera dite à voix haute.
    var spoken = false
    var instructions = ""
    var project: ChatProject?

    /// Recherches et lectures de pages permises pour une réponse.
    static let searches = 3, pages = 4

    private static let creationRule = """
         L'app ouvre tes créations en grand. Pour une page Web, un jeu, un outil interactif ou une maquette, écris un seul bloc \
        ```html : une page complète (<!DOCTYPE html>, avec un <title> court), pensée pour un écran de téléphone, sans aucune \
        ressource extérieure ni accès au réseau, sans localStorage. Pour une illustration, un bloc ```svg avec un <title>. Pour un long \
        document à garder ou à envoyer (compte rendu, courrier, article), un bloc ```markdown qui commence par son titre en « # », sans bloc de code dedans. \
        Quand on te demande de modifier une création, réécris-la en entier avec le même titre. Une réponse ordinaire reste du texte simple.
        """
    private static let filesRule = """
         Tu disposes d'une machine pour calculer et fabriquer des fichiers. Quand on te demande un fichier (Excel, Word, PowerPoint, PDF, \
        image, CSV) ou un calcul lourd, fais-le en Python, puis copie le fichier fini dans $OUTPUT_DIR : l'app le remet à la personne. \
        Donne-lui un nom clair. Ne parle ni de code, ni de dossier, ni de machine : dis en une ou deux phrases ce que contient le fichier.
        """
    private static let spokenRule = """
         Ta réponse sera lue à voix haute, dans une conversation parlée : une à trois phrases courtes et naturelles, sauf si on te demande \
        d'en dire plus. Pas de liste, de titre, de tableau, de code, d'émoji ni de Markdown. Le message a été dicté : il peut contenir des mots mal reconnus.
        """

    var system: String {
        var text = ChatPrompt.base(app: "une app iPhone", web: web)
        if web, !spoken { text += " Quand la personne donne une adresse, lis la page." }
        if !passages.isEmpty { text += ChatPrompt.passagesRule }
        if spoken { text = text.inAppLanguage + Self.spokenRule } else {
            text = (text + ChatPrompt.drawingRule).inAppLanguage + " L'écran est étroit : un schéma va de haut en bas (flowchart TD), un tableau a peu de colonnes."
            text += Self.creationRule
            if files { text += Self.filesRule }
            if let style { text += "\n\n" + style.rule }
        }
        text += "\n\nNous sommes le \(ChatPrompt.today)."
        if !instructions.isEmpty { text += "\n\nConsignes de la personne, valables dans toutes ses discussions :\n" + instructions }
        if let project, !project.instructions.isEmpty { text += "\n\nCette discussion fait partie du projet « \(project.name) ». Ses consignes :\n" + project.instructions }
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
            for paper in part.papers {
                content.append(["type": "document", "title": paper.name, "source": ["type": "base64", "media_type": "application/pdf", "data": paper.data]])
            }
            for image in part.images {
                content.append(["type": "image", "source": ["type": "base64", "media_type": image.mediaType, "data": image.data]])
            }
            content.append(["type": "text", "text": part.text.isEmpty ? (part.images.isEmpty ? "Lis le document joint." : "Regarde l'image jointe.") : part.text])
            return ["role": part.user ? "user" : "assistant", "content": content]
        }
        var body: [String: Any] = ["model": model, "max_tokens": order.deep || order.files ? 32_000 : 16_000, "stream": true,
                                   // Le résumé de la réflexion s'affiche au-dessus de la réponse ; il ne coûte rien de plus.
                                   "thinking": ["type": "adaptive", "display": "summarized"],
                                   "output_config": ["effort": order.deep ? "high" : "low"], "system": order.system, "messages": messages]
        // La suite d'une discussion relit le cache au lieu de repayer tout l'historique.
        if order.parts.count > 1 || order.parts.contains(where: { !$0.images.isEmpty || !$0.papers.isEmpty }) { body["cache_control"] = ["type": "ephemeral"] }
        var tools: [[String: Any]] = []
        if order.web {
            tools.append(["type": "web_search_20250305", "name": "web_search", "max_uses": ChatOrder.searches])
            tools.append(["type": "web_fetch_20250910", "name": "web_fetch", "max_uses": ChatOrder.pages, "max_content_tokens": 30_000])
        }
        if order.files {
            tools.append(["type": "code_execution_20250825", "name": "code_execution"])
            if let container = order.container { body["container"] = container }
        }
        if !tools.isEmpty { body["tools"] = tools }
        return try post(body, timeout: 300)
    }

    /// Un titre court, demandé au modèle le moins cher. nil : rien d'utilisable.
    func title(question: String, answer: String) async -> String? {
        let cheap = ClaudeClient(key: key, model: ClaudeWire.models.first { $0.id.contains("haiku") }?.id ?? model, server: server, session: session)
        return (try? await cheap.complete(system: ChatPrompt.titleRule, prompt: ChatPrompt.titleQuestion(question, answer))).flatMap(ChatPrompt.cleanTitle)
    }
}
