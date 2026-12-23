import Foundation

// Format des post-it et des tâches sur le disque. Fichier commun au Mac et à l'iPhone.

/// Un post-it : un en-tête (`---` clé: valeur `---`) suivi du texte Markdown.
/// Les lignes d'en-tête sont gardées telles quelles : l'iPhone change la couleur sans perdre la place du
/// post-it sur l'écran du Mac.
struct PostItFile: Equatable {
    static let colorKeys = ["jaune", "rose", "bleu", "vert", "violet"]

    private(set) var header: [String]
    var text: String

    /// Nouveau post-it.
    init(color: String, position: String = "200, 400, 260, 230", collapsed: Bool = false, pinned: Bool = false,
         hidden: Bool = false, text: String) {
        func yes(_ value: Bool) -> String { value ? "oui" : "non" }
        header = ["couleur: \(color)", "position: \(position)", "réduit: \(yes(collapsed))",
                  "premier plan: \(yes(pinned))", "masqué: \(yes(hidden))"]
        self.text = text
    }

    /// Lecture. Un fichier sans en-tête (écrit à la main) est un post-it tout en texte.
    init(content: String) {
        let normalized = content.replacingOccurrences(of: "\r\n", with: "\n")
        guard normalized.hasPrefix("---\n"),
              let end = normalized.range(of: "\n---", range: normalized.index(normalized.startIndex, offsetBy: 4)..<normalized.endIndex)
        else { header = []; text = normalized; return }
        header = normalized[normalized.index(normalized.startIndex, offsetBy: 4)..<end.lowerBound]
            .split(separator: "\n").map(String.init)
        var body = String(normalized[end.upperBound...])
        while body.hasPrefix("\n") { body.removeFirst() }
        while body.hasSuffix("\n") { body.removeLast() }
        text = body
    }

    subscript(key: String) -> String? {
        get { header.lazy.compactMap(Self.pair).first { $0.key == key }?.value }
        set {
            let index = header.firstIndex { Self.pair($0)?.key == key }
            switch (index, newValue) {
            case (let index?, let value?): header[index] = "\(key): \(value)"
            case (let index?, nil): header.remove(at: index)
            case (nil, let value?): header.append("\(key): \(value)")
            case (nil, nil): break
            }
        }
    }

    var content: String { "---\n" + header.joined(separator: "\n") + "\n---\n\n" + text + "\n" }

    /// Première ligne du texte, sans la mise en forme Markdown (vide si le post-it l'est).
    var headline: String { Self.headline(of: text) }

    static func headline(of text: String) -> String {
        let line = text.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .first { !$0.isEmpty } ?? ""
        return line.drop { "#-*>[] ".contains($0) }.replacingOccurrences(of: "**", with: "")
    }

    private static func pair(_ line: String) -> (key: String, value: String)? {
        let parts = line.split(separator: ":", maxSplits: 1)
        guard parts.count == 2 else { return nil }
        return (parts[0].trimmingCharacters(in: .whitespaces), parts[1].trimmingCharacters(in: .whitespaces))
    }
}

/// Une ligne de « Tâches.md » : `- [ ] à faire` ou `- [x] fait`.
struct TaskLine: Codable, Equatable {
    var text: String
    var done: Bool

    init(text: String, done: Bool) {
        self.text = text
        self.done = done
    }

    init?(line: String) {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        for (prefix, done) in [("- [ ] ", false), ("- [x] ", true), ("- [X] ", true), ("* [ ] ", false), ("* [x] ", true)]
        where trimmed.hasPrefix(prefix) {
            self.init(text: String(trimmed.dropFirst(prefix.count)), done: done)
            return
        }
        return nil
    }

    var line: String { "- [\(done ? "x" : " ")] \(text.replacingOccurrences(of: "\n", with: " "))" }

    static func parse(_ content: String) -> [TaskLine] {
        content.components(separatedBy: .newlines).compactMap(TaskLine.init(line:))
    }

    static func file(_ tasks: [TaskLine]) -> String {
        (["# Tâches", ""] + tasks.map(\.line)).joined(separator: "\n") + "\n"
    }
}
