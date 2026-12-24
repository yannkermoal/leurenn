import SwiftUI

/// La couleur du code : commentaires, textes, nombres et mots-clés, pour les langages courants.
enum CodePaint {
    private final class Box { let value: AttributedString; init(_ value: AttributedString) { self.value = value } }
    private static let known: NSCache<NSString, Box> = { let c = NSCache<NSString, Box>(); c.countLimit = 200; return c }()

    private static let words = """
        abstract actor and as assert async await base bool boolean break byte case catch char class const constructor continue def default defer del delete \
        do double elif else end enum except export extends extension extern false final finally float fn for foreach from func function get go guard if impl \
        implements import in init inout instanceof int interface internal is lambda let long loop match mod module mut namespace new nil none not null \
        number object of open operator or override package pass private protected protocol pub public raise readonly record ref require return self set \
        short sizeof static string struct super switch then this throw throws trait true try type typealias typedef typeof union unsafe use using val var \
        virtual void when where while with yield \
        select insert update delete create table alter drop from where join left right inner outer on group by order having limit values into set as distinct \
        echo fi done esac local
        """
    private static let keywords = Set(words.split(separator: " ").map(String.init))
    /// Langages où « # » ouvre un commentaire.
    private static let hashed: Set<String> = ["python", "py", "ruby", "rb", "bash", "sh", "zsh", "shell", "yaml", "yml", "toml", "r", "perl", "dockerfile", "makefile", "ini", "elixir"]
    private static let plain: Set<String> = ["", "text", "txt", "plaintext", "markdown", "md", "output", "console", "csv", "log"]

    static let comment = Color.white.opacity(0.45)
    static let string = Color(red: 0.70, green: 0.90, blue: 0.66)
    static let number = Color(red: 1.00, green: 0.80, blue: 0.55)
    static let keyword = Color(red: 0.78, green: 0.68, blue: 1.00)

    static func paint(_ code: String, language: String) -> AttributedString {
        let language = language.lowercased()
        guard !plain.contains(language), code.utf8.count < 30_000 else { return AttributedString(code) }
        let key = "\(language)|\(code)" as NSString
        if let box = known.object(forKey: key) { return box.value }
        let value = pieces(code, language: language).reduce(into: AttributedString()) { out, piece in
            var part = AttributedString(piece.text)
            part.foregroundColor = piece.color
            out += part
        }
        known.setObject(Box(value), forKey: key)
        return value
    }

    /// Le code coupé là où sa couleur change ; nil : la couleur du texte.
    static func pieces(_ code: String, language: String) -> [(text: String, color: Color?)] {
        let hash = hashed.contains(language), dashes = language == "sql" || language == "lua" || language == "haskell", markup = ["html", "xml", "svg", "vue"].contains(language)
        let all = Array(code)
        var out: [(text: String, color: Color?)] = [], rest = "", at = 0
        func add(_ text: String, _ color: Color?) {
            guard let color else { rest += text; return }
            if !rest.isEmpty { out.append((rest, nil)); rest = "" }
            out.append((text, color))
        }
        func starts(_ mark: String) -> Bool {
            let mark = Array(mark)
            return at + mark.count <= all.count && all[at..<(at + mark.count)].elementsEqual(mark)
        }
        /// Jusqu'à ce repère compris, ou la fin.
        func until(_ mark: String, from: Int) -> Int {
            let mark = Array(mark)
            var place = from
            while place < all.count {
                if place + mark.count <= all.count, all[place..<(place + mark.count)].elementsEqual(mark) { return place + mark.count }
                place += 1
            }
            return all.count
        }
        while at < all.count {
            let c = all[at]
            if starts("/*") { let end = until("*/", from: at + 2); add(String(all[at..<end]), comment); at = end; continue }
            if markup, starts("<!--") { let end = until("-->", from: at + 4); add(String(all[at..<end]), comment); at = end; continue }
            if markup, c == "<", at + 1 < all.count, all[at + 1].isLetter || all[at + 1] == "/" {
                var end = at + 2
                while end < all.count, all[end].isLetter || all[end].isNumber || all[end] == "-" { end += 1 }
                add(String(all[at..<end]), keyword)
                at = end
                continue
            }
            // « https:// » n'est pas un commentaire.
            if (starts("//") && !hash && (at == 0 || all[at - 1] != ":")) || (hash && c == "#" && (at == 0 || all[at - 1].isWhitespace)) || (dashes && starts("--")) {
                var end = at
                while end < all.count, !all[end].isNewline { end += 1 }
                add(String(all[at..<end]), comment)
                at = end
                continue
            }
            // Dans une page, l'apostrophe est le plus souvent celle du texte.
            if c == "\"" || c == "`" || (c == "'" && !markup) {
                let long = String(repeating: c, count: 3)
                var end = at + 1
                if starts(long) { end = until(long, from: at + 3) } else {
                    while end < all.count, all[end] != c, c == "`" || !all[end].isNewline { end += all[end] == "\\" ? 2 : 1 }
                    end = min(all.count, end < all.count && all[end] == c ? end + 1 : end)
                }
                add(String(all[at..<end]), string)
                at = end
                continue
            }
            if c.isLetter || c == "_" || c == "@" || c == "$" {
                var end = at + 1
                while end < all.count, all[end].isLetter || all[end].isNumber || all[end] == "_" { end += 1 }
                let word = String(all[at..<end])
                add(word, !markup && (keywords.contains(word) || language == "sql" && keywords.contains(word.lowercased())) ? keyword : nil)
                at = end
                continue
            }
            if c.isNumber {
                var end = at + 1
                while end < all.count, all[end].isNumber || all[end].isLetter || (all[end] == "." && end + 1 < all.count && all[end + 1].isNumber) || all[end] == "_" { end += 1 }
                add(String(all[at..<end]), number)
                at = end
                continue
            }
            add(String(c), nil)
            at += 1
        }
        if !rest.isEmpty { out.append((rest, nil)) }
        return out
    }
}
