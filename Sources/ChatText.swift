import AppKit
import SwiftUI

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

struct ChatTextView: View {
    let raw: String
    var streaming = false
    /// Largeur disponible, pour les schémas.
    let width: CGFloat

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            ForEach(Array(ChatText.blocks(raw, streaming: streaming).enumerated()), id: \.offset) { _, block in
                switch block {
                case .heading(let level, let text):
                    words(text).font(Nacre.display(level == 1 ? 20 : level == 2 ? 17 : 14.5, .semibold)).padding(.top, 5)
                        .accessibilityAddTraits(.isHeader)
                case .paragraph(let text): words(text).font(.system(size: 14))
                case .item(let level, let mark, let text):
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(mark).font(.system(size: 14, weight: mark == "•" ? .bold : .medium)).monospacedDigit()
                            .foregroundStyle(Color.white.opacity(0.55)).frame(minWidth: 16, alignment: .trailing)
                        words(text).font(.system(size: 14))
                    }
                    .padding(.leading, CGFloat(level) * 20)
                    .padding(.bottom, -4)
                case .quote(let text):
                    words(text).font(.system(size: 14)).foregroundStyle(Color.white.opacity(0.72)).padding(.leading, 14)
                        .overlay(alignment: .leading) { Capsule().fill(Color.white.opacity(0.25)).frame(width: 2.5) }
                case .rule: Rectangle().fill(Color.white.opacity(0.1)).frame(height: 1).padding(.vertical, 4)
                case .code(let language, let code): ChatCode(language: language, code: code).padding(.top, 4)
                case .drawn(let drawn): self.drawn(drawn).padding(.top, 4)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func words(_ text: String) -> some View {
        Text(ChatText.inline(text)).lineSpacing(4).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private func drawn(_ block: ClaudeRender.Block) -> some View {
        switch block {
        case .visual(let visual, let code): VisualCard(visual: visual, code: code, width: width - 28)
        case .table(let table): AnswerTableView(table: table)
        case .weather(let query): WeatherCard(query: query)
        case .pending(let text):
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text(text).font(.system(size: 12.5)).foregroundStyle(.secondary)
            }
        case .prose(let text): Text(text).font(.system(size: 14)).textSelection(.enabled)
        case .code(let code): ChatCode(language: "", code: code)
        }
    }
}

private struct ChatCode: View {
    let language: String
    let code: String

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(verbatim: language.isEmpty ? "Code" : language).font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
                Spacer()
                ChatTool(icon: "doc.on.doc", help: String(localized: "Copier le code")) { LauncherAction.copy(code, title: String(localized: "Code copié")) }
            }
            .padding(.leading, 14).padding(.trailing, 6).padding(.vertical, 4)
            .background(Color.white.opacity(0.05))
            ScrollView(.horizontal) {
                Text(verbatim: code).font(.system(size: 12.5, design: .monospaced)).lineSpacing(2).textSelection(.enabled)
                    .fixedSize().padding(14)
            }
        }
        .background(Color.black.opacity(0.38))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.white.opacity(0.09)))
    }
}

/// Petit bouton rond : copier, refaire, épingler…
struct ChatTool: View {
    let icon: String
    let help: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 12, weight: .medium)).foregroundStyle(Color.white.opacity(0.72))
                .frame(width: 28, height: 28).contentShape(Circle())
        }
        .buttonStyle(.plain).nacreHover(Circle()).named(help)
    }
}
