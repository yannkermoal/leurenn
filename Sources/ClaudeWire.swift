import Foundation

/// L'API Claude d'Anthropic, appelée avec la clé de l'utilisateur : modèles proposés, en-têtes, messages d'erreur.
/// Fichier commun au Mac et à l'iPhone.
enum ClaudeWire {
    struct Model: Identifiable { let id: String; let name: String; let note: String }

    static let models = [
        Model(id: "claude-sonnet-5-6", name: "Sonnet 5.6", note: String(localized: "environ 1 centime par réponse")),
        Model(id: "claude-haiku-5-5", name: "Haiku 5.5", note: String(localized: "le plus rapide, moins d'un dixième de centime")),
        Model(id: "claude-opus-5-6", name: "Opus 5.6", note: String(localized: "le plus fin, environ 2 centimes")),
    ]
    static let defaultModel = "claude-sonnet-5-6"
    /// Modèles qui ne sont plus proposés mais peuvent encore répondre (l'API repasse à un modèle précédent sur certains refus).
    private static let formerNames = ["claude-sonnet-5-5": "Sonnet 5.5", "claude-sonnet-5": "Sonnet 5",
                                      "claude-opus-5-5": "Opus 5.5", "claude-opus-5": "Opus 5", "claude-opus-4-8": "Opus 4.8"]

    static func name(_ id: String) -> String {
        models.first { id.hasPrefix($0.id) }?.name
            ?? formerNames.filter { id.hasPrefix($0.key) }.max { $0.key.count < $1.key.count }?.value ?? id
    }

    /// Le modèle enregistré s'il est toujours proposé, sinon le modèle actuel de la même famille (Opus 5.5 → Opus 5.6),
    /// ou celui par défaut.
    static func offered(_ id: String?) -> String {
        guard let id else { return defaultModel }
        if models.contains(where: { $0.id == id }) { return id }
        let family = id.split(separator: "-").prefix(2).joined(separator: "-") + "-"
        return models.first { $0.id.hasPrefix(family) }?.id ?? defaultModel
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
