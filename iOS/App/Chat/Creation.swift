import Foundation

/// Ce que Claude fabrique dans une réponse et qui s'ouvre en grand : une page interactive, un dessin ou un document.
struct Creation: Equatable, Identifiable {
    enum Kind: String { case page, drawing, document }

    var kind: Kind
    var title: String
    var code: String
    var id: String { "\(kind.rawValue)|\(title)|\(code.hashValue)" }

    /// Un court extrait de code reste du code ; un document ne vaut une carte que s'il est long.
    init?(language: String, code: String) {
        let start = code.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        switch language.lowercased() {
        case "html" where start.hasPrefix("<!doctype") || start.hasPrefix("<html"):
            kind = .page
            title = Self.tag("title", in: code) ?? String(localized: "Page interactive")
        case "svg", "xml", "html":
            guard start.contains("<svg"), start.contains("</svg>") else { return nil }
            kind = .drawing
            title = Self.tag("title", in: code) ?? String(localized: "Dessin")
        case "markdown", "md":
            let lines = code.split(separator: "\n")
            guard lines.count >= 8 else { return nil }
            kind = .document
            let head = lines.first { $0.hasPrefix("#") }?.drop { $0 == "#" }.trimmingCharacters(in: .whitespaces) ?? ""
            title = head.isEmpty ? String(localized: "Document") : MarkdownText.plain(head)
        default: return nil
        }
        self.code = code
    }

    private static func tag(_ name: String, in code: String) -> String? {
        guard let from = code.range(of: "<\(name)[^>]*>", options: [.regularExpression, .caseInsensitive]),
              let to = code.range(of: "</\(name)>", options: .caseInsensitive, range: from.upperBound..<code.endIndex) else { return nil }
        let text = code[from.upperBound..<to.lowerBound].replacing("&amp;", with: "&").trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : String(text.prefix(80))
    }

    var lines: Int { code.split(separator: "\n", omittingEmptySubsequences: false).count }

    var icon: String {
        switch kind {
        case .page: "macwindow"
        case .drawing: "scribble.variable"
        case .document: "doc.richtext"
        }
    }
    var kindName: String {
        switch kind {
        case .page: String(localized: "Page interactive")
        case .drawing: String(localized: "Dessin")
        case .document: String(localized: "Document")
        }
    }
    var fileExtension: String {
        switch kind {
        case .page: "html"
        case .drawing: "svg"
        case .document: "md"
        }
    }

    /// Un fichier à partager ou à ouvrir dans une autre app.
    func file() throws -> URL {
        let name = title.replacing("/", with: "-").replacing(":", with: "-").prefix(60)
        let url = URL.temporaryDirectory.appending(path: name + "." + fileExtension)
        try code.write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    /// La page telle qu'on l'affiche : à la largeur du téléphone, un dessin centré sur fond clair.
    var page: String {
        let view = "<meta name=\"viewport\" content=\"width=device-width, initial-scale=1, viewport-fit=cover\">"
        switch kind {
        case .drawing:
            return "<!doctype html><html><head><meta charset=\"utf-8\">\(view)<style>html,body{height:100%;margin:0;background:#fff}body{display:flex;align-items:center;justify-content:center;padding:16px;box-sizing:border-box}svg{max-width:100%;max-height:100%;height:auto}</style></head><body>\(code)</body></html>"
        case .page, .document:
            guard !code.contains("name=\"viewport\""), !code.contains("name='viewport'") else { return code }
            guard let head = code.range(of: "<head[^>]*>", options: [.regularExpression, .caseInsensitive]) else { return view + code }
            return code.replacingCharacters(in: head.upperBound..<head.upperBound, with: view)
        }
    }

    /// Celles d'une réponse, dans l'ordre.
    static func all(in raw: String) -> [Creation] {
        guard raw.contains("```") else { return [] }
        return ChatText.blocks(ClaudeRender.unmarked(raw)).compactMap { if case .code(let language, let code) = $0 { Creation(language: language, code: code) } else { nil } }
    }

    /// Les versions successives d'une création dans une discussion : même genre, même titre.
    static func versions(of creation: Creation, in messages: [ChatMessage]) -> [Creation] {
        var out: [Creation] = []
        for message in messages where message.role == .assistant {
            for other in all(in: message.text) where other.kind == creation.kind && other.title == creation.title && out.last != other { out.append(other) }
        }
        return out
    }
}
