import Foundation

// Écouter une conversation, y repérer les questions, préparer la réponse à dire. Fichier commun au Mac et à l'iPhone.

/// Mots ramenés à leur forme simple : minuscules, sans accents ni ponctuation.
enum SpeechText {
    static func words(_ text: String) -> [String] {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "fr_FR"))
            .lowercased()
            .split { !$0.isLetter && !$0.isNumber }
            .map(String.init)
    }

    /// Petits mots sans valeur pour reconnaître une phrase.
    static let stopWords: Set<String> = ["les", "des", "une", "est", "que", "qui", "pour", "par", "dans", "sur", "avec",
                                         "pas", "plus", "son", "ses", "aux", "the", "and", "for", "you", "with", "this",
                                         "that", "nous", "vous", "ils", "elle", "mais", "donc", "car", "aussi", "tout",
                                         "cette", "ces", "leur", "leurs", "ont", "sont", "fait", "comme"]

    /// Mots d'une question qui ne disent rien de son sujet.
    static let questionWords: Set<String> = [
        "quoi", "quel", "quelle", "quels", "quelles", "comment", "pourquoi", "quand", "est", "sera", "serait", "peut",
        "peuvent", "faut", "faire", "avez", "etes", "votre", "vos", "notre", "nos", "cela", "ceci", "what", "how", "why",
        "when", "which", "does", "did", "can", "could", "would", "should", "are", "was", "will", "your", "our", "there",
        "about", "from", "have", "has",
    ]

    /// Les mots qui portent le sujet.
    static func keywords(_ text: String) -> [String] {
        words(text).filter { $0.count >= 3 && !stopWords.contains($0) && !questionWords.contains($0) }
    }

    /// Même texte, sans casse, accents ni ponctuation : pour comparer.
    static func fold(_ text: String) -> String { words(text).joined(separator: " ") }
}

/// Une question entendue : au micro, ou dans le son de l'ordinateur (vidéo, visio).
struct HeardQuestion: Equatable, Identifiable {
    let id: Int
    var text: String
    var time: Date
    /// Ce qui s'est dit juste avant, question comprise : « Et pour les autres ? » n'a de sens qu'avec.
    var context = ""
}

/// Reconnaître une question dans un texte transcrit, sans réseau.
enum HeardQuestions {
    /// Débuts de phrase qui annoncent une question même quand la reconnaissance a mis un point.
    static let strongOpeners = [
        "est ce que", "est ce qu", "qu est ce", "pourquoi", "combien", "pouvez vous", "pourriez vous", "peux tu",
        "peut on", "avez vous", "as tu", "etes vous", "y a t il", "comment faites", "comment fait", "que pensez",
        "why", "how much", "how many", "how do", "how does", "how can", "how would", "can you", "could you",
        "do you", "does it", "did you", "is there", "are there", "are you", "would you", "what is", "what are",
        "what about", "what do", "what does",
    ]
    /// Débuts de phrase moins sûrs : retenus seulement quand la phrase n'a pas de ponctuation finale.
    static let weakOpeners = [
        "comment", "quel", "quelle", "quels", "quelles", "ou est", "ou sont", "qui est", "qui a", "quand est ce",
        "what", "how", "which", "where is", "where are", "where do", "who is", "who are", "when is", "when will",
        "when do", "when does", "should we", "will you",
    ]

    private static let spokenClosers: Set<String> = ["comment", "combien", "quand", "pourquoi", "lequel", "laquelle"]
    private static let spokenRequest = "\\b(vous|tu) (faites|fais|avez|as|pouvez|peux|proposez|proposes|livrez|livres|acceptez|acceptes"
        + "|prenez|prends|comptez|comptes|gerez|geres|offrez|offres|travaillez|travailles|utilisez|utilises|pensez|penses|etes|es)\\b"

    /// Les phrases terminées (avec leur ponctuation) et la fin encore en cours. « 29.90 » n'est pas coupé.
    static func sentences(_ text: String) -> (done: [String], rest: String) {
        var done: [String] = []
        var current = ""
        let characters = Array(text)
        for (index, character) in characters.enumerated() {
            current.append(character)
            guard ".!?…".contains(character) else { continue }
            guard index + 1 == characters.count || characters[index + 1].isWhitespace else { continue }
            let sentence = current.trimmingCharacters(in: .whitespacesAndNewlines)
            if !sentence.isEmpty { done.append(sentence) }
            current = ""
        }
        return (done, current.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    private static func starts(_ folded: String, with openers: [String]) -> Bool {
        openers.contains { folded == $0 || folded.hasPrefix($0 + " ") }
    }

    /// Une phrase est une question si elle finit par « ? », ou si elle commence comme une question.
    /// Il lui faut un sujet : « Pourquoi ? » ou « N'est-ce pas ? » ne sont pas retenues. Mieux vaut en garder une de
    /// trop : l'IA écarte celles qui n'appellent pas de réponse.
    static func isQuestion(_ sentence: String) -> Bool {
        let trimmed = sentence.trimmingCharacters(in: .whitespacesAndNewlines)
        guard SpeechText.words(trimmed).count >= 3, !SpeechText.keywords(trimmed).isEmpty else { return false }
        guard let last = trimmed.last else { return false }
        if last == "?" { return true }
        let folded = SpeechText.fold(trimmed)
        if starts(folded, with: strongOpeners) { return true }
        if !".!…".contains(last), starts(folded, with: weakOpeners) { return true }
        // À l'oral, le mot interrogatif finit souvent la phrase : « Ça marche comment », « Vous livrez quand ».
        if let end = folded.split(separator: " ").last, spokenClosers.contains(String(end)) { return true }
        // Sans ponctuation, « vous faites une remise » est plus souvent une question qu'un constat.
        if !".!…".contains(last), folded.range(of: spokenRequest, options: .regularExpression) != nil { return true }
        // « Et la livraison, combien de temps ça prend » : la question vient après une virgule.
        return trimmed.split(separator: ",").dropFirst().contains { clause in
            let folded = SpeechText.fold(String(clause))
            return clause.split(separator: " ").count >= 3 && starts(folded, with: strongOpeners)
        }
    }

    /// La question telle qu'elle s'affiche : une majuscule, un point d'interrogation, 240 caractères au plus.
    static func clean(_ sentence: String, french: Bool) -> String {
        var text = sentence.trimmingCharacters(in: .whitespacesAndNewlines)
        while let last = text.last, ".!…?,;: \u{00A0}\u{202F}".contains(last) { text.removeLast() }
        if text.count > 240, let cut = text.prefix(240).lastIndex(of: " ") { text = String(text[..<cut]) }
        guard let first = text.first else { return "" }
        return first.uppercased() + text.dropFirst() + (french ? "\u{202F}?" : "?")
    }

    /// Deux transcriptions de la même question : mêmes mots, ou les mots de la plus courte presque tous dans l'autre.
    static func same(_ a: String, _ b: String) -> Bool {
        let one = SpeechText.fold(a), other = SpeechText.fold(b)
        // « Donc quel est le prix ? » reprend « Quel est le prix ? ».
        if one == other || one.hasSuffix(" " + other) || other.hasSuffix(" " + one) { return true }
        let x = Set(SpeechText.keywords(a)), y = Set(SpeechText.keywords(b))
        let small = min(x.count, y.count)
        guard small >= 2 else { return false }
        return Double(x.intersection(y).count) / Double(small) >= 0.8
    }
}

/// Suit une transcription qui arrive au fil de l'eau et en sort les questions, chacune une seule fois.
struct QuestionSpotter {
    /// Langue de la transcription : « ? » précédé d'une espace fine en français.
    var french = true
    /// Texte pas encore définitif.
    private(set) var current = ""
    /// Ce qui a été dit avant lui, limité à ce qui sert de contexte.
    private(set) var said = ""
    /// Phrases déjà examinées dans le texte en cours, et dernières questions trouvées.
    private var handled = Set<String>()
    private var found: [String] = []
    private static let memory = 1500

    /// Les derniers mots entendus, question en cours comprise.
    var context: String { String((said + " " + current).trimmingCharacters(in: .whitespaces).suffix(Self.memory)) }

    /// `text` est tout le texte en cours : il se répète et se corrige à chaque appel, jusqu'à `final`.
    /// Une phrase est examinée quand elle ne peut plus guère changer : suivie d'au moins deux mots, ou texte définitif.
    mutating func hear(_ text: String, final: Bool) -> [String] {
        current = text
        let split = HeardQuestions.sentences(text)
        var candidates = split.done
        if final {
            if !split.rest.isEmpty { candidates.append(split.rest) }
        } else if split.rest.split(separator: " ").count < 2, !candidates.isEmpty {
            candidates.removeLast()
        }
        let questions = examine(candidates)
        if final { close() }
        return questions
    }

    /// Un silence : la phrase déjà ponctuée d'un « ? » n'attend pas la suite.
    mutating func pause() -> [String] {
        examine(HeardQuestions.sentences(current).done.filter { $0.hasSuffix("?") })
    }

    /// Le texte en cours ne viendra plus : ce qui reste est examiné tel quel.
    mutating func finish() -> [String] { current.isEmpty ? [] : hear(current, final: true) }

    private mutating func examine(_ sentences: [String]) -> [String] {
        var fresh: [String] = []
        for sentence in sentences where handled.insert(SpeechText.fold(sentence)).inserted && HeardQuestions.isQuestion(sentence) {
            let question = HeardQuestions.clean(sentence, french: french)
            guard !question.isEmpty, !found.contains(where: { HeardQuestions.same($0, question) }) else { continue }
            found = (found + [question]).suffix(8)
            fresh.append(question)
        }
        return fresh
    }

    private mutating func close() {
        said = String((said + " " + current).trimmingCharacters(in: .whitespaces).suffix(Self.memory))
        current = ""
        handled = []
    }
}

/// Une réponse à dire, préparée pour une question entendue.
struct Suggestion: Codable, Equatable, Identifiable {
    enum State: String, Codable {
        /// Entendue, sans réponse demandée.
        case heard
        case searching, writing, done, failed
        /// Ce n'était pas une vraie question (« Ça va ? ») : rien à montrer.
        case dismissed
    }

    var id = UUID()
    /// La question, remise au propre par l'IA quand elle a répondu.
    var question: String
    var date = Date()
    var state = State.heard
    var answer = ""
    /// Le passage qui appuie la réponse ; sans IA, les passages les plus proches.
    var sources: [VaultAnswer.Source] = []
    /// La réponse vient des questions préparées dans le prompteur : aucune IA n'a été appelée.
    var prepared = false
    /// Trouvée sans faire rédiger l'IA (nil : elle a rédigé). Optionnel : une version plus ancienne ne l'envoie pas.
    var saved: Saved?
    var message: String?

    /// `memory` : la réponse d'une question déjà posée. `extract` : le passage lui-même.
    enum Saved: String, Codable { case memory, extract }

    var isOver: Bool { state == .done || state == .failed || state == .dismissed }
}

/// Une question à laquelle préparer une réponse, envoyée au Mac par l'iPhone.
struct SuggestionRequest: Codable {
    var id: UUID
    /// Vide : « réponds à ce qui vient d'être dit », la question est à trouver dans `context`.
    var question: String
    /// Ce qui s'est dit juste avant.
    var context = ""
    /// nil : toutes les bibliothèques.
    var library: UUID?
    /// Une autre réponse que celle préparée d'avance.
    var fresh = false
}

/// L'écoute du Mac, telle que l'iPhone la montre.
struct MacListening: Codable, Equatable {
    var isOn = false
    var words = ""
    /// De la plus ancienne à la plus récente.
    var suggestions: [Suggestion] = []
}
