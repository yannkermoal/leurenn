import SwiftUI

// Diapos : découpage du Markdown et dessin. Fichier commun au Mac et à l'iPhone, qui affichent les mêmes diapos.

/// Une diapo : un titre, des lignes Markdown, et les notes de l'orateur (lignes « Note : … », jamais affichées).
struct Slide: Equatable {
    var title: String?
    var lines: [String]
    var notes: [String]

    var isTitleOnly: Bool { lines.allSatisfy { $0.trimmingCharacters(in: .whitespaces).isEmpty } }
}

enum SlideParser {
    /// Découpe un texte Markdown en diapos : à chaque ligne « --- » s'il y en a, sinon à chaque titre « # » ou « ## ».
    static func parse(_ markdown: String) -> [Slide] {
        let lines = markdown.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        // Un « --- » dans un bloc de code (l'en-tête d'un schéma) ne coupe pas les diapos.
        var inCode = false
        let bySeparator = lines.contains {
            if $0.trimmingCharacters(in: .whitespaces).hasPrefix("```") { inCode.toggle() }
            return !inCode && isSeparator($0)
        }
        inCode = false
        var chunks: [[String]] = [[]]
        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") { inCode.toggle() }
            if !inCode {
                if bySeparator, isSeparator(line) { chunks.append([]); continue }
                if !bySeparator, headingLevel(trimmed).map({ $0 <= 2 }) == true, chunks[chunks.count - 1].contains(where: hasText) {
                    chunks.append([])
                }
            }
            chunks[chunks.count - 1].append(line)
        }
        return chunks.compactMap { slide(from: $0) }
    }

    private static func slide(from chunk: [String]) -> Slide? {
        var title: String?
        var body: [String] = []
        var notes: [String] = []
        var inCode = false
        for line in chunk {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") { inCode.toggle() }
            if !inCode, title == nil, body.allSatisfy({ !hasText($0) }), let level = headingLevel(trimmed), level <= 2 {
                title = String(trimmed.drop { $0 == "#" }).trimmingCharacters(in: .whitespaces)
                continue
            }
            if !inCode, let note = speakerNote(trimmed) { notes.append(note); continue }
            body.append(line)
        }
        // Lignes vides en tête et en fin retirées.
        while let first = body.first, !hasText(first) { body.removeFirst() }
        while let last = body.last, !hasText(last) { body.removeLast() }
        guard title != nil || !body.isEmpty else { return nil }
        return Slide(title: title, lines: body, notes: notes)
    }

    static func isSeparator(_ line: String) -> Bool {
        let t = line.trimmingCharacters(in: .whitespaces)
        return t.count >= 3 && t.allSatisfy { $0 == "-" }
    }

    static func headingLevel(_ trimmed: String) -> Int? {
        let hashes = trimmed.prefix { $0 == "#" }.count
        guard hashes > 0, hashes <= 6, trimmed.dropFirst(hashes).first == " " else { return nil }
        return hashes
    }

    /// « Note : texte », « Notes: texte » ou « % texte » : pour l'orateur seulement.
    static func speakerNote(_ trimmed: String) -> String? {
        if trimmed.hasPrefix("% ") { return String(trimmed.dropFirst(2)) }
        let lower = trimmed.lowercased()
        for prefix in ["notes :", "notes:", "note :", "note:"] where lower.hasPrefix(prefix) {
            return trimmed.dropFirst(prefix.count).trimmingCharacters(in: .whitespaces)
        }
        return nil
    }

    private static func hasText(_ line: String) -> Bool { !line.trimmingCharacters(in: .whitespaces).isEmpty }
}

/// Fond sombre des diapos, avec deux lueurs discrètes. `reach` : portée des lueurs, à réduire pour une petite diapo.
struct SlideBackground: View {
    var reach: CGFloat = 900

    var body: some View {
        ZStack {
            Color(red: 0.035, green: 0.035, blue: 0.06)
            RadialGradient(colors: [Nacre.glow.opacity(0.16), .clear],
                           center: .topLeading, startRadius: 0, endRadius: reach)
            RadialGradient(colors: [Nacre.cyan.opacity(0.08), .clear],
                           center: .bottomTrailing, startRadius: 0, endRadius: reach * 8 / 9)
        }
    }
}

/// Un morceau de diapo, dans l'ordre d'affichage.
enum SlideBlock {
    case text(String, indent: Int, marker: String?)
    case heading(String)
    case code([String])
    case gap
    #if os(macOS)
    case visual(Visual, code: String)
    case table(AnswerTable)
    #endif

    /// Un schéma ou un tableau : il prend la place disponible.
    var isFigure: Bool {
        #if os(macOS)
        switch self {
        case .visual, .table: return true
        default: return false
        }
        #else
        return false
        #endif
    }
}

extension Slide {
    /// Lignes regroupées en blocs : puces, sous-titres, code, schémas, tableaux, paragraphes.
    var blocks: [SlideBlock] {
        var result: [SlideBlock] = []
        var code: [String]?, language = "", i = 0
        while i < lines.count {
            let line = lines[i], trimmed = line.trimmingCharacters(in: .whitespaces)
            i += 1
            if trimmed.hasPrefix("```") {
                if let lines = code { result.append(Self.fenced(lines, language)); code = nil }
                else { code = []; language = trimmed.drop { $0 == "`" }.trimmingCharacters(in: .whitespaces).lowercased() }
                continue
            }
            if code != nil { code?.append(line); continue }
            if trimmed.isEmpty {
                if case .gap = result.last {} else if !result.isEmpty { result.append(.gap) }
                continue
            }
            #if os(macOS)
            // Un tableau : sa ligne de titres, la ligne de tirets, puis tout ce qui a une barre verticale.
            if trimmed.contains("|") {
                let rows = lines[(i - 1)...].prefix { $0.contains("|") }
                if rows.count > 1, let table = AnswerTable(markdown: Array(rows)) {
                    result.append(.table(table))
                    i += rows.count - 1
                    continue
                }
            }
            #endif
            let indent = (line.prefix { $0 == " " || $0 == "\t" }.reduce(0) { $0 + ($1 == "\t" ? 4 : 1) }) / 2
            if SlideParser.headingLevel(trimmed) != nil {
                result.append(.heading(String(trimmed.drop { $0 == "#" }).trimmingCharacters(in: .whitespaces)))
            } else if trimmed.hasPrefix("- [ ] ") || trimmed.hasPrefix("* [ ] ") {
                result.append(.text(String(trimmed.dropFirst(6)), indent: indent, marker: "○"))
            } else if trimmed.lowercased().hasPrefix("- [x] ") || trimmed.lowercased().hasPrefix("* [x] ") {
                result.append(.text(String(trimmed.dropFirst(6)), indent: indent, marker: "✓"))
            } else if let first = trimmed.first, "-*+•".contains(first), trimmed.dropFirst().first == " " {
                result.append(.text(String(trimmed.dropFirst(2)), indent: indent, marker: "•"))
            } else if let dot = trimmed.firstIndex(where: { $0 == "." || $0 == ")" }),
                      trimmed[..<dot].allSatisfy(\.isNumber), !trimmed[..<dot].isEmpty,
                      trimmed[trimmed.index(after: dot)...].first == " " {
                result.append(.text(String(trimmed[trimmed.index(dot, offsetBy: 2)...]), indent: indent,
                                    marker: String(trimmed[...dot])))
            } else if trimmed.hasPrefix("> ") {
                result.append(.text(String(trimmed.dropFirst(2)), indent: indent, marker: "❝"))
            } else {
                result.append(.text(trimmed, indent: indent, marker: nil))
            }
        }
        if let lines = code { result.append(Self.fenced(lines, language)) }
        return result
    }

    private static func fenced(_ lines: [String], _ language: String) -> SlideBlock {
        guard language == "mermaid" else { return .code(lines) }
        #if os(macOS)
        let code = lines.joined(separator: "\n")
        return Visual.parse(code).map { .visual($0, code: code) } ?? .code(lines)
        #else
        // L'iPhone ne dessine pas les schémas : il le dit, plutôt que d'en montrer le code.
        return .text(String(localized: "Schéma, visible sur le Mac"), indent: 0, marker: "◇")
        #endif
    }
}

/// Le contenu d'une diapo ; `unit` donne l'échelle (une fraction de la hauteur de l'écran), `step` l'étape des schémas dévoilés.
struct SlideView: View {
    let slide: Slide
    let unit: CGFloat
    let step: Int
    private let blocks: [SlideBlock]

    init(slide: Slide, unit: CGFloat, step: Int = .max) {
        self.slide = slide
        self.unit = unit
        self.step = step
        blocks = slide.blocks
    }

    var body: some View {
        if slide.isTitleOnly {
            VStack(spacing: unit * 0.8) {
                Text(inline(slide.title ?? ""))
                    .font(.system(size: unit * 3.2, weight: .bold, design: .rounded))
                    .multilineTextAlignment(.center)
                Capsule().fill(LinearGradient(colors: Nacre.spectrumColors, startPoint: .leading, endPoint: .trailing))
                    .frame(width: unit * 5, height: unit * 0.18)
            }
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            VStack(alignment: .leading, spacing: unit * 0.55) {
                if let title = slide.title {
                    Text(inline(title))
                        .font(.system(size: unit * 2.1, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                        .padding(.bottom, unit * 0.6)
                }
                if let beside {
                    HStack(alignment: .top, spacing: unit * 1.6) {
                        VStack(alignment: .leading, spacing: unit * 0.55) { list(beside.text) }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        blockView(beside.figure).frame(maxWidth: .infinity)
                    }
                } else {
                    list(blocks)
                    if !blocks.contains(where: \.isFigure) { Spacer(minLength: 0) }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .minimumScaleFactor(0.5)
        }
    }

    private func list(_ blocks: [SlideBlock]) -> some View {
        ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in blockView(block) }
    }

    /// Un seul schéma, plus haut que large, avec du texte : ils se mettent côte à côte.
    private var beside: (text: [SlideBlock], figure: SlideBlock)? {
        #if os(macOS)
        guard blocks.filter(\.isFigure).count == 1, let place = blocks.firstIndex(where: \.isFigure),
              case .visual(let visual, _) = blocks[place], visual.standsUp else { return nil }
        var text = blocks
        text.remove(at: place)
        guard text.contains(where: { if case .gap = $0 { return false } else { return true } }) else { return nil }
        return (text, blocks[place])
        #else
        return nil
        #endif
    }

    #if os(macOS)
    /// Plusieurs schémas se dévoilent l'un après l'autre.
    private func reveal(of code: String) -> Int {
        var left = step
        for case .visual(let visual, let other) in blocks {
            if other == code { return max(1, left) }
            left -= visual.steps - 1
        }
        return .max
    }
    #endif

    @ViewBuilder
    func blockView(_ block: SlideBlock) -> some View {
        switch block {
        #if os(macOS)
        case .visual(let visual, let code):
            SlideFigure(content: .visual(visual, code: code), unit: unit, step: reveal(of: code))
        case .table(let table):
            SlideFigure(content: .table(table), unit: unit)
        #endif
        case .gap:
            Color.clear.frame(height: unit * 0.4)
        case .heading(let text):
            Text(inline(text))
                .font(.system(size: unit * 1.35, weight: .semibold, design: .rounded))
                .foregroundStyle(Nacre.cyan.opacity(0.9))
                .padding(.top, unit * 0.3)
        case .code(let lines):
            Text(lines.joined(separator: "\n"))
                .font(.system(size: unit * 0.95, design: .monospaced))
                .foregroundStyle(Color.white.opacity(0.88))
                .padding(unit * 0.8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: unit * 0.5, style: .continuous).fill(Color.white.opacity(0.06)))
                .overlay(RoundedRectangle(cornerRadius: unit * 0.5, style: .continuous).stroke(Color.white.opacity(0.08)))
        case .text(let text, let indent, let marker):
            HStack(alignment: .firstTextBaseline, spacing: unit * 0.55) {
                if let marker {
                    Text(marker)
                        .font(.system(size: unit * (marker.count > 1 ? 1.1 : 1.2), weight: .semibold, design: .rounded))
                        .foregroundStyle(Nacre.glow)
                        .frame(minWidth: unit * 0.9, alignment: .leading)
                }
                Text(inline(text))
                    .font(.system(size: unit * (indent > 0 ? 1.1 : 1.3), weight: .regular))
                    .foregroundStyle(Color.white.opacity(indent > 0 ? 0.72 : 0.9))
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.leading, CGFloat(indent) * unit * 1.6)
        }
    }

    /// Gras, italique, code et liens Markdown dans une ligne.
    func inline(_ text: String) -> AttributedString {
        (try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
            ?? AttributedString(text)
    }
}
