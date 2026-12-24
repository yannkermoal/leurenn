import Foundation

// Discussions avec l'IA : leur contenu, et ce qui part à chaque message. Fichier commun au Mac et à l'iPhone.

/// Pièce jointe d'un message, rangée dans le dossier de sa discussion.
struct ChatAttachment: Codable, Equatable, Identifiable {
    enum Kind: String, Codable { case image, document }
    var id = UUID()
    var kind: Kind
    /// Le nom d'origine, tel qu'il s'affiche.
    var name: String
    /// Le fichier dans le dossier : l'image prête à l'envoi, ou le texte lu dans le document.
    var file: String
    var letters: Int?
    /// Le PDF lui-même, sur l'iPhone : l'IA en voit aussi les images. `file` en garde le texte.
    var whole: String?

    var files: [String] { [file] + (whole.map { [$0] } ?? []) }
}

/// Une étape avant la réponse : recherche, page lue, calcul.
struct ChatStep: Codable, Equatable {
    enum Kind: String, Codable { case search, page, code }
    var kind: Kind
    var title: String
    var detail: String?
}

/// Source citée par une réponse, numérotée dans l'ordre : un passage d'un document, ou une page Web.
struct ChatSource: Codable, Equatable {
    var title: String
    var place: String
    var path: String?
    var page: Int?
    var url: URL?
    /// Le document et le passage cité, sur l'iPhone : il les ouvre dans sa copie des bibliothèques.
    var file: VaultFile?
    var excerpt: String?
}

struct ChatMessage: Codable, Equatable, Identifiable {
    enum Role: String, Codable { case user, assistant }
    var id = UUID()
    var role: Role
    /// Pour une réponse : le texte reçu, avec les numéros de ses sources (`ClaudeRender.marker`).
    var text: String
    var date = Date()
    var attachments: [ChatAttachment] = []
    var sources: [ChatSource] = []
    /// Modèle qui a répondu.
    var author: String?
    var note: String?
    /// Résumé de la réflexion, sa durée, et ce que l'IA a fait avant de répondre (iPhone).
    var thought: String?
    var seconds: Int?
    var steps: [ChatStep]?
}

/// Une suite mise de côté : l'ancienne version d'une question ou d'une réponse, et tout ce qui venait après.
struct ChatBranch: Codable, Equatable, Identifiable {
    var id = UUID()
    /// Le message qui la précède ; nil : elle commence la discussion.
    var parent: UUID?
    var tail: [ChatMessage]
}

struct ChatTalk: Codable, Equatable, Identifiable {
    var id = UUID()
    var title = ""
    /// Titre donné par la personne ou par l'IA : il ne change plus tout seul.
    var titled = false
    var created = Date()
    var updated = Date()
    var pinned = false
    var options = ChatOptions()
    var messages: [ChatMessage] = []
    /// Les autres versions, le projet, et la machine où Claude garde les fichiers de cette discussion (iPhone).
    var branches: [ChatBranch]?
    var project: UUID?
    var container: String?

    var shownTitle: String { title.isEmpty ? String(localized: "Nouvelle discussion") : title }

    /// La discussion en Markdown, à copier ou à enregistrer.
    var markdown: String {
        "# \(shownTitle)\n\n" + messages.map { message in
            let who = message.role == .user ? String(localized: "Vous") : message.author ?? "IA"
            let files = message.attachments.map { "*[\($0.name)]*\n\n" }.joined()
            return "**\(who)**\n\n\(files)\(message.plain)\(message.sourceList)"
        }.joined(separator: "\n\n---\n\n") + "\n"
    }
}

extension ChatMessage {
    /// Le texte sans les numéros de sources ; la météo y devient une phrase.
    var plain: String { role == .user ? text : ClaudeRender.copyText(ClaudeRender.unmarked(text)) }
    var sourceList: String {
        sources.isEmpty ? "" : "\n\n" + sources.enumerated().map { "\($0.offset + 1). \($0.element.title) — \($0.element.url?.absoluteString ?? $0.element.place)" }.joined(separator: "\n")
    }
}

/// Réglages d'une discussion ; ceux de la dernière servent à la suivante.
struct ChatOptions: Codable, Equatable {
    /// Voir `ChatEngine.id`.
    var engine: String?
    /// Recherche sur le Web (Claude).
    var web = true
    /// Réponse plus réfléchie, plus lente (Claude).
    var deep = false
    /// Documents : nil (aucun), « all » ou l'identifiant d'une bibliothèque.
    var library: String?
    /// Voir `ChatStyle` (iPhone).
    var style: String?
    /// Créer des fichiers et calculer, sur une machine d'Anthropic (iPhone).
    var files: Bool?
}

/// Un message prêt à partir.
struct ChatPart {
    var user: Bool
    var text: String
    var images: [(name: String, data: String, mediaType: String)] = []
    /// Des PDF entiers, en base64.
    var papers: [(name: String, data: String)] = []

    /// Bornes de ce qui repart à chaque message : au-delà, les plus anciens restent dans l'historique sans être renvoyés.
    static let textLimit = 160_000
    static let imageBytes = 14_000_000
    static let imageCount = 20

    /// Les messages d'une discussion, du plus ancien au plus récent, dans la limite de ce qui se renvoie. Lit les pièces jointes.
    static func read(_ messages: [ChatMessage], folder: URL, textLimit: Int = ChatPart.textLimit) -> [ChatPart] {
        var out: [ChatPart] = [], letters = 0, bytes = 0, count = 0
        for message in messages.reversed() {
            var part = ChatPart(user: message.role == .user, text: message.role == .user ? message.text : ClaudeRender.unmarked(message.text))
            var before = ""
            for item in message.attachments {
                let file = folder.appendingPathComponent(item.file)
                switch item.kind {
                case .document where message.role == .assistant:
                    part.text += "\n\n(Fichier « \(item.name) » créé et remis à la personne.)"
                case .document:
                    if let whole = item.whole, let data = try? Data(contentsOf: folder.appendingPathComponent(whole)), bytes + data.count * 4 / 3 <= imageBytes {
                        bytes += data.count * 4 / 3
                        part.papers.append((item.name, data.base64EncodedString()))
                        continue
                    }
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
            if !out.isEmpty, letters > textLimit { break }
            // Une question restée sans réponse, puis une autre : un seul message, les modèles attendent une alternance.
            if let next = out.last, next.user == part.user {
                out[out.count - 1].text = part.text + "\n\n" + next.text
                out[out.count - 1].images = part.images + next.images
                out[out.count - 1].papers = part.papers + next.papers
            } else {
                out.append(part)
            }
        }
        out.reverse()
        if let first = out.first, !first.user { out.removeFirst() }
        return out
    }
}

/// Les discussions rangées par date, pour l'historique.
enum ChatHistory {
    static func sections(_ talks: [ChatTalk], now: Date = Date(), calendar: Calendar = .current) -> [(title: String, talks: [ChatTalk])] {
        var out: [(title: String, talks: [ChatTalk])] = []
        let pinned = talks.filter(\.pinned)
        if !pinned.isEmpty { out.append((String(localized: "Épinglées"), pinned)) }
        let month = DateFormatter()
        month.locale = Locale(identifier: Bundle.main.preferredLocalizations.first?.hasPrefix("en") == true ? "en_US" : "fr_FR")
        month.setLocalizedDateFormatFromTemplate("MMMM yyyy")
        let today = calendar.startOfDay(for: now)
        for talk in talks where !talk.pinned {
            let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: talk.updated), to: today).day ?? 0
            let title: String
            switch days {
            case ...0: title = String(localized: "Aujourd'hui")
            case 1: title = String(localized: "Hier")
            case 2...7: title = String(localized: "7 derniers jours")
            case 8...30: title = String(localized: "30 derniers jours")
            default: title = month.string(from: talk.updated).prefix(1).uppercased() + month.string(from: talk.updated).dropFirst()
            }
            if out.last?.title == title { out[out.count - 1].talks.append(talk) } else { out.append((title, [talk])) }
        }
        return out
    }
}

/// Ce que l'app demande à l'IA dans une discussion.
enum ChatPrompt {
    /// `app` : « une app Mac », « une app iPhone ».
    static func base(app: String, web: Bool) -> String {
        """
        Tu es l'assistant de discussion de Leurenn, \(app). Réponds dans la langue du dernier message de la \
        personne ; dans le doute, en français. Va droit au but : quelques phrases pour une question simple, une réponse \
        complète et structurée quand le sujet le demande. Mets en forme en Markdown (titres courts, listes, gras, tableaux, \
        blocs de code avec leur langage) quand cela aide à lire, pas pour une réponse courte. N'écris pas de LaTeX : note les \
        formules en texte simple. Regarde vraiment les images jointes et appuie-toi dessus ; si un détail est illisible, \
        dis-le plutôt que de l'inventer.
        """ + (web
            ? " Tu peux chercher sur le Web : fais-le pour un fait récent, qui change souvent ou dont tu n'es pas sûr, et réponds sans chercher quand tes connaissances suffisent. N'annonce pas ta recherche."
            : " Tu n'as pas accès au Web : pour un fait récent ou dont tu n'es pas sûr, dis-le en une phrase.")
    }

    static let passagesRule = " Des passages des documents de la personne accompagnent son message : s'ils y répondent, appuie-toi d'abord sur eux et cite-les ; sinon n'en parle pas."

    /// Comment écrire un dessin que l'app sait lire (réponses et diapos).
    static let mermaidRule = """
        un dessin est un seul bloc ```mermaid, de type flowchart, sequenceDiagram, stateDiagram-v2, mindmap, timeline, pie ou xychart-beta, \
        sans style ni couleur, avec 15 éléments au plus et des étiquettes courtes en français, entre guillemets dès \
        qu'elles contiennent une ponctuation. Pour xychart-beta : title "…", x-axis ["…", "…"], y-axis "unité", puis \
        bar "nom de la série" [1, 2] ou line "nom de la série" [1, 2]. Ne mets dans un graphique que des chiffres que tu \
        connais ou que le texte donné contient.
        """

    static let drawingRule = """
         L'app dessine tes schémas et graphiques. Quand un dessin se comprend mieux qu'un texte (architecture, étapes, \
        échanges entre systèmes, états, chronologie, répartition, évolution chiffrée), ou quand on te le demande, ajoute \
        un dessin : \(mermaidRule) Pour comparer plusieurs choses selon plusieurs critères, fais un tableau Markdown. \
        N'annonce pas le dessin et ne redis pas en texte tout ce qu'il montre.
        """

    static var today: String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "fr_FR")
        f.dateFormat = "EEEE d MMMM yyyy"
        return f.string(from: Date())
    }

    // MARK: Titres

    /// Les premiers mots de la question, en attendant mieux.
    static func firstTitle(_ text: String) -> String {
        let line = text.components(separatedBy: .newlines).first { !$0.trimmingCharacters(in: .whitespaces).isEmpty } ?? text
        guard line.count > 48 else { return line.trimmingCharacters(in: .whitespaces) }
        let cut = line.prefix(48)
        return (cut.lastIndex(of: " ").map { String(cut[..<$0]) } ?? String(cut)) + "…"
    }

    static let titleRule = "Donne un titre de 2 à 6 mots à cette discussion, dans la langue du premier message. Réponds seulement par le titre : pas de guillemets, pas de point final, pas de Markdown."

    static func titleQuestion(_ question: String, _ answer: String) -> String {
        "Premier message :\n\(question.prefix(1500))\n\nDébut de la réponse :\n\(ClaudeRender.unmarked(answer).prefix(800))"
    }

    static func cleanTitle(_ raw: String) -> String? {
        let line = raw.components(separatedBy: "\n").map { $0.trimmingCharacters(in: CharacterSet(charactersIn: " \t#*\"«»“”.`")) }.first { !$0.isEmpty }
        guard let line, line.count <= 80 else { return nil }
        return line
    }
}
