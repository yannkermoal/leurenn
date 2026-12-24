import Foundation

/// La façon de répondre choisie pour une discussion.
enum ChatStyle: String, CaseIterable, Identifiable {
    case concise, teacher, formal, warm

    var id: String { rawValue }

    var name: String {
        switch self {
        case .concise: String(localized: "Concis")
        case .teacher: String(localized: "Pédagogue")
        case .formal: String(localized: "Professionnel")
        case .warm: String(localized: "Chaleureux")
        }
    }

    var rule: String {
        switch self {
        case .concise: "Style demandé : concis. Réponds en aussi peu de mots que possible, sans introduction ni conclusion, sans perdre l'essentiel."
        case .teacher: "Style demandé : pédagogue. Explique pas à pas, avec un exemple concret ou une comparaison, et définis les mots techniques à leur première apparition."
        case .formal: "Style demandé : professionnel. Écris comme dans un document de travail soigné : ton neutre, phrases complètes, structure claire, pas d'émoji."
        case .warm: "Style demandé : chaleureux. Parle simplement, comme à quelqu'un que tu connais bien, sans perdre en exactitude."
        }
    }
}

/// Un projet : des discussions rangées ensemble, avec leurs consignes et leurs documents.
struct ChatProject: Codable, Equatable, Identifiable, Hashable {
    var id = UUID()
    var name = ""
    var instructions = ""
    /// Comme `ChatOptions.library`.
    var library: String?
}
