import AppKit
import Foundation

// MARK: - Modes de réponse

/// Simple : une réponse courte sur 8 passages (le flux habituel).
/// Étendu : 20 passages, un analyste qui argumente, chaque citation contrôlée mot pour mot.
/// Expert : en plus, un contradicteur, une vérification des affirmations par l'IA et un rapport Markdown.
/// Chaque étape facultative se désactive dans Réglages › IA.
enum AnswerMode: String, CaseIterable, Identifiable {
    case simple, extended, expert
    var id: String { rawValue }
    var title: String {
        switch self {
        case .simple: return "Simple"
        case .extended: return String(localized: "Étendu")
        case .expert: return "Expert"
        }
    }
}

enum DeepConfig {
    static var mode: AnswerMode {
        UserDefaults.standard.string(forKey: "answerMode").flatMap(AnswerMode.init) ?? .simple
    }
    static func flag(_ key: String) -> Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? true }

    static func set(_ mode: AnswerMode) {
        UserDefaults.standard.set(mode.rawValue, forKey: "answerMode")
        let n = calls(mode)
        Toast.show(icon: "text.bubble", title: String(localized: "Réponses : mode \(mode.title)"),
                   message: mode == .simple ? String(localized: "Une réponse courte sur 8 passages.")
                       : n > 1 ? String(localized: "\(n) appels à l'IA par question, sur \(passageCount) passages.")
                       : String(localized: "\(n) appel à l'IA par question, sur \(passageCount) passages."),
                   autoHide: 3)
    }

    /// Passages lus en mode étendu ou expert.
    static let passageCount = 20
    static func checksQuotes(_ mode: AnswerMode) -> Bool { mode != .simple && flag("deepCheckQuotes") }
    static func contradicts(_ mode: AnswerMode) -> Bool { mode == .expert && flag("deepContradictor") }
    static func verifiesWithAI(_ mode: AnswerMode) -> Bool { mode == .expert && flag("deepVerifyAI") }
    static func writesReport(_ mode: AnswerMode) -> Bool { mode == .expert && flag("deepReport") }

    /// Appels à l'IA pour une question : 1 en simple, de 1 à 3 sinon.
    static func calls(_ mode: AnswerMode) -> Int {
        mode == .simple ? 1 : 1 + (contradicts(mode) ? 1 : 0) + (verifiesWithAI(mode) ? 1 : 0)
    }
}

// MARK: - Appel non diffusé au fournisseur des réponses

/// Le fournisseur choisi pour les réponses (Claude, Gemini ou le modèle local), sans flux.
enum AnswerAI {
    /// Remplace l'appel réseau dans les essais hors ligne : (consigne, message) → texte.
    static var override: ((String, String) async throws -> String)?

    /// `model` : un autre modèle Claude que celui des réponses, quand c'est Claude qui rédige.
    static func complete(system: String, prompt: String, maxTokens: Int = 4000, model: String? = nil) async throws -> String {
        if let override { return try await override(system, prompt) }
        switch ClaudeConfig.provider {
        case .claude: return try await OnlineAI.complete(system: system, prompt: prompt, maxTokens: maxTokens, using: .claude, model: model)
        case .gemini: return try await OnlineAI.complete(system: system, prompt: prompt, maxTokens: maxTokens, using: .gemini)
        case .local: return try await local(system: system, prompt: prompt)
        }
    }

    private static func local(system: String, prompt: String) async throws -> String {
        let model = LocalServer.chatModel
        let noThink = model.lowercased().contains("qwen3") ? " /no_think" : ""
        let request = try LocalServer.request("/chat/completions", body: [
            "model": model, "stream": false,
            "messages": [["role": "system", "content": system], ["role": "user", "content": prompt + noThink]],
        ])
        let data: Data, response: URLResponse
        do { (data, response) = try await URLSession.shared.data(for: request) }
        catch { throw LocalServer.Failure.unreachable(LocalServer.baseURL) }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else { throw LocalServer.Failure.http(status, LocalServer.detail(data)) }
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        let message = ((json?["choices"] as? [[String: Any]])?.first?["message"] as? [String: Any])?["content"] as? String ?? ""
        return message.replacingOccurrences(of: "(?s)<think>.*?</think>", with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

// MARK: - Pipeline

/// Une affirmation de l'analyste ou une objection du contradicteur, avec sa source et sa citation.
struct Claim: Equatable {
    enum Support: String {
        case yes = "oui", partial = "partiel", no = "non"
        /// Affiché dans le rapport (le rawValue est le mot attendu du vérificateur).
        var title: String {
            switch self {
            case .yes: return String(localized: "oui")
            case .partial: return String(localized: "partiel")
            case .no: return String(localized: "non")
            }
        }
    }
    var text: String
    /// Numéro du passage cité, à partir de 1.
    var source: Int?
    var quote: String?
    /// nil : pas contrôlée ; false : introuvable dans la source.
    var quoteFound: Bool?
    var support: Support?
    var reason = ""
}

struct DeepResult {
    var conclusion = ""
    var arguments: [Claim] = []
    var gaps: [String] = []
    var objections: [Claim] = []
    var verdict: String?
    /// Étapes effectivement menées, dans l'ordre.
    var steps: [String] = []
    /// Texte affiché, sources notées [n].
    var display = ""
}

enum DeepAnswer {
    // MARK: Consignes

    static let analystInstructions = """
    Tu es l'analyste. On te donne une question et des passages numérotés tirés des documents de la personne. \
    Construis une réponse argumentée en t'appuyant uniquement sur ces passages, en français. Respecte exactement ce format, \
    une entrée par ligne :
    CONCLUSION: la réponse en deux à quatre phrases.
    ARGUMENT: une affirmation qui soutient la conclusion [n] « extrait recopié mot pour mot du passage n, 5 à 25 mots »
    (de deux à six lignes ARGUMENT, chacune avec un seul numéro de passage et un extrait exact)
    MANQUE: ce que les passages ne permettent pas d'affirmer (facultatif, une ligne par manque)
    Si les passages ne répondent pas à la question, écris CONCLUSION: les documents ne répondent pas à cette question, \
    puis une ligne MANQUE. N'invente ni source, ni extrait, ni connaissance extérieure.
    """.inAppLanguage

    static let contradictorInstructions = """
    Tu es le contradicteur. On te donne une question, la réponse de l'analyste et les mêmes passages numérotés. \
    Cherche ce qui fragilise cette réponse : passages qui la contredisent ou la nuancent, conditions et exceptions oubliées, \
    sources datées, raisonnement qui va plus loin que les passages. En français, respecte exactement ce format :
    OBJECTION: la faiblesse [n] « extrait recopié mot pour mot du passage n, 5 à 25 mots »
    (une ligne par objection, au plus cinq ; sans numéro ni extrait si c'est un manque et non un passage. \
    Chaque objection se comprend seule : reprends en quelques mots l'affirmation visée au lieu d'écrire « l'argument 2 ». \
    L'extrait vient toujours en fin de ligne, juste après le numéro.)
    VERDICT: solide, à nuancer ou fragile — une phrase qui justifie
    Si rien ne fragilise la réponse, écris seulement la ligne VERDICT. Ne t'appuie que sur les passages.
    """.inAppLanguage

    static let verifierInstructions = """
    Tu es le vérificateur. Pour chaque affirmation numérotée, dis si le passage cité la soutient vraiment, \
    sans connaissance extérieure. « oui » seulement si tout ce qu'elle affirme figure dans le passage ; \
    si une partie n'y est pas (un exemple, une conséquence, une précision ajoutée), « partiel ». \
    Les objections critiquent une réponse : juge seulement si le passage dit bien ce que l'objection lui attribue. \
    Réponds une ligne par affirmation, exactement sous la forme :
    C1: oui — raison courte
    C2: partiel — raison courte
    C3: non — raison courte
    """

    // MARK: Passages

    static func dateText(_ date: Date?, shown: Bool = false) -> String {
        guard let date else { return "" }
        let f = DateFormatter()
        if shown && AppLanguage.isEnglish {
            f.locale = Locale(identifier: "en_US")
            f.setLocalizedDateFormatFromTemplate("dMMMMyyyy")
            return String(localized: ", fichier du \(f.string(from: date))")
        }
        f.locale = Locale(identifier: "fr_FR")
        f.dateFormat = "d MMMM yyyy"
        return ", fichier du \(f.string(from: date))"
    }

    /// Les passages numérotés, avec la date du fichier ; les trois premiers avec leurs voisins.
    static func numbered(_ passages: [PassageHit], texts: [String], dates: [String: Date]) -> String {
        passages.enumerated().map { i, hit in
            let page = hit.page > 0 ? ", p. \(hit.page)" : ""
            return "[\(i + 1)] \(hit.fullTitle) (\(hit.fileName)\(page)\(dateText(dates[hit.path])))\n\(texts[i])"
        }.joined(separator: "\n\n")
    }

    // MARK: Lecture des réponses

    /// Lignes « CLÉ: valeur » ; une ligne sans clé prolonge la précédente.
    static func entries(_ raw: String, keys: [String]) -> [(key: String, value: String)] {
        let clean = raw.replacingOccurrences(of: "(?s)<think>.*?</think>", with: "", options: .regularExpression)
        let pattern = "^[\\s\\-*•#>]*\\**\\s*(" + keys.joined(separator: "|") + ")\\s*\\**\\s*[:：]\\s*\\**\\s*(.*)$"
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return [] }
        var out: [(key: String, value: String)] = []
        for line in clean.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty else { continue }
            let ns = trimmed as NSString
            if let m = regex.firstMatch(in: trimmed, range: NSRange(location: 0, length: ns.length)) {
                out.append((ns.substring(with: m.range(at: 1)).uppercased(), ns.substring(with: m.range(at: 2)).trimmingCharacters(in: .whitespaces)))
            } else if !out.isEmpty {
                out[out.count - 1].value += " " + trimmed
            }
        }
        return out
    }

    /// « affirmation [3] « extrait » » → texte, source 3, extrait.
    /// L'extrait est ce qui suit le dernier [n], jusqu'au dernier guillemet fermant de la ligne :
    /// les citations que le texte contient lui-même (« … » autour d'un mot, "keydown" dans du code) restent dans le texte.
    static func claim(_ value: String) -> Claim {
        let line = value.trimmingCharacters(in: .whitespaces)
        let ns = line as NSString
        var text = line
        var quote: String?
        var source: Int?
        let marker = try? NSRegularExpression(pattern: "\\[(\\d+)(?:\\s*[,;]\\s*\\d+)*\\]")
        let opened = try? NSRegularExpression(pattern: "\\[(\\d+)(?:\\s*[,;]\\s*\\d+)*\\]\\s*[:—–-]?\\s*([«“\"])")
        if let m = opened?.matches(in: line, range: NSRange(location: 0, length: ns.length)).last {
            let closer: String = ["«": "»", "“": "”"][ns.substring(with: m.range(at: 2))] ?? "\""
            let from = m.range.location + m.range.length
            let close = ns.range(of: closer, options: .backwards)
            if close.location != NSNotFound, close.location >= from {
                source = Int(ns.substring(with: m.range(at: 1)))
                quote = ns.substring(with: NSRange(location: from, length: close.location - from))
                    .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
                    .trimmingCharacters(in: .whitespaces)
                text = ns.substring(to: m.range.location) + ns.substring(from: close.location + close.length)
            }
        }
        if let marker {
            let t = text as NSString
            if source == nil, let m = marker.firstMatch(in: text, range: NSRange(location: 0, length: t.length)) {
                source = Int(t.substring(with: m.range(at: 1)))
            }
            text = marker.stringByReplacingMatches(in: text, range: NSRange(location: 0, length: t.length), withTemplate: "")
        }
        text = text.replacingOccurrences(of: "\\s{2,}", with: " ", options: .regularExpression)
            .replacingOccurrences(of: "\\s+([.,;])", with: "$1", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet.whitespaces.union(CharacterSet(charactersIn: ":—–-")))
        return Claim(text: text, source: source, quote: quote?.isEmpty == true ? nil : quote)
    }

    static func analysis(_ raw: String) -> DeepResult {
        var result = DeepResult()
        for (key, value) in entries(raw, keys: ["CONCLUSION", "ARGUMENT", "MANQUE"]) where !value.isEmpty {
            switch key {
            case "CONCLUSION": result.conclusion += (result.conclusion.isEmpty ? "" : " ") + value
            case "ARGUMENT": result.arguments.append(claim(value))
            default: result.gaps.append(value)
            }
        }
        // Un modèle qui ignore le format : son texte devient la conclusion.
        if result.conclusion.isEmpty && result.arguments.isEmpty {
            result.conclusion = raw.replacingOccurrences(of: "(?s)<think>.*?</think>", with: "", options: .regularExpression)
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return result
    }

    static func objections(_ raw: String) -> (objections: [Claim], verdict: String?) {
        var list: [Claim] = []
        var verdict: String?
        for (key, value) in entries(raw, keys: ["OBJECTION", "VERDICT"]) where !value.isEmpty {
            if key == "VERDICT" { verdict = value } else { list.append(claim(value)) }
        }
        return (list, verdict)
    }

    /// « C2: partiel — raison » → [2: (partiel, raison)].
    static func verdicts(_ raw: String) -> [Int: (Claim.Support, String)] {
        var out: [Int: (Claim.Support, String)] = [:]
        guard let regex = try? NSRegularExpression(pattern: "(?im)^[\\s*\\-•]*C(\\d+)\\s*[:.)]\\s*\\**\\s*(oui|partiel(?:lement)?|non)\\b\\**\\s*[—–:,-]?\\s*(.*)$")
        else { return out }
        let ns = raw as NSString
        for m in regex.matches(in: raw, range: NSRange(location: 0, length: ns.length)) {
            guard let n = Int(ns.substring(with: m.range(at: 1))) else { continue }
            let word = ns.substring(with: m.range(at: 2)).lowercased()
            let support: Claim.Support = word.hasPrefix("oui") ? .yes : word.hasPrefix("non") ? .no : .partial
            out[n] = (support, ns.substring(with: m.range(at: 3)).trimmingCharacters(in: .whitespaces))
        }
        return out
    }

    // MARK: Contrôles

    static func fold(_ s: String) -> String {
        s.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: Locale(identifier: "fr_FR"))
            .replacingOccurrences(of: "[’‘`´]", with: "'", options: .regularExpression)
            .replacingOccurrences(of: "[^\\p{L}\\p{N}']+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
    }

    /// L'extrait figure-t-il mot pour mot (à la casse, aux accents et à la ponctuation près) dans le passage cité ?
    static func checkQuotes(_ claims: inout [Claim], texts: [String]) {
        for i in claims.indices {
            guard let n = claims[i].source, let quote = claims[i].quote else { continue }
            guard texts.indices.contains(n - 1) else { claims[i].quoteFound = false; continue }
            let q = fold(quote.replacingOccurrences(of: "…", with: " ").replacingOccurrences(of: "...", with: " "))
            claims[i].quoteFound = !q.isEmpty && fold(texts[n - 1]).contains(q)
        }
    }

    /// Message du vérificateur : chaque affirmation avec le passage qu'elle cite.
    static func verifierPrompt(question: String, claims: [Claim], objectionsFrom: Int = .max, texts: [String]) -> String {
        var out = "Question : \(question)\n\n"
        for (i, c) in claims.enumerated() {
            guard let n = c.source, texts.indices.contains(n - 1) else { continue }
            let kind = i >= objectionsFrom ? "Objection" : "Affirmation"
            out += "C\(i + 1). \(kind) : \(c.text)\nPassage [\(n)] : \(texts[n - 1].prefix(1500))\n\n"
        }
        return out
    }

    // MARK: Mise en forme

    static func flags(_ c: Claim, count: Int) -> String {
        var notes: [String] = []
        if let n = c.source, !(1...max(1, count)).contains(n) { notes.append(String(localized: "⚠︎ source inexistante")) }
        if c.quoteFound == false { notes.append(String(localized: "⚠︎ extrait introuvable dans la source")) }
        switch c.support {
        case .no?: notes.append(c.reason.isEmpty ? String(localized: "⚠︎ la source ne le dit pas")
                                : String(localized: "⚠︎ la source ne le dit pas : \(c.reason)"))
        case .partial?: notes.append(c.reason.isEmpty ? String(localized: "◐ en partie")
                                     : String(localized: "◐ en partie : \(c.reason)"))
        default: break
        }
        return notes.isEmpty ? "" : " — _\(notes.joined(separator: " ; "))_"
    }

    static func line(_ c: Claim, count: Int) -> String {
        let mark = c.source.map { (1...max(1, count)).contains($0) ? " [\($0)]" : "" } ?? ""
        return "• \(c.text)\(mark)\(flags(c, count: count))"
    }

    static func display(_ r: DeepResult, count: Int) -> String {
        var out = "**" + String(localized: "Conclusion.") + "** \(r.conclusion)"
        if !r.arguments.isEmpty {
            out += "\n\n**" + String(localized: "Arguments") + "**\n" + r.arguments.map { line($0, count: count) }.joined(separator: "\n")
        }
        if !r.gaps.isEmpty {
            out += "\n\n**" + String(localized: "Ce que les documents ne disent pas") + "**\n"
                + r.gaps.map { "• \($0)" }.joined(separator: "\n")
        }
        if r.verdict != nil || !r.objections.isEmpty {
            out += "\n\n**" + String(localized: "Contradicteur") + "**" + (r.verdict.map { " — \($0)" } ?? "")
            if !r.objections.isEmpty { out += "\n" + r.objections.map { line($0, count: count) }.joined(separator: "\n") }
        }
        if let summary = summary(r) { out += "\n\n**" + String(localized: "Vérification.") + "** \(summary)" }
        return out
    }

    /// « 4 extraits retrouvés mot pour mot sur 5 ; 3 affirmations soutenues, 1 en partie. »
    static func summary(_ r: DeepResult) -> String? {
        let all = r.arguments + r.objections
        var parts: [String] = []
        let checked = all.filter { $0.quoteFound != nil }
        if !checked.isEmpty {
            let found = checked.filter { $0.quoteFound == true }.count
            parts.append(found > 1 ? String(localized: "\(found) extraits retrouvés mot pour mot sur \(checked.count)")
                         : String(localized: "\(found) extrait retrouvé mot pour mot sur \(checked.count)"))
        }
        let judged = all.filter { $0.support != nil }
        if !judged.isEmpty {
            let yes = judged.filter { $0.support == .yes }.count, partial = judged.filter { $0.support == .partial }.count
            let no = judged.count - yes - partial
            var s = yes > 1 ? String(localized: "\(yes) affirmations soutenues par sa source")
                : String(localized: "\(yes) affirmation soutenue par sa source")
            if partial > 0 { s += String(localized: ", \(partial) en partie") }
            if no > 0 { s += String(localized: ", \(no) non") }
            parts.append(s)
        }
        return parts.isEmpty ? nil : parts.joined(separator: String(localized: " ; ")) + "."
    }

    // MARK: Déroulé

    /// Mène les étapes du mode choisi. `stage` annonce chaque étape à l'écran.
    static func run(question: String, passages: [PassageHit], mode: AnswerMode,
                    stage: @escaping (String) async -> Void) async throws -> DeepResult {
        let store = LibraryStore.shared
        let texts = passages.enumerated().map { store.answerText(of: $1, neighbors: $0 < ClaudeAnswer.passagesWithNeighbors) }
        let dates = store.modificationDates(Set(passages.map(\.path)))
        let context = numbered(passages, texts: texts, dates: dates)

        await stage(String(localized: "Analyste : construction des arguments sur \(passages.count) passages…"))
        let raw = try await AnswerAI.complete(system: analystInstructions,
                                              prompt: "Passages :\n\n\(context)\n\nQuestion : \(question)")
        try Task.checkCancellation()
        var result = analysis(raw)
        result.steps.append(String(localized: "Analyste"))
        if DeepConfig.checksQuotes(mode) {
            checkQuotes(&result.arguments, texts: texts)
            result.steps.append(String(localized: "Extraits contrôlés"))
        }

        if DeepConfig.contradicts(mode), !result.arguments.isEmpty {
            await stage(String(localized: "Contradicteur : recherche des faiblesses…"))
            let answer = (["CONCLUSION: \(result.conclusion)"] + result.arguments.map {
                "ARGUMENT: \($0.text)" + ($0.source.map { " [\($0)]" } ?? "")
            }).joined(separator: "\n")
            let rawObjections = try await AnswerAI.complete(system: contradictorInstructions,
                prompt: "Passages :\n\n\(context)\n\nQuestion : \(question)\n\nRéponse de l'analyste :\n\(answer)")
            try Task.checkCancellation()
            let parsed = objections(rawObjections)
            result.objections = parsed.objections
            result.verdict = parsed.verdict
            if DeepConfig.checksQuotes(mode) { checkQuotes(&result.objections, texts: texts) }
            result.steps.append(String(localized: "Contradicteur"))
        }

        if DeepConfig.verifiesWithAI(mode) {
            let claims = result.arguments + result.objections
            if claims.contains(where: { $0.source.map { texts.indices.contains($0 - 1) } ?? false }) {
                await stage(String(localized: "Vérification : chaque affirmation relue avec sa source…"))
                let rawChecks = try await AnswerAI.complete(system: verifierInstructions,
                    prompt: verifierPrompt(question: question, claims: claims, objectionsFrom: result.arguments.count, texts: texts),
                    maxTokens: 2000)
                try Task.checkCancellation()
                let found = verdicts(rawChecks)
                for i in claims.indices {
                    guard let (support, reason) = found[i + 1] else { continue }
                    if i < result.arguments.count {
                        result.arguments[i].support = support; result.arguments[i].reason = reason
                    } else {
                        result.objections[i - result.arguments.count].support = support
                        result.objections[i - result.arguments.count].reason = reason
                    }
                }
                result.steps.append(String(localized: "Affirmations vérifiées"))
            }
        }
        result.display = display(result, count: passages.count)
        return result
    }

    // MARK: Rapport

    /// Passages cités (numéros à partir de 1), dans l'ordre où ils apparaissent : arguments, puis objections.
    static func citationOrder(_ r: DeepResult, count: Int) -> [Int] {
        var order: [Int] = []
        for n in (r.arguments + r.objections).compactMap(\.source) where (1...max(1, count)).contains(n) && !order.contains(n) {
            order.append(n)
        }
        return order
    }

    static var reportFolder: URL { NotesStorage.folder.appendingPathComponent("Rapports", isDirectory: true) }

    static func report(_ r: DeepResult, question: String, passages: [PassageHit], model: String, date: Date = Date()) -> String {
        let f = DateFormatter()
        if AppLanguage.isEnglish {
            f.locale = Locale(identifier: "en_US")
            f.setLocalizedDateFormatFromTemplate("dMMMMyyyyjmm")
        } else {
            f.locale = Locale(identifier: "fr_FR")
            f.dateFormat = "d MMMM yyyy 'à' HH:mm"
        }
        let dates = LibraryStore.shared.modificationDates(Set(passages.map(\.path)))
        // Même numérotation que le lanceur : ordre de première citation.
        let order = citationOrder(r, count: passages.count)
        func ref(_ n: Int?) -> String { n.flatMap { order.firstIndex(of: $0) }.map { " [\($0 + 1)]" } ?? "" }
        func block(_ c: Claim) -> String {
            var s = "- \(c.text)\(ref(c.source))"
            if let q = c.quote {
                s += "\n  > " + String(localized: "« \(q) »")
                    + (c.quoteFound == false ? " — " + String(localized: "extrait introuvable dans la source") : "")
            }
            if let support = c.support {
                s += "\n  " + String(localized: "Vérification : \(support.title)") + (c.reason.isEmpty ? "" : " — \(c.reason)")
            }
            return s
        }
        let steps = String(localized: "étapes : \(r.steps.joined(separator: ", "))")
        var out = "# \(question)\n\n_\(f.string(from: date)) · \(model) · \(steps)_\n\n"
        out += "## " + String(localized: "Conclusion") + "\n\n\(r.conclusion)\n"
        if !r.arguments.isEmpty {
            out += "\n## " + String(localized: "Arguments") + "\n\n" + r.arguments.map(block).joined(separator: "\n") + "\n"
        }
        if !r.gaps.isEmpty {
            out += "\n## " + String(localized: "Ce que les documents ne disent pas") + "\n\n"
                + r.gaps.map { "- \($0)" }.joined(separator: "\n") + "\n"
        }
        if r.verdict != nil || !r.objections.isEmpty {
            out += "\n## " + String(localized: "Contradicteur") + "\n\n"
                + (r.verdict.map { String(localized: "**Verdict** : \($0)") + "\n\n" } ?? "")
            out += r.objections.map(block).joined(separator: "\n") + "\n"
        }
        if let s = summary(r) { out += "\n## " + String(localized: "Vérification") + "\n\n\(s)\n" }
        out += "\n## " + String(localized: "Sources") + "\n\n"
        for (k, n) in order.enumerated() {
            let hit = passages[n - 1]
            let page = hit.page > 0 ? ", p. \(hit.page)" : ""
            let link = URL(fileURLWithPath: hit.path).absoluteString
            out += "\(k + 1). \(hit.title) — [\(hit.fileName)\(page)](\(link))\(dateText(dates[hit.path], shown: true))\n"
        }
        let unused = passages.count - order.count
        if unused > 0 {
            out += "\n_" + (unused > 1 ? String(localized: "\(unused) autres passages lus sans être cités.")
                             : String(localized: "\(unused) autre passage lu sans être cité.")) + "_\n"
        }
        return out
    }

    static func fileName(for question: String, date: Date = Date()) -> String {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd HH.mm"
        let words = question.components(separatedBy: CharacterSet(charactersIn: "/:\\?*\"<>|\n")).joined(separator: " ")
        let short = String(words.trimmingCharacters(in: .whitespaces).prefix(60)).trimmingCharacters(in: .whitespaces)
        return "\(f.string(from: date)) \(short.isEmpty ? "Rapport" : short).md"
    }

    @discardableResult
    static func writeReport(_ r: DeepResult, question: String, passages: [PassageHit], model: String,
                            folder: URL = reportFolder) throws -> URL {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent(fileName(for: question))
        try report(r, question: question, passages: passages, model: model).write(to: url, atomically: true, encoding: .utf8)
        return url
    }
}
