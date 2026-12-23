import Foundation

/// Un document Markdown découpé en blocs à afficher : titres, listes, tableaux, code, images.
/// Comprend aussi les notes Obsidian : liens `[[Note]]`, images `![[plan.png]]`, encadrés `> [!note]`.
enum MarkdownBlock: Equatable {
    case heading(Int, String)
    case paragraph(String)
    /// `mark` : « • » ou « 3. ». `done` : case à cocher.
    case item(level: Int, mark: String, done: Bool?, String)
    case quote(String)
    case code(String)
    case table([[String]])
    case image(target: String, title: String)
    case rule

    static func parse(_ text: String) -> [MarkdownBlock] {
        var lines = text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")[...]
        // En-tête de propriétés : pour l'app de notes, pas pour la lecture.
        if lines.first == "---", let end = lines.dropFirst().firstIndex(where: { $0 == "---" || $0 == "..." }) { lines = lines[(end + 1)...] }
        var blocks: [MarkdownBlock] = [], open: [String] = []
        func close() {
            let text = open.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            open = []
            guard !text.isEmpty else { return }
            blocks += images(in: text)
        }
        while let line = lines.popFirst() {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") {
                close()
                let fence = String(trimmed.prefix(3))
                var code: [String] = []
                while let next = lines.popFirst(), !next.trimmingCharacters(in: .whitespaces).hasPrefix(fence) { code.append(next) }
                blocks.append(.code(code.joined(separator: "\n")))
            } else if trimmed.isEmpty || (trimmed.hasPrefix("%%") && trimmed.hasSuffix("%%")) || (trimmed.hasPrefix("<!--") && trimmed.hasSuffix("-->")) {
                close()
            } else if let level = heading(trimmed) {
                close()
                let title = trimmed.dropFirst(level).trimmingCharacters(in: CharacterSet(charactersIn: " #"))
                if !title.isEmpty { blocks.append(.heading(level, inline(title))) }
            } else if trimmed.count >= 3, Set(trimmed.filter { $0 != " " }).count == 1, let first = trimmed.first, "-*_".contains(first) {
                close()
                blocks.append(.rule)
            } else if trimmed.hasPrefix(">") {
                close()
                var quote = [unquoted(trimmed)]
                while let next = lines.first?.trimmingCharacters(in: .whitespaces), next.hasPrefix(">") {
                    quote.append(unquoted(next))
                    lines.removeFirst()
                }
                blocks.append(.quote(inline(quote.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines))))
            } else if trimmed.hasPrefix("|"), let next = lines.first, isSeparator(next) {
                close()
                lines.removeFirst()
                var rows = [cells(trimmed)]
                while let next = lines.first?.trimmingCharacters(in: .whitespaces), next.hasPrefix("|") {
                    rows.append(cells(next))
                    lines.removeFirst()
                }
                let width = rows.map(\.count).max() ?? 0
                blocks.append(.table(rows.map { $0 + Array(repeating: "", count: width - $0.count) }))
            } else if let item = item(line) {
                close()
                blocks.append(item)
            } else {
                open.append(trimmed)
            }
        }
        close()
        return blocks
    }

    private static func heading(_ line: String) -> Int? {
        let level = line.prefix { $0 == "#" }.count
        return (1...6).contains(level) && line.dropFirst(level).first == " " ? level : nil
    }

    /// « > [!tip] Titre » : l'encadré garde son titre, en gras.
    private static func unquoted(_ line: String) -> String {
        let text = line.drop { $0 == ">" }.trimmingCharacters(in: .whitespaces)
        guard let match = text.wholeMatch(of: #/\[!(\w+)\][+-]?\s*(.*)/#) else { return text }
        return match.2.isEmpty ? "" : "**\(match.2)**"
    }

    private static func isSeparator(_ line: String) -> Bool {
        let line = line.trimmingCharacters(in: .whitespaces)
        return line.hasPrefix("|") && line.contains("-") && line.allSatisfy { "|-: ".contains($0) }
    }

    private static func cells(_ line: String) -> [String] {
        // « \| » est un caractère, pas une colonne.
        line.replacingOccurrences(of: "\\|", with: "\u{1}").trimmingCharacters(in: CharacterSet(charactersIn: "| "))
            .components(separatedBy: "|").map { inline($0.replacingOccurrences(of: "\u{1}", with: "|").trimmingCharacters(in: .whitespaces)) }
    }

    private static func item(_ line: String) -> MarkdownBlock? {
        let indent = line.prefix { $0 == " " || $0 == "\t" }.reduce(0) { $0 + ($1 == "\t" ? 4 : 1) }
        let text = line.trimmingCharacters(in: .whitespaces)
        var mark = "•", rest: Substring
        if let first = text.first, "-*+".contains(first), text.dropFirst().first == " " {
            rest = text.dropFirst(2)
        } else if let match = text.prefixMatch(of: #/(\d{1,4})[.)] /#) {
            mark = "\(match.1)."
            rest = text[match.range.upperBound...]
        } else { return nil }
        var done: Bool?
        for (box, value) in [("[ ] ", false), ("[x] ", true), ("[X] ", true)] where rest.hasPrefix(box) {
            done = value
            rest = rest.dropFirst(4)
        }
        return .item(level: min(indent / 2, 5), mark: mark, done: done, inline(rest.trimmingCharacters(in: .whitespaces)))
    }

    // MARK: Dans une ligne

    /// Sort les images d'un paragraphe : chacune devient un bloc.
    private static func images(in text: String) -> [MarkdownBlock] {
        var blocks: [MarkdownBlock] = [], rest = text[...]
        while let match = rest.firstMatch(of: #/!\[\[([^\]|#]+)(?:[|#][^\]]*)?\]\]|!\[([^\]]*)\]\(\s*<?([^)>"]+?)>?\s*(?:"[^"]*")?\s*\)/#) {
            let target = String(match.1 ?? match.3 ?? "").trimmingCharacters(in: .whitespaces)
            // « ![[Autre note]] » insère une note : ici, un lien vers elle.
            let isPicture = VaultFile(library: UUID(), path: target.components(separatedBy: "?")[0]).kind == .image
            guard isPicture else {
                blocks += paragraph(String(rest[..<match.range.lowerBound]) + "[[\(target)]]")
                rest = rest[match.range.upperBound...]
                continue
            }
            blocks += paragraph(String(rest[..<match.range.lowerBound]))
            blocks.append(.image(target: target, title: String(match.2 ?? "")))
            rest = rest[match.range.upperBound...]
        }
        return blocks + paragraph(String(rest))
    }

    private static func paragraph(_ text: String) -> [MarkdownBlock] {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? [] : [.paragraph(inline(text))]
    }

    static let linkScheme = "tpnote"

    /// Les écritures propres à Obsidian, ramenées au Markdown que le système sait afficher.
    static func inline(_ text: String) -> String {
        guard text.contains("[[") || text.contains("==") || text.contains("<br") else { return text }
        return text
            .replacing(#/\[\[([^\]|]+)(?:\|([^\]]+))?\]\]/#) { match in
                let target = String(match.1).addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? ""
                return "[\(match.2 ?? match.1)](\(linkScheme)://\(target))"
            }
            .replacing(#/==([^=]+)==/#) { "**\($0.1)**" }
            .replacing(#/<br\s*\/?>/#) { _ in "\n" }
    }

    /// Ce que désigne un lien touché : une note, un document, ou nil pour une adresse Web.
    static func target(of url: URL) -> String? {
        if url.scheme == linkScheme { return String(url.absoluteString.dropFirst(linkScheme.count + 3)).removingPercentEncoding }
        return url.scheme == nil ? url.relativeString.removingPercentEncoding : nil
    }
}
