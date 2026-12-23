import SwiftUI

// Réponses de l'IA : ce que le Mac envoie à l'iPhone, et la mise en forme du texte. Fichier commun aux deux apps.

/// Réponse à une question posée à vos bibliothèques depuis l'iPhone.
struct VaultAnswer: Codable, Equatable {
    enum State: String, Codable { case searching, writing, done, failed }

    /// Un passage de vos documents.
    struct Source: Codable, Equatable, Identifiable {
        /// Son numéro dans la réponse, à partir de 1.
        var id: Int
        var title: String
        /// « Contrats clients, p. 3 »
        var place: String
        var text: String
        /// Le document à ouvrir, et sa page dans un PDF.
        var file: VaultFile?
    }

    var state: State
    /// Vide quand aucune IA n'est réglée sur le Mac : restent les passages.
    var text = ""
    var sources: [Source] = []
    /// Faux : la réponse ne cite aucun passage, ceux-ci sont les plus proches de la question.
    var cited = false
    var message: String?
    /// Modèle qui a rédigé.
    var author: String?

    var isOver: Bool { state == .done || state == .failed }
}

/// Une bibliothèque du Mac, proposée sur l'iPhone.
struct VaultLibrary: Codable, Equatable, Hashable, Identifiable {
    var id: UUID
    var name: String
}

/// Le texte d'une réponse : paragraphes, blocs de code et numéros des sources.
enum ClaudeRender {
    enum Block {
        case prose(AttributedString), code(String)
        #if os(macOS)
        case visual(Visual, String), table(AnswerTable), weather(WeatherQuery)
        /// Dessin dont le texte arrive encore.
        case pending(String)
        #endif
    }

    private static let open: Character = "\u{E000}", close: Character = "\u{E001}"

    /// Numéro d'une source dans le texte : des caractères réservés, qu'un exemple de code ne contient pas.
    static func marker(_ number: Int) -> String { "\(open)\(number)\(close)" }

    /// `streaming` : le texte arrive encore, son dernier bloc n'est peut-être pas complet.
    static func blocks(text raw: String, streaming: Bool = false) -> [Block] {
        var result: [Block] = []
        let parts = raw.components(separatedBy: "```")
        for (i, part) in parts.enumerated() {
            if i % 2 == 1 {
                #if os(macOS)
                if let drawn = drawn(part, arriving: streaming && i == parts.count - 1) { result.append(drawn); continue }
                #endif
                // Bloc de code : la première ligne peut nommer le langage.
                var lines = part.components(separatedBy: "\n")
                if let first = lines.first, !first.contains(" "), lines.count > 1 { lines.removeFirst() }
                let code = lines.joined(separator: "\n").trimmingCharacters(in: .newlines)
                    .replacingOccurrences(of: "\u{E000}[0-9]+\u{E001}", with: "", options: .regularExpression)
                if !code.isEmpty { result.append(.code(code)) }
            } else {
                let text = part.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !text.isEmpty else { continue }
                // Numéros seuls après un bloc de code : les rattacher au texte qui précède.
                let onlyMarkers = text.replacingOccurrences(of: "\u{E000}[0-9]+\u{E001}", with: "", options: .regularExpression)
                    .trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                if onlyMarkers, let last = result.lastIndex(where: { if case .prose = $0 { return true } else { return false } }),
                   case .prose(let previous) = result[last] {
                    result[last] = .prose(previous + prose(text))
                } else {
                    #if os(macOS)
                    result += tables(in: text)
                    #else
                    result.append(.prose(prose(text)))
                    #endif
                }
            }
        }
        return result
    }

    static func prose(_ text: String) -> AttributedString {
        var result = AttributedString()
        var buffer = ""
        var marker: String?
        func flush() {
            guard !buffer.isEmpty else { return }
            let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
            result += (try? AttributedString(markdown: buffer, options: options)) ?? AttributedString(buffer)
            buffer = ""
        }
        for ch in text {
            if ch == open { flush(); marker = "" }
            else if ch == close, let n = marker {
                var chip = AttributedString(" \(n)")
                chip.font = .system(size: 10, weight: .bold, design: .rounded)
                chip.foregroundColor = Nacre.cyan
                chip.baselineOffset = 5
                chip.link = URL(string: "tpsource://\(n)")
                result += chip
                marker = nil
            } else if marker != nil { marker!.append(ch) }
            else { buffer.append(ch) }
        }
        flush()
        return result
    }
}

/// Le Markdown d'un document, en aperçu.
enum MarkdownText {
    /// Un extrait sans ses signes de mise en forme, pour un aperçu.
    static func plain(_ text: String) -> String {
        text.components(separatedBy: "\n").compactMap { line -> String? in
            let line = line.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("```") || line.hasPrefix("|--") || line.hasPrefix("|:-") || line == "---" { return nil }
            var clean = String(line.drop { "#>".contains($0) }).trimmingCharacters(in: .whitespaces)
            for (mark, bullet) in [("- [ ] ", "☐ "), ("- [x] ", "☑ "), ("- ", "• "), ("* ", "• ")] where clean.hasPrefix(mark) {
                clean = bullet + clean.dropFirst(mark.count)
                break
            }
            return clean
                .replacing(#/!?\[\[([^\]|]+)(?:\|([^\]]+))?\]\]/#) { String($0.2 ?? $0.1) }
                .replacing(#/!?\[([^\]]*)\]\([^)]*\)/#) { String($0.1) }
                .replacing(#/(\*\*|__|==|~~|`)(.+?)\1/#) { String($0.2) }
                .replacing(#/\|/#) { _ in " " }.trimmingCharacters(in: .whitespaces)
        }
        .joined(separator: "\n").replacing(#/\n{2,}/#) { _ in "\n" }.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
