import AppKit
import SwiftUI

// Schémas, graphiques et tableaux dans les diapos : le même dessin que dans les réponses de l'IA, agrandi à la
// place disponible, et dévoilé pas à pas si on le souhaite.

/// Un morceau de diapo, dans l'ordre d'affichage.
enum SlideBlock {
    case text(String, indent: Int, marker: String?)
    case heading(String)
    case code([String])
    case visual(Visual, code: String)
    case table(AnswerTable)
    case gap

    var isFigure: Bool {
        switch self {
        case .visual, .table: return true
        default: return false
        }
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
            // Un tableau : sa ligne de titres, la ligne de tirets, puis tout ce qui a une barre verticale.
            if trimmed.contains("|") {
                let rows = lines[(i - 1)...].prefix { $0.contains("|") }
                if rows.count > 1, let table = AnswerTable(markdown: Array(rows)) {
                    result.append(.table(table))
                    i += rows.count - 1
                    continue
                }
            }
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
        let code = lines.joined(separator: "\n")
        if language == "mermaid", let visual = Visual.parse(code) { return .visual(visual, code: code) }
        return .code(lines)
    }

    /// Clics nécessaires pour tout dévoiler ; 1 quand rien ne se dévoile.
    var steps: Int {
        blocks.reduce(1) { if case .visual(let v, _) = $1 { return $0 + v.steps - 1 } else { return $0 } }
    }

    /// Ce qui se lit sur la diapo, sans le code des schémas ni les tableaux.
    var spokenLines: [String] {
        blocks.compactMap {
            switch $0 {
            case .text(let text, _, _), .heading(let text): return text
            default: return nil
            }
        }
    }
}

extension AnswerTable {
    /// Un tableau Markdown ; nil si les lignes n'en forment pas un.
    init?(markdown lines: [String]) {
        guard let piece = Self.split(lines.joined(separator: "\n")).first, let rows = piece.table, !rows.isEmpty else { return nil }
        let styled = rows.map { $0.map { cell -> AttributedString in
            (try? AttributedString(markdown: cell, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(cell)
        } }
        self.init(head: styled[0], rows: Array(styled.dropFirst()), sides: piece.sides,
                  plain: styled.map { $0.map { String($0.characters) }.joined(separator: "\t") }.joined(separator: "\n"))
    }
}

/// Un schéma ou un tableau à la taille de la diapo. Il est dessiné en image, assez fine pour l'écran :
/// textes et traits restent nets une fois agrandis.
struct SlideFigure: View {
    enum Content { case visual(Visual, code: String), table(AnswerTable) }
    let content: Content
    let unit: CGFloat
    /// Étape affichée (toutes par défaut).
    var step = Int.max
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        GeometryReader { geo in
            let shown = min(step, steps)
            ZStack {
                // L'étape d'avant reste dessous : la nouvelle apparaît en fondu par-dessus.
                if shown > 1 { picture(shown - 1, geo.size) }
                picture(shown, geo.size).id(shown).transition(.opacity)
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .frame(minHeight: unit * 7)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
    }

    private var steps: Int { if case .visual(let v, _) = content { return v.steps } else { return 1 } }

    private var label: String {
        switch content {
        case .visual(let v, _): return v.title.isEmpty ? v.kind : v.kind + " : " + v.title
        case .table(let t): return String(localized: "Tableau") + " : " + t.plain.replacingOccurrences(of: "\t", with: ", ")
        }
    }

    @ViewBuilder private func picture(_ step: Int, _ slot: CGSize) -> some View {
        if let image = Self.image(content, step: step, slot: slot, unit: unit, density: displayScale) {
            Image(decorative: image.picture, scale: 1).resizable().interpolation(.high).frame(width: image.size.width, height: image.size.height)
        }
    }

    private final class Drawn { let picture: CGImage, size: CGSize; init(_ p: CGImage, _ s: CGSize) { picture = p; size = s } }
    private static let cache: NSCache<NSString, Drawn> = { let c = NSCache<NSString, Drawn>(); c.countLimit = 40; return c }()

    @MainActor private static func image(_ content: Content, step: Int, slot: CGSize, unit: CGFloat, density: CGFloat) -> Drawn? {
        guard slot.width > 40, slot.height > 40 else { return nil }
        let key: String
        switch content {
        case .visual(_, let code): key = code
        case .table(let table): key = table.plain
        }
        let id = "\(step)|\(Int(slot.width))x\(Int(slot.height))|\(density)|\(key)" as NSString
        if let known = cache.object(forKey: id) { return known }
        let view = natural(content, step: step, slot: slot).environment(\.colorScheme, .dark)
        let size = NSHostingController(rootView: view).sizeThatFits(in: CGSize(width: 10_000, height: 10_000))
        guard size.width > 1, size.height > 1 else { return nil }
        // Jamais plus gros que les puces de la diapo.
        let scale = min(slot.width / size.width, slot.height / size.height, unit * 1.35 / 12.5)
        let renderer = ImageRenderer(content: view)
        renderer.scale = max(1, scale * density)
        guard let picture = renderer.cgImage else { return nil }
        let drawn = Drawn(picture, CGSize(width: size.width * scale, height: size.height * scale))
        cache.setObject(drawn, forKey: id)
        return drawn
    }

    private static func widest(_ texts: [String], _ limit: CGFloat) -> CGFloat {
        texts.map { InkLabel($0, points: 13, weight: .semibold, width: limit).size.width }.max() ?? 0
    }

    /// Le dessin à sa taille d'origine, dans des proportions proches de celles de la place libre.
    @MainActor @ViewBuilder private static func natural(_ content: Content, step: Int, slot: CGSize) -> some View {
        switch content {
        case .visual(let visual, _):
            switch visual {
            case .flow(let c): VisualFigure(visual: visual, width: FlowLayout(c).size.width, step: step).fixedSize()
            case .sequence(let c): VisualFigure(visual: visual, width: SequenceLayout(c).size.width, step: step).fixedSize()
            // Peu de hauteur au départ : une fois agrandi, le texte se lit du fond de la salle.
            case .chart(let c): DataChartFigure(chart: c, plotHeight: 150).frame(width: min(760, max(380, 200 * slot.width / slot.height))).fixedSize()
            case .pie(let c): VisualFigure(visual: visual, width: 290 + widest(c.slices.map(\.name), 180)).fixedSize()
            case .timeline(let c): VisualFigure(visual: visual, width: 150 + widest(c.entries.flatMap(\.events) + c.entries.compactMap(\.section), 380), step: step).fixedSize()
            }
        case .table(let table):
            AnswerTableView(table: table, whole: true).frame(width: min(1000, CGFloat(max(2, table.head.count)) * 180)).fixedSize()
        }
    }
}

extension Visual {
    /// Étapes de dévoilement : un rang d'organigramme, un message, une date. Un graphique s'affiche d'un coup.
    var steps: Int {
        switch self {
        case .flow(let c): return max(1, (FlowLayout(c).ranks.max() ?? 0) + 1)
        case .sequence(let c): return max(1, SequenceLayout(c).steps)
        case .timeline(let c): return c.entries.count
        case .chart, .pie: return 1
        }
    }

    /// Plus haut que large : à côté du texte plutôt que dessous.
    var standsUp: Bool {
        switch self {
        case .flow(let c): let s = FlowLayout(c).size; return s.width < s.height * 1.25
        case .sequence(let c): let s = SequenceLayout(c).size; return s.width < s.height * 1.25
        case .pie, .timeline: return true
        case .chart: return false
        }
    }
}
