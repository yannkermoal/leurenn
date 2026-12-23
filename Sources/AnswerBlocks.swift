import Foundation

// Le texte d'une réponse de l'IA, découpé en blocs à afficher. Fichier commun au Mac et à l'iPhone.

extension ClaudeRender {
    private static func language(_ part: String) -> String {
        part.prefix { !$0.isNewline }.trimmingCharacters(in: .whitespaces).lowercased()
    }

    /// Le texte sans les numéros de ses sources.
    static func unmarked(_ text: String) -> String {
        text.replacingOccurrences(of: "\u{E000}[0-9]+\u{E001}", with: "", options: .regularExpression)
    }

    #if os(macOS)
    private static var drawsVisuals: Bool { ClaudeConfig.drawsVisuals }
    private static let weatherNames: Set<String> = ["meteo", "météo", "weather"]

    /// Cartes météo d'une réponse, dans l'ordre.
    static func weatherQueries(in raw: String) -> [WeatherQuery] {
        raw.components(separatedBy: "```").enumerated().filter { $0.offset % 2 == 1 && weatherNames.contains(language($0.element)) }
            .map { WeatherQuery(block: $0.element) }
    }

    static func copyText(_ raw: String) -> String {
        var parts = raw.components(separatedBy: "```")
        for i in parts.indices where i % 2 == 1 {
            guard weatherNames.contains(language(parts[i])) else { parts[i] = "```" + parts[i] + "```"; continue }
            let query = WeatherQuery(block: parts[i])
            parts[i] = WeatherStore.known(query.city).map { report in
                "\(report.place.name) · \(report.summary(day: query.day))\n\(report.advice(for: query.day)) (\(report.source.title))"
            } ?? query.city
        }
        return parts.joined()
    }
    #else
    private static let drawsVisuals = true
    static func copyText(_ raw: String) -> String { raw }
    #endif

    /// Le dessin d'un bloc « ``` », ou nil si c'est du code.
    static func drawn(_ part: String, arriving: Bool) -> Block? {
        let name = language(part), body = unmarked(String(part.drop { !$0.isNewline }.dropFirst()))
        if name == "mermaid", drawsVisuals {
            if arriving { return .pending(String(localized: "Dessin en cours…")) }
            return Visual.parse(body).map { .visual($0, body.trimmingCharacters(in: .newlines)) }
        }
        #if os(macOS)
        if weatherNames.contains(name), WeatherStore.enabled {
            return arriving ? .pending(String(localized: "Lecture de la météo…")) : .weather(WeatherQuery(block: body))
        }
        #endif
        return nil
    }

    /// Un texte et ses tableaux Markdown, dans l'ordre.
    static func tables(in text: String) -> [Block] {
        AnswerTable.split(text).map { piece in
            guard let rows = piece.table else { return .prose(prose(piece.text)) }
            let plain = rows.map { $0.map { String(prose(unmarked($0)).characters) }.joined(separator: "\t") }
            return .table(AnswerTable(head: rows[0].map(cell), rows: rows.dropFirst().map { $0.map(cell) }, sides: piece.sides, plain: plain.joined(separator: "\n")))
        }
    }

    private static func cell(_ text: String) -> AttributedString {
        prose(text.replacingOccurrences(of: "<br\\s*/?>", with: "\n", options: .regularExpression))
    }
}

/// Une réponse mise en forme : titres, listes, citations, code, et les dessins, tableaux et cartes météo que l'app sait afficher.
enum ChatText {
    enum Block {
        case heading(Int, String), paragraph(String), item(level: Int, mark: String, String), quote(String), rule
        case code(language: String, String), drawn(ClaudeRender.Block)
    }

    static func blocks(_ raw: String, streaming: Bool = false) -> [Block] {
        var out: [Block] = []
        let parts = raw.components(separatedBy: "```")
        for (i, part) in parts.enumerated() {
            if i % 2 == 1 {
                if let drawn = ClaudeRender.drawn(part, arriving: streaming && i == parts.count - 1) { out.append(.drawn(drawn)); continue }
                var lines = ClaudeRender.unmarked(part).components(separatedBy: "\n"), language = ""
                if let first = lines.first, !first.trimmingCharacters(in: .whitespaces).contains(" "), lines.count > 1 {
                    language = first.trimmingCharacters(in: .whitespaces)
                    lines.removeFirst()
                }
                let code = lines.joined(separator: "\n").trimmingCharacters(in: .newlines)
                if !code.trimmingCharacters(in: .whitespaces).isEmpty { out.append(.code(language: language, code)) }
            } else {
                for piece in AnswerTable.split(part) {
                    guard piece.table != nil else { out += prose(piece.text); continue }
                    // `split` a déjà lu le tableau ; `tables` lui donne sa forme affichable.
                    out += table(piece)
                }
            }
        }
        return out
    }

    private static func table(_ piece: (text: String, table: [[String]]?, sides: [AnswerTable.Side])) -> [Block] {
        guard let rows = piece.table, !rows.isEmpty else { return [] }
        let row = { (cells: [String]) in "| " + cells.map { $0.replacingOccurrences(of: "|", with: "\\|") }.joined(separator: " | ") + " |" }
        let rule = "|" + piece.sides.map { $0 == .left ? "---" : $0 == .right ? "--:" : ":-:" }.joined(separator: "|") + "|"
        return ClaudeRender.tables(in: ([row(rows[0]), rule] + rows.dropFirst().map(row)).joined(separator: "\n")).map { .drawn($0) }
    }

    /// Les lignes d'un texte : un paragraphe garde ses retours à la ligne, une ligne en retrait continue la puce d'avant.
    static func prose(_ text: String) -> [Block] {
        var out: [Block] = [], paragraph: [String] = []
        func flush() {
            let joined = paragraph.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            paragraph = []
            guard !joined.isEmpty else { return }
            // Des numéros de sources seuls (après un bloc de code) rejoignent le texte d'avant.
            if ClaudeRender.unmarked(joined).trimmingCharacters(in: .whitespaces).isEmpty, let last = out.last {
                switch last {
                case .paragraph(let t): out[out.count - 1] = .paragraph(t + joined); return
                case .item(let level, let mark, let t): out[out.count - 1] = .item(level: level, mark: mark, t + joined); return
                default: break
                }
            }
            out.append(.paragraph(joined))
        }
        for line in text.components(separatedBy: "\n") {
            let bare = line.trimmingCharacters(in: .whitespaces)
            if bare.isEmpty { flush(); continue }
            if bare.count >= 3, Set(bare).count == 1, "-*_".contains(bare.first!) { flush(); out.append(.rule); continue }
            if bare.hasPrefix("#") {
                let level = bare.prefix { $0 == "#" }.count
                let title = bare.dropFirst(level)
                if level <= 6, title.first == " " { flush(); out.append(.heading(level, title.trimmingCharacters(in: CharacterSet(charactersIn: " #")))); continue }
            }
            if bare.hasPrefix(">") {
                flush()
                let quoted = bare.dropFirst().trimmingCharacters(in: .whitespaces)
                if case .quote(let before) = out.last { out[out.count - 1] = .quote(before + "\n" + quoted) } else { out.append(.quote(quoted)) }
                continue
            }
            let indent = line.prefix { $0 == " " || $0 == "\t" }.reduce(0) { $0 + ($1 == "\t" ? 4 : 1) }
            if let (mark, rest) = bullet(bare) { flush(); out.append(.item(level: min(3, indent / 2), mark: mark, rest)); continue }
            if indent >= 2, paragraph.isEmpty, case .item(let level, let mark, let before) = out.last {
                out[out.count - 1] = .item(level: level, mark: mark, before + "\n" + bare)
                continue
            }
            paragraph.append(bare)
        }
        flush()
        return out
    }

    /// « - texte », « * texte », « 3. texte », « - [x] texte » → la puce à afficher et le texte.
    private static func bullet(_ line: String) -> (String, String)? {
        if let first = line.first, "-*+•".contains(first), line.dropFirst().first == " " {
            let rest = line.dropFirst(2).trimmingCharacters(in: .whitespaces)
            for (box, mark) in [("[ ] ", "☐"), ("[x] ", "☑"), ("[X] ", "☑")] where rest.hasPrefix(box) { return (mark, String(rest.dropFirst(box.count))) }
            return ("•", rest)
        }
        let digits = line.prefix { $0.isNumber }
        guard !digits.isEmpty, digits.count <= 3 else { return nil }
        let after = line.dropFirst(digits.count)
        guard let dot = after.first, ".)".contains(dot), after.dropFirst().first == " " else { return nil }
        return (digits + ".", after.dropFirst(2).trimmingCharacters(in: .whitespaces))
    }

    // Pendant qu'une réponse arrive, seul son dernier paragraphe change : les autres ne sont pas relus.
    private final class Box { let value: AttributedString; init(_ value: AttributedString) { self.value = value } }
    private static let cache: NSCache<NSString, Box> = { let c = NSCache<NSString, Box>(); c.countLimit = 4000; return c }()

    static func inline(_ text: String) -> AttributedString {
        if let known = cache.object(forKey: text as NSString) { return known.value }
        let value = ClaudeRender.prose(text)
        cache.setObject(Box(value), forKey: text as NSString)
        return value
    }
}
