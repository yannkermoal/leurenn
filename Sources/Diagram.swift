#if canImport(AppKit)
import AppKit
#else
import UIKit
#endif
import SwiftUI

// Schémas des réponses de l'IA. L'IA écrit du Mermaid ; il est lu et dessiné ici, sans page Web ni moteur
// JavaScript : organigrammes, états, cartes mentales, séquences, frises et graphiques (voir DataChart.swift).
// Fichier commun au Mac et à l'iPhone.

// MARK: - Ce qui se dessine

enum Visual {
    case flow(FlowChart), sequence(SequenceChart), chart(DataChart), pie(PieChart), timeline(TimelineChart)

    private final class Box { let value: Visual?; init(_ value: Visual?) { self.value = value } }
    private static let cache = NSCache<NSString, Box>()

    /// Lit un bloc Mermaid ; nil si ce type de schéma n'est pas pris en charge (le code s'affiche alors tel quel).
    static func parse(_ code: String) -> Visual? {
        if let known = cache.object(forKey: code as NSString) { return known.value }
        let visual = read(code)
        cache.setObject(Box(visual), forKey: code as NSString)
        return visual
    }

    private static func read(_ code: String) -> Visual? {
        var lines = code.components(separatedBy: "\n").filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("%%") }
        while let first = lines.first, first.trimmingCharacters(in: .whitespaces).isEmpty { lines.removeFirst() }
        // En-tête « --- … --- » : seul le titre sert.
        var title = ""
        if lines.first?.trimmingCharacters(in: .whitespaces) == "---", let end = lines.dropFirst().firstIndex(where: { $0.trimmingCharacters(in: .whitespaces) == "---" }) {
            for line in lines[1..<end] where line.trimmingCharacters(in: .whitespaces).hasPrefix("title:") {
                title = Mermaid.clean(String(line.trimmingCharacters(in: .whitespaces).dropFirst(6)))
            }
            lines.removeSubrange(0...end)
            while let first = lines.first, first.trimmingCharacters(in: .whitespaces).isEmpty { lines.removeFirst() }
        }
        guard let head = lines.first?.trimmingCharacters(in: .whitespaces) else { return nil }
        let body = Array(lines.dropFirst())
        let word = head.prefix { !$0.isWhitespace && $0 != ";" }.lowercased()
        switch word {
        case "graph", "flowchart":
            return FlowChart.flow(head: head, body: body, title: title).map(Visual.flow)
        case "statediagram", "statediagram-v2":
            return FlowChart.states(body, title: title).map(Visual.flow)
        case "mindmap":
            return FlowChart.mindmap(body, title: title).map(Visual.flow)
        case "sequencediagram":
            return SequenceChart(body, title: title).map(Visual.sequence)
        case "pie":
            return PieChart(head: head, body: body, title: title).map(Visual.pie)
        case "xychart-beta", "xychart":
            return DataChart(head: head, body: body, title: title).map(Visual.chart)
        case "timeline":
            return TimelineChart(body, title: title).map(Visual.timeline)
        default:
            return nil
        }
    }

    var title: String {
        switch self {
        case .flow(let c): return c.title
        case .sequence(let c): return c.title
        case .chart(let c): return c.title
        case .pie(let c): return c.title
        case .timeline(let c): return c.title
        }
    }

    var icon: String {
        switch self {
        case .flow: return "point.3.connected.trianglepath.dotted"
        case .sequence: return "arrow.left.arrow.right"
        case .chart(let c): return c.series.contains { $0.isLine } ? "chart.xyaxis.line" : "chart.bar.fill"
        case .pie: return "chart.pie.fill"
        case .timeline: return "calendar.day.timeline.left"
        }
    }

    var kind: String {
        switch self {
        case .flow, .sequence: return String(localized: "Schéma")
        case .chart, .pie: return String(localized: "Graphique")
        case .timeline: return String(localized: "Frise")
        }
    }
}

/// Petits outils de lecture et de mesure.
enum Mermaid {
    /// Texte d'une étiquette : guillemets, balises et mise en forme retirés.
    static func clean(_ raw: String) -> String {
        var text = raw.trimmingCharacters(in: .whitespaces)
        if text.count >= 2, let q = text.first, q == "\"" || q == "'", text.last == q { text = String(text.dropFirst().dropLast()) }
        text = text.replacingOccurrences(of: "(?i)<br\\s*/?>|\\\\n", with: "\n", options: .regularExpression)
            .replacingOccurrences(of: "</?[a-zA-Z][^>]*>|\\bfa[bsrl]?:fa-[a-z0-9-]+\\s*", with: "", options: .regularExpression)
            .replacingOccurrences(of: "[`*]{1,3}", with: "", options: .regularExpression)
        for (code, value) in ["#quot;": "\"", "&quot;": "\"", "#amp;": "&", "&amp;": "&", "&lt;": "<", "&gt;": ">", "#lt;": "<", "#gt;": ">", "#35;": "#", "#nbsp;": " ", "&nbsp;": " "] {
            text = text.replacingOccurrences(of: code, with: value)
        }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func groups(_ pattern: String, _ text: String) -> [String?]? {
        guard let regex = regex(pattern), let m = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) else { return nil }
        return (0..<m.numberOfRanges).map { Range(m.range(at: $0), in: text).map { String(text[$0]) } }
    }

    private static var known: [String: NSRegularExpression] = [:]
    private static let lock = NSLock()
    private static func regex(_ pattern: String) -> NSRegularExpression? {
        lock.lock(); defer { lock.unlock() }
        if let regex = known[pattern] { return regex }
        let regex = try? NSRegularExpression(pattern: pattern)
        known[pattern] = regex
        return regex
    }
}

#if canImport(AppKit)
typealias InkFont = NSFont
#else
typealias InkFont = UIFont
#endif

/// Un texte déjà découpé en lignes, avec sa place.
struct InkLabel {
    var lines: [String]
    var size: CGSize
    let points: CGFloat
    let weight: InkFont.Weight
    static let empty = InkLabel("", points: 12)

    init(_ text: String, points: CGFloat = 12.5, weight: InkFont.Weight = .medium, width: CGFloat = 170) {
        self.points = points
        self.weight = weight
        let font = InkFont.systemFont(ofSize: points, weight: weight)
        func measure(_ s: String) -> CGFloat { ceil((s as NSString).size(withAttributes: [.font: font]).width) }
        lines = []
        for paragraph in text.components(separatedBy: "\n") {
            var line = ""
            for var word in paragraph.split(separator: " ").map(String.init) {
                let longer = line.isEmpty ? word : line + " " + word
                if measure(longer) <= width { line = longer; continue }
                if !line.isEmpty { lines.append(line) }
                // Un mot plus large que la case (une adresse, un chemin) est coupé.
                while measure(word) > width, word.count > 4 {
                    var cut = word.count - 1
                    while cut > 1, measure(String(word.prefix(cut))) > width { cut -= 1 }
                    lines.append(String(word.prefix(cut)))
                    word = String(word.dropFirst(cut))
                }
                line = word
            }
            if !line.isEmpty { lines.append(line) }
        }
        let height = ceil(points * 1.28)
        size = CGSize(width: lines.map(measure).max() ?? 0, height: CGFloat(lines.count) * height)
    }

    var isEmpty: Bool { lines.isEmpty }

    /// `x` : 0 le texte part du point, 0,5 il est centré dessus, 1 il y finit.
    func draw(_ context: GraphicsContext, at center: CGPoint, x: CGFloat = 0.5, color: Color = .white) {
        let height = size.height / CGFloat(max(1, lines.count))
        for (i, line) in lines.enumerated() {
            let y = center.y - size.height / 2 + (CGFloat(i) + 0.5) * height
            context.draw(Text(line).font(.system(size: points, weight: Font.Weight(weight))).foregroundColor(color),
                         at: CGPoint(x: center.x, y: y), anchor: UnitPoint(x: x, y: 0.5))
        }
    }
}

private extension Font.Weight {
    init(_ weight: InkFont.Weight) {
        let w = weight.rawValue
        self = w >= InkFont.Weight.bold.rawValue ? .bold : w >= InkFont.Weight.semibold.rawValue ? .semibold : w >= InkFont.Weight.medium.rawValue ? .medium : .regular
    }
}

/// Encres des schémas, sur fond sombre.
enum Ink {
    static let surface = Color(red: 0.09, green: 0.09, blue: 0.11)
    static let text = Color.white.opacity(0.95)
    static let soft = Color.white.opacity(0.62)
    static let line = Color.white.opacity(0.42)
    static let grid = Color.white.opacity(0.10)
    /// Couleurs des séries, dans cet ordre, contrôlées pour le daltonisme sur ce fond.
    static let series: [Color] = [0x3987e5, 0xd95926, 0x199e70, 0xc98500, 0x9085e9, 0xd55181].map {
        Color(red: Double($0 >> 16) / 255, green: Double($0 >> 8 & 255) / 255, blue: Double($0 & 255) / 255)
    }
    static func rim(_ size: CGSize) -> GraphicsContext.Shading {
        .linearGradient(Gradient(colors: Nacre.spectrumColors.dropLast().map { $0.opacity(0.6) }),
                        startPoint: .zero, endPoint: CGPoint(x: size.width, y: size.height))
    }
}

// MARK: - Organigrammes, états et cartes mentales

struct FlowChart {
    enum Shape { case box, round, diamond, circle, store, hexagon, slant, start, end }
    struct Node { let id: String; var text: String; var shape: Shape = .box; var group: Int? }
    struct Edge { var from: Int; var to: Int; var text = ""; var dashed = false; var thick = false; var head = true; var tail = false }

    var title = ""
    var nodes: [Node] = []
    var edges: [Edge] = []
    var groups: [String] = []
    /// Sens de lecture : horizontal (LR, RL) ou vertical ; `flipped` pour RL et BT.
    var horizontal = false
    var flipped = false
    private var index: [String: Int] = [:]
    private var groupIDs: [String: Int] = [:]

    static let limit = 60

    private mutating func direction(_ word: String) {
        switch word.uppercased() {
        case "LR": horizontal = true; flipped = false
        case "RL": horizontal = true; flipped = true
        case "BT": horizontal = false; flipped = true
        default: horizontal = false; flipped = false
        }
    }

    @discardableResult
    private mutating func node(_ id: String, _ text: String? = nil, _ shape: Shape? = nil, group: Int?) -> Int {
        if let i = index[id] {
            if let text { nodes[i].text = text }
            if let shape { nodes[i].shape = shape }
            if nodes[i].group == nil { nodes[i].group = group }
            return i
        }
        nodes.append(Node(id: id, text: text ?? id, shape: shape ?? .box, group: group))
        index[id] = nodes.count - 1
        return nodes.count - 1
    }

    // MARK: Lecture

    static func flow(head: String, body: [String], title: String) -> FlowChart? {
        var chart = FlowChart()
        chart.title = title
        // « graph TD; A-->B; » : tout peut tenir sur la première ligne.
        let parts = head.split(separator: ";", maxSplits: 1).map(String.init)
        chart.direction(parts[0].split(separator: " ").dropFirst().first.map(String.init) ?? "TD")
        var stack: [Int] = []
        for line in (parts.count > 1 ? [parts[1]] : []) + body {
            for statement in split(line) {
                let text = statement.trimmingCharacters(in: .whitespaces)
                guard !text.isEmpty else { continue }
                let word = text.prefix { !$0.isWhitespace }.lowercased()
                if ["classdef", "class", "style", "linkstyle", "click", "acctitle:", "accdescr:"].contains(word) { continue }
                if word == "direction" { continue }
                if word == "subgraph" {
                    let rest = text.dropFirst(8).trimmingCharacters(in: .whitespaces)
                    let named = Mermaid.groups("^([^\\s\\[]+)\\s*\\[(.*)\\]$", rest)
                    chart.groups.append(Mermaid.clean(named?[2] ?? rest))
                    chart.groupIDs[named?[1] ?? Mermaid.clean(rest)] = chart.groups.count - 1
                    stack.append(chart.groups.count - 1)
                    continue
                }
                if word == "end" { _ = stack.popLast(); continue }
                guard chart.statement(text, group: stack.last) else { return nil }
            }
        }
        chart.redirectGroups()
        return chart.checked
    }

    /// Une flèche vers un groupe entier vise son premier élément.
    private mutating func redirectGroups() {
        for (id, group) in groupIDs {
            guard let ghost = index[id], nodes[ghost].text == id,
                  let member = nodes.indices.first(where: { nodes[$0].group == group && $0 != ghost }) else { continue }
            for i in edges.indices {
                if edges[i].from == ghost { edges[i].from = member }
                if edges[i].to == ghost { edges[i].to = member }
            }
            nodes.remove(at: ghost)
            for i in edges.indices {
                if edges[i].from > ghost { edges[i].from -= 1 }
                if edges[i].to > ghost { edges[i].to -= 1 }
            }
            index = Dictionary(uniqueKeysWithValues: nodes.enumerated().map { ($1.id, $0) })
        }
    }

    private var checked: FlowChart? {
        nodes.isEmpty || nodes.count > Self.limit || edges.count > Self.limit * 2 ? nil : self
    }

    /// Coupe aux « ; » qui ne sont ni dans une étiquette ni à la fin d'un code (#quot;).
    private static func split(_ line: String) -> [String] {
        guard line.contains(";") else { return [line] }
        var out = [""], depth = 0, quoted = false
        for c in line {
            if c == "\"" { quoted.toggle() }
            if !quoted, "[({".contains(c) { depth += 1 }
            if !quoted, "])}".contains(c) { depth -= 1 }
            if c == ";", !quoted, depth <= 0 { out.append("") } else { out[out.count - 1].append(c) }
        }
        return out
    }

    /// « A[Texte] & B -->|oui| C --> D » ; faux si la ligne n'est pas comprise.
    private mutating func statement(_ line: String, group: Int?) -> Bool {
        var rest = Substring(line)
        guard var left = nodeList(&rest, group: group) else { return false }
        while true {
            rest = rest.drop { $0.isWhitespace }
            if rest.isEmpty { return true }
            guard let link = Self.link(&rest), let right = nodeList(&rest, group: group) else { return false }
            for a in left { for b in right {
                var edge = link
                edge.from = a; edge.to = b
                edges.append(edge)
            } }
            left = right
        }
    }

    private mutating func nodeList(_ rest: inout Substring, group: Int?) -> [Int]? {
        var found: [Int] = []
        while true {
            rest = rest.drop { $0.isWhitespace }
            guard let i = readNode(&rest, group: group) else { return nil }
            found.append(i)
            let after = rest.drop { $0.isWhitespace }
            guard after.first == "&" else { return found }
            rest = after.dropFirst()
        }
    }

    private static let shapes: [(String, String, Shape)] = [
        ("(((", ")))", .circle), ("([", "])", .round), ("[[", "]]", .box), ("[(", ")]", .store), ("((", "))", .circle), ("{{", "}}", .hexagon),
        ("[/", "/]", .slant), ("[\\", "\\]", .slant), ("[/", "\\]", .slant), ("[\\", "/]", .slant),
        ("[", "]", .box), ("(", ")", .round), ("{", "}", .diamond), (">", "]", .box),
    ]

    private mutating func readNode(_ rest: inout Substring, group: Int?) -> Int? {
        var id = ""
        while let c = rest.first {
            if c.isLetter || c.isNumber || c == "_" || c == "." || c == "/" { id.append(c); rest = rest.dropFirst(); continue }
            // Un tiret fait partie du nom (« base-url »), pas une flèche (« A--> », « A-.-> »).
            let next = rest.dropFirst().first
            if c == "-", let next, next.isLetter || next.isNumber, !id.isEmpty { id.append(c); rest = rest.dropFirst(); continue }
            break
        }
        guard !id.isEmpty else { return nil }
        var text: String?, shape: Shape?
        for (open, close, kind) in Self.shapes where rest.hasPrefix(open) {
            let inside = rest.dropFirst(open.count)
            // Étiquette entre guillemets : elle peut contenir des crochets.
            if inside.first == "\"", let quote = inside.dropFirst().firstIndex(of: "\"") {
                let tail = inside[inside.index(after: quote)...].drop { $0 == " " }
                guard tail.hasPrefix(close) else { continue }
                text = Mermaid.clean(String(inside[...quote])); shape = kind
                rest = tail.dropFirst(close.count)
                break
            }
            guard let end = inside.range(of: close) else { continue }
            text = Mermaid.clean(String(inside[..<end.lowerBound])); shape = kind
            rest = inside[end.upperBound...]
            break
        }
        if text == nil, let c = rest.first, "[({".contains(c) { return nil }
        if rest.hasPrefix(":::") { rest = rest.dropFirst(3).drop { $0.isLetter || $0.isNumber || $0 == "_" || $0 == "-" } }
        return node(id, text, shape, group: group)
    }

    private static func link(_ rest: inout Substring) -> Edge? {
        let text = String(rest)
        var edge = Edge(from: 0, to: 0)
        var used = ""
        // « --> », « -.-> », « ==> », « --- », avec une étiquette |…| au besoin.
        if let m = Mermaid.groups("^([<ox](?=[-=]))?(-{2,}[>ox](?![A-Za-z0-9])|-{2,}>|-{3,}|={2,}[>ox](?![A-Za-z0-9])|={2,}>|={3,}|-\\.+-[>ox]?)(?:\\s*\\|([^|]*)\\|)?", text) {
            let body = m[2] ?? ""
            edge.tail = m[1] != nil
            edge.head = body.last.map { ">ox".contains($0) } ?? false
            edge.dashed = body.contains("."); edge.thick = body.contains("=")
            edge.text = Mermaid.clean(m[3] ?? "")
            used = m[0] ?? ""
        // « -- oui --> », « -. non .-> », « == fort ==> ».
        } else if let m = Mermaid.groups("^([<ox](?=[-=]))?(--|==|-\\.)\\s*(.+?)\\s*(-{2,}[>ox]?|={2,}[>ox]?|\\.+-[>ox]?)(?=[\\s\\w\"])", text) {
            let end = m[4] ?? ""
            edge.tail = m[1] != nil
            edge.head = end.last.map { ">ox".contains($0) } ?? false
            edge.dashed = m[2] == "-."; edge.thick = m[2] == "=="
            edge.text = Mermaid.clean(m[3] ?? "")
            used = m[0] ?? ""
        } else { return nil }
        rest = rest.dropFirst(used.count)
        return edge
    }

    static func states(_ body: [String], title: String) -> FlowChart? {
        var chart = FlowChart()
        chart.title = title
        var stack: [Int] = [], inNote = false
        for line in body {
            let text = line.trimmingCharacters(in: .whitespaces)
            if text.isEmpty { continue }
            if inNote { inNote = text.lowercased() != "end note"; continue }
            if text.hasPrefix("note ") { inNote = !text.contains(":"); continue }
            if text == "}" { _ = stack.popLast(); continue }
            if text == "--" || text.hasPrefix("classDef") || text.hasPrefix("class ") { continue }
            if let m = Mermaid.groups("^direction\\s+(\\w+)$", text) { if stack.isEmpty { chart.direction(m[1] ?? "") }; continue }
            if let m = Mermaid.groups("^(\\[\\*\\]|[\\w.-]+?)\\s*-->\\s*(\\[\\*\\]|[\\w.-]+)\\s*(?::\\s*(.*))?$", text), let a = m[1], let b = m[2] {
                let scope = stack.last.map(String.init) ?? ""
                let from = a == "[*]" ? chart.node("[début\(scope)]", "", .start, group: stack.last) : chart.node(a, nil, chart.index[a] == nil ? .round : nil, group: stack.last)
                let to = b == "[*]" ? chart.node("[fin\(scope)]", "", .end, group: stack.last) : chart.node(b, nil, chart.index[b] == nil ? .round : nil, group: stack.last)
                chart.edges.append(Edge(from: from, to: to, text: Mermaid.clean(m[3] ?? "")))
                continue
            }
            if let m = Mermaid.groups("^state\\s+\"(.+?)\"\\s+as\\s+([\\w.-]+)\\s*(\\{)?$", text), let id = m[2] {
                if m[3] != nil { chart.groups.append(Mermaid.clean(m[1] ?? "")); chart.groupIDs[id] = chart.groups.count - 1; stack.append(chart.groups.count - 1) }
                else { chart.node(id, Mermaid.clean(m[1] ?? ""), .round, group: stack.last) }
                continue
            }
            if let m = Mermaid.groups("^state\\s+([\\w.-]+)\\s*\\{$", text), let id = m[1] {
                chart.groups.append(id); chart.groupIDs[id] = chart.groups.count - 1; stack.append(chart.groups.count - 1)
                continue
            }
            if let m = Mermaid.groups("^state\\s+([\\w.-]+)\\s*<<(\\w+)>>$", text), let id = m[1] {
                chart.node(id, m[2] == "choice" ? "" : id, m[2] == "choice" ? .diamond : .round, group: stack.last)
                continue
            }
            if let m = Mermaid.groups("^([\\w.-]+)\\s*:\\s*(.+)$", text), let id = m[1] { chart.node(id, Mermaid.clean(m[2] ?? ""), .round, group: stack.last); continue }
            if Mermaid.groups("^(?:state\\s+)?[\\w.-]+$", text) != nil { chart.node(text.replacingOccurrences(of: "state ", with: ""), nil, .round, group: stack.last); continue }
            return nil
        }
        chart.redirectGroups()
        return chart.checked
    }

    /// Carte mentale : le retrait de chaque ligne donne son parent.
    static func mindmap(_ body: [String], title: String) -> FlowChart? {
        var chart = FlowChart()
        chart.title = title
        chart.horizontal = true
        var parents: [(indent: Int, node: Int)] = []
        for line in body where !line.trimmingCharacters(in: .whitespaces).isEmpty {
            let indent = line.prefix { $0 == " " || $0 == "\t" }.reduce(0) { $0 + ($1 == "\t" ? 4 : 1) }
            var text = line.trimmingCharacters(in: .whitespaces)
            if text.hasPrefix("::icon") || text.hasPrefix(":::") { continue }
            if let m = Mermaid.groups("^[^\\s(\\[{]*(?:\\(\\((.+)\\)\\)|\\{\\{(.+)\\}\\}|\\[(.+)\\]|\\)(.+)\\(|\\((.+)\\))$", text) { text = m.dropFirst().compactMap { $0 }.first ?? text }
            let i = chart.node("n\(chart.nodes.count)", Mermaid.clean(text), .round, group: nil)
            while let last = parents.last, last.indent >= indent { parents.removeLast() }
            if let parent = parents.last?.node { chart.edges.append(Edge(from: parent, to: i, head: false)) }
            else if i > 0 { chart.edges.append(Edge(from: 0, to: i, head: false)) }
            parents.append((indent, i))
        }
        if !chart.nodes.isEmpty { chart.nodes[0].shape = .hexagon }
        return chart.checked
    }
}

/// Place des éléments : par rangs, avec le moins de croisements possible, puis chacun au plus près de ses voisins.
struct FlowLayout {
    struct Path { let points: [CGPoint]; let edge: FlowChart.Edge; var label: InkLabel; var at: CGPoint }
    var size = CGSize.zero
    var rects: [CGRect] = []
    var labels: [InkLabel] = []
    var paths: [Path] = []
    /// Cadres des groupes ; vides quand ils se chevaucheraient (les éléments prennent alors une teinte par groupe).
    var frames: [(rect: CGRect, title: InkLabel)] = []
    var tinted = false
    let horizontal: Bool
    /// Rang de chaque élément dans le sens de lecture, pour dévoiler le schéma pas à pas.
    var ranks: [Int] {
        let along = rects.map { Int((horizontal ? $0.midX : $0.midY).rounded()) }
        var starts: [Int] = []
        for v in along.sorted() where starts.last.map({ v - $0 > 3 }) ?? true { starts.append(v) }
        return along.map { v in (starts.lastIndex { $0 <= v }) ?? 0 }
    }

    init(_ chart: FlowChart) {
        horizontal = chart.horizontal
        let across = chart.horizontal
        labels = chart.nodes.map { InkLabel($0.text, width: across ? 150 : 170) }
        let sizes = zip(chart.nodes, labels).map { Self.size($0, $1) }
        let count = chart.nodes.count

        // 1. Rangs, une fois les retours en arrière mis de côté.
        var back = Set<Int>(), state = [Int](repeating: 0, count: count)
        let out = Dictionary(grouping: chart.edges.indices, by: { chart.edges[$0].from })
        func visit(_ n: Int) {
            state[n] = 1
            for e in out[n] ?? [] {
                let to = chart.edges[e].to
                if to == n { continue }
                if state[to] == 1 { back.insert(e) } else if state[to] == 0 { visit(to) }
            }
            state[n] = 2
        }
        let entered = Set(chart.edges.filter { $0.from != $0.to }.map(\.to))
        for n in 0..<count where !entered.contains(n) && state[n] == 0 { visit(n) }
        for n in 0..<count where state[n] == 0 { visit(n) }
        let links = chart.edges.indices.filter { chart.edges[$0].from != chart.edges[$0].to }.map { i -> (a: Int, b: Int, edge: Int) in
            let e = chart.edges[i]
            return back.contains(i) ? (e.to, e.from, i) : (e.from, e.to, i)
        }
        // Dès qu'une flèche porte un texte, un rang intermédiaire s'ouvre entre deux rangs : chaque texte y a sa place.
        let texts = chart.edges.map { InkLabel($0.text, points: 11, weight: .regular, width: across ? 110 : 130) }
        let stride = links.contains { !texts[$0.edge].isEmpty } ? 2 : 1
        var rank = [Int](repeating: 0, count: count)
        for _ in 0..<count {
            var moved = false
            for l in links where rank[l.b] < rank[l.a] + stride { rank[l.b] = rank[l.a] + stride; moved = true }
            if !moved { break }
        }
        // Un point de départ se rapproche de ce qu'il alimente.
        for n in 0..<count where !links.contains(where: { $0.b == n }) {
            if let next = links.filter({ $0.a == n }).map({ rank[$0.b] }).min() { rank[n] = max(0, next - stride) }
        }

        // 2. Une flèche qui saute des rangs passe par des points relais.
        var layers = [[Int]](repeating: [], count: (rank.max() ?? 0) + 1)
        for n in 0..<count { layers[rank[n]].append(n) }
        var level = rank, group = chart.nodes.map(\.group), extent = sizes.map { across ? $0.height : $0.width }
        /// Point relais → texte qu'il porte.
        var carried: [Int: Int] = [:]
        var up: [Int: [Int]] = [:], down: [Int: [Int]] = [:], routes: [Int: [Int]] = [:]
        for l in links {
            var chain = [l.a]
            if rank[l.b] - rank[l.a] > 1 {
                for r in (rank[l.a] + 1)..<rank[l.b] {
                    let relay = level.count
                    let text = texts[l.edge], holds = !text.isEmpty && r == (rank[l.a] + rank[l.b]) / 2
                    level.append(r); extent.append(holds ? (across ? text.size.height + 6 : text.size.width + 12) : 10)
                    if holds { carried[relay] = l.edge }
                    group.append(chart.nodes[l.a].group == chart.nodes[l.b].group ? chart.nodes[l.a].group : nil)
                    layers[r].append(relay); chain.append(relay)
                }
            }
            chain.append(l.b)
            routes[l.edge] = chain
            for (a, b) in zip(chain, chain.dropFirst()) { down[a, default: []].append(b); up[b, default: []].append(a) }
        }

        // 3. Ordre dans chaque rang : la moyenne des voisins, en gardant l'essai qui croise le moins de flèches.
        func crossings(_ layers: [[Int]]) -> Int {
            var total = 0
            for (upper, lower) in zip(layers, layers.dropFirst()) {
                let place = Dictionary(uniqueKeysWithValues: lower.enumerated().map { ($1, $0) })
                let pairs = upper.enumerated().flatMap { i, n in (down[n] ?? []).compactMap { place[$0] }.map { (i, $0) } }
                for i in pairs.indices { for j in pairs.indices where j > i && pairs[i].0 != pairs[j].0 && (pairs[i].1 - pairs[j].1) * (pairs[i].0 - pairs[j].0) < 0 { total += 1 } }
            }
            return total
        }
        var best = layers, fewest = crossings(layers)
        for pass in 0..<10 where fewest > 0 || pass < 2 || !chart.groups.isEmpty && pass < 4 {
            let downward = pass % 2 == 0
            for r in downward ? Array(layers.indices) : layers.indices.reversed() {
                let near = downward ? r - 1 : r + 1
                let place = layers.indices.contains(near) ? Dictionary(uniqueKeysWithValues: layers[near].enumerated().map { ($1, Double($0)) }) : [:]
                var key: [Int: Double] = [:]
                for (i, n) in layers[r].enumerated() {
                    let spots = ((downward ? up[n] : down[n]) ?? []).compactMap { place[$0] }
                    key[n] = spots.isEmpty ? Double(i) : spots.reduce(0, +) / Double(spots.count)
                }
                // Les membres d'un groupe restent côte à côte.
                var mean: [Int: Double] = [:]
                for (g, members) in Dictionary(grouping: layers[r].filter { group[$0] != nil }, by: { group[$0]! }) {
                    mean[g] = members.map { key[$0]! }.reduce(0, +) / Double(members.count)
                }
                let old = Dictionary(uniqueKeysWithValues: layers[r].enumerated().map { ($1, $0) })
                layers[r].sort { a, b in
                    let ka = group[a].map { mean[$0]! } ?? key[a]!, kb = group[b].map { mean[$0]! } ?? key[b]!
                    if ka != kb { return ka < kb }
                    if group[a] != group[b] { return (group[a] ?? -1) < (group[b] ?? -1) }
                    return key[a]! != key[b]! ? key[a]! < key[b]! : old[a]! < old[b]!
                }
            }
            let now = crossings(layers)
            if now < fewest || pass == 1 && !chart.groups.isEmpty { best = layers; fewest = now }
        }
        layers = best

        // 4. Place dans le rang : au plus près des voisins, sans chevauchement et sans changer l'ordre.
        func gap(_ a: Int, _ b: Int) -> CGFloat {
            (a >= count || b >= count ? 16 : 28) + (group[a] != group[b] ? 32 : 0)
        }
        var center = [CGFloat](repeating: 0, count: level.count)
        func settle(_ layer: [Int], _ wish: (Int) -> CGFloat) {
            var offset: [CGFloat] = [], sum: CGFloat = 0
            for (i, n) in layer.enumerated() {
                if i > 0 { sum += (extent[layer[i - 1]] + extent[n]) / 2 + gap(layer[i - 1], n) }
                offset.append(sum)
            }
            // Moindres carrés sous contrainte d'ordre : les blocs qui se gênent prennent leur moyenne.
            var blocks: [(sum: CGFloat, count: CGFloat)] = []
            for (i, n) in layer.enumerated() {
                blocks.append((wish(n) - offset[i], 1))
                while blocks.count > 1, blocks[blocks.count - 2].sum / blocks[blocks.count - 2].count > blocks[blocks.count - 1].sum / blocks[blocks.count - 1].count {
                    let last = blocks.removeLast()
                    blocks[blocks.count - 1].sum += last.sum; blocks[blocks.count - 1].count += last.count
                }
            }
            var i = 0
            for block in blocks { for _ in 0..<Int(block.count) { center[layer[i]] = block.sum / block.count + offset[i]; i += 1 } }
        }
        for layer in layers { settle(layer) { _ in 0 } }
        func mean(_ n: Int, _ near: [Int]) -> CGFloat { near.isEmpty ? center[n] : near.map { center[$0] }.reduce(0, +) / CGFloat(near.count) }
        for _ in 0..<10 {
            for layer in layers { settle(layer) { mean($0, up[$0] ?? []) } }
            for layer in layers.reversed() { settle(layer) { mean($0, down[$0] ?? []) } }
        }
        for layer in layers { settle(layer) { mean($0, (up[$0] ?? []) + (down[$0] ?? [])) } }

        // 5. Profondeur des rangs ; l'intervalle laisse la place des étiquettes.
        var main: [CGFloat] = [], cursor: CGFloat = 0
        for layer in layers {
            let depth: CGFloat = layer.map { n -> CGFloat in
                if n < count { return across ? sizes[n].width : sizes[n].height }
                guard let text = carried[n].map({ texts[$0] }) else { return 0 }
                return across ? text.size.width + 12 : text.size.height + 6
            }.max() ?? 0
            main.append(cursor + depth / 2)
            cursor += depth + (stride == 2 ? 22 : 44) + (chart.groups.isEmpty ? 0 : 30 / CGFloat(stride))
        }
        let total = cursor
        func point(_ m: CGFloat, _ c: CGFloat) -> CGPoint {
            let m = chart.flipped ? total - m : m
            return across ? CGPoint(x: m, y: c) : CGPoint(x: c, y: m)
        }
        rects = (0..<count).map { n in
            let p = point(main[rank[n]], center[n])
            return CGRect(x: p.x - sizes[n].width / 2, y: p.y - sizes[n].height / 2, width: sizes[n].width, height: sizes[n].height)
        }

        // 6. Flèches : elles partent et arrivent réparties sur le bord des cases.
        func port(_ n: Int, _ link: Int, leaving: Bool) -> CGFloat {
            guard [.box, .round, .store, .slant, .hexagon].contains(chart.nodes[n].shape) else { return center[n] }
            var mine: [(edge: Int, toward: CGFloat)] = []
            for l in links where (leaving ? l.a : l.b) == n {
                let chain = routes[l.edge]!
                let next: Int = leaving ? chain[1] : chain[chain.count - 2]
                mine.append((edge: l.edge, toward: center[next]))
            }
            mine.sort { (p, q) -> Bool in p.toward != q.toward ? p.toward < q.toward : p.edge < q.edge }
            guard mine.count > 1, let i = mine.firstIndex(where: { $0.edge == link }) else { return center[n] }
            let width = min(extent[n] * 0.6, CGFloat(mine.count - 1) * 26)
            return center[n] + width * (CGFloat(i) / CGFloat(mine.count - 1) - 0.5)
        }
        for l in links {
            let chain = routes[l.edge]!
            let depthA = (across ? sizes[l.a].width : sizes[l.a].height) / 2, depthB = (across ? sizes[l.b].width : sizes[l.b].height) / 2
            var points = [point(main[rank[l.a]] + depthA, port(l.a, l.edge, leaving: true))]
            // Un seul relais sans texte, presque sur le trajet : une courbe franche plutôt qu'un petit zigzag.
            let middle = chain.count == 3 && carried[chain[1]] == nil ? abs(center[chain[1]] - (center[l.a] + center[l.b]) / 2) : .infinity
            if middle > 40 { points += chain.dropFirst().dropLast().map { point(main[level[$0]], center[$0]) } }
            points.append(point(main[rank[l.b]] - depthB, port(l.b, l.edge, leaving: false)))
            let text = texts[l.edge]
            var at = CGPoint.zero
            if let relay = chain.first(where: { carried[$0] == l.edge }) { at = point(main[level[relay]], center[relay]) }
            if back.contains(l.edge) { points.reverse() }
            paths.append(Path(points: points, edge: chart.edges[l.edge], label: text, at: at))
        }
        // Boucle sur soi-même.
        for (i, e) in chart.edges.enumerated() where e.from == e.to {
            let r = rects[e.from]
            let points = [CGPoint(x: r.maxX, y: r.midY - 9), CGPoint(x: r.maxX + 26, y: r.midY - 9), CGPoint(x: r.maxX + 26, y: r.midY + 9), CGPoint(x: r.maxX, y: r.midY + 9)]
            paths.append(Path(points: points, edge: e, label: texts[i], at: CGPoint(x: r.maxX + 34 + texts[i].size.width / 2, y: r.midY)))
        }

        // 7. Cadres des groupes, s'ils n'enferment personne d'autre.
        for (g, title) in chart.groups.enumerated() {
            let members = rects.indices.filter { chart.nodes[$0].group == g }
            guard let first = members.first else { continue }
            let box = members.dropFirst().reduce(rects[first]) { $0.union(rects[$1]) }.insetBy(dx: -14, dy: -12)
            let name = InkLabel(title, points: 11, weight: .semibold, width: 260)
            frames.append((CGRect(x: box.minX, y: box.minY - 20, width: max(box.width, name.size.width + 24), height: box.height + 20), name))
        }
        let strangers = frames.indices.contains { f in
            rects.indices.contains { n in frames[f].rect.intersects(rects[n]) && chart.nodes[n].group.map { chart.groups[$0] } != chart.groups[f] }
                || frames.indices.contains { $0 != f && frames[$0].rect.intersects(frames[f].rect) }
        }
        if strangers || frames.count != chart.groups.count { frames = []; tinted = !chart.groups.isEmpty }

        // 8. Tout ramener dans le cadre, avec une marge.
        var bounds = rects.reduce(CGRect.null) { $0.union($1) }
        for f in frames { bounds = bounds.union(f.rect) }
        for p in paths {
            for q in p.points { bounds = bounds.union(CGRect(x: q.x - 2, y: q.y - 2, width: 4, height: 4)) }
            if !p.label.isEmpty { bounds = bounds.union(CGRect(x: p.at.x - p.label.size.width / 2 - 6, y: p.at.y - p.label.size.height / 2 - 3, width: p.label.size.width + 12, height: p.label.size.height + 6)) }
        }
        bounds = bounds.insetBy(dx: -6, dy: -6)
        let dx = -bounds.minX, dy = -bounds.minY
        rects = rects.map { $0.offsetBy(dx: dx, dy: dy) }
        frames = frames.map { ($0.rect.offsetBy(dx: dx, dy: dy), $0.title) }
        paths = paths.map { p in
            Path(points: p.points.map { CGPoint(x: $0.x + dx, y: $0.y + dy) }, edge: p.edge, label: p.label, at: CGPoint(x: p.at.x + dx, y: p.at.y + dy))
        }
        size = bounds.size
    }

    private static func size(_ node: FlowChart.Node, _ label: InkLabel) -> CGSize {
        let w = label.size.width, h = label.size.height
        switch node.shape {
        case .start, .end: return CGSize(width: 18, height: 18)
        case .diamond: return label.isEmpty ? CGSize(width: 30, height: 30) : CGSize(width: w + h + 40, height: h * 1.5 + 34)
        case .circle: let d = max(44, hypot(w, h) + 16); return CGSize(width: d, height: d)
        case .store: return CGSize(width: max(70, w + 28), height: h + 34)
        case .hexagon, .slant: return CGSize(width: max(60, w + 48), height: h + 22)
        default: return CGSize(width: max(54, w + 28), height: h + 20)
        }
    }

    private static func controls(_ a: CGPoint, _ b: CGPoint, _ across: Bool) -> (CGPoint, CGPoint) {
        across ? (CGPoint(x: (a.x + b.x) / 2, y: a.y), CGPoint(x: (a.x + b.x) / 2, y: b.y))
            : (CGPoint(x: a.x, y: (a.y + b.y) / 2), CGPoint(x: b.x, y: (a.y + b.y) / 2))
    }

    /// `step` : seuls les rangs déjà dévoilés, et les liens entre eux.
    func draw(_ context: GraphicsContext, _ chart: FlowChart, step: Int = .max) {
        let ranks = step == .max ? [] : self.ranks
        func seen(_ n: Int) -> Bool { ranks.isEmpty || ranks[n] < step }
        let paths = self.paths.filter { seen($0.edge.from) && seen($0.edge.to) }
        for (rect, title) in frames where ranks.isEmpty || rects.indices.contains(where: { seen($0) && rect.contains(rects[$0]) }) {
            let shape = SwiftUI.Path(roundedRect: rect, cornerRadius: 14, style: .continuous)
            context.fill(shape, with: .color(.white.opacity(0.035)))
            context.stroke(shape, with: .color(.white.opacity(0.14)), lineWidth: 1)
            title.draw(context, at: CGPoint(x: rect.minX + 12, y: rect.minY + 15), x: 0, color: Ink.soft)
        }
        for path in paths {
            var line = SwiftUI.Path()
            line.move(to: path.points[0])
            if path.edge.from == path.edge.to {
                line.addCurve(to: path.points[3], control1: path.points[1], control2: path.points[2])
            } else {
                for (a, b) in zip(path.points, path.points.dropFirst()) {
                    let (c, d) = Self.controls(a, b, horizontal)
                    line.addCurve(to: b, control1: c, control2: d)
                }
            }
            context.stroke(line, with: .color(Ink.line), style: StrokeStyle(lineWidth: path.edge.thick ? 2.5 : 1.5, lineCap: .round, dash: path.edge.dashed ? [5, 4] : []))
            let last = path.points[path.points.count - 1], before = path.points[path.points.count - 2]
            if path.edge.head { Self.arrow(context, at: last, from: path.edge.from == path.edge.to ? CGPoint(x: last.x + 10, y: last.y) : before, horizontal) }
            if path.edge.tail { Self.arrow(context, at: path.points[0], from: path.points[1], horizontal) }
        }
        for (i, node) in chart.nodes.enumerated() where seen(i) { draw(node, rects[i], labels[i], context) }
        for path in paths where !path.label.isEmpty {
            let box = CGRect(x: path.at.x - path.label.size.width / 2 - 6, y: path.at.y - path.label.size.height / 2 - 3, width: path.label.size.width + 12, height: path.label.size.height + 6)
            context.fill(SwiftUI.Path(roundedRect: box, cornerRadius: 7, style: .continuous), with: .color(Color(red: 0.17, green: 0.17, blue: 0.20)))
            path.label.draw(context, at: path.at, color: .white.opacity(0.85))
        }
    }

    /// Les courbes arrivent toujours droites dans le sens de lecture.
    private static func arrow(_ context: GraphicsContext, at tip: CGPoint, from: CGPoint, _ across: Bool) {
        let d: CGPoint = across ? CGPoint(x: tip.x >= from.x ? 1 : -1, y: 0) : CGPoint(x: abs(tip.y - from.y) < 0.5 ? (tip.x > from.x ? 1 : -1) : 0, y: abs(tip.y - from.y) < 0.5 ? 0 : tip.y > from.y ? 1 : -1)
        var head = SwiftUI.Path()
        head.move(to: tip)
        head.addLine(to: CGPoint(x: tip.x - d.x * 8 - d.y * 4.5, y: tip.y - d.y * 8 - d.x * 4.5))
        head.addLine(to: CGPoint(x: tip.x - d.x * 8 + d.y * 4.5, y: tip.y - d.y * 8 + d.x * 4.5))
        head.closeSubpath()
        context.fill(head, with: .color(.white.opacity(0.75)))
    }

    private func draw(_ node: FlowChart.Node, _ r: CGRect, _ label: InkLabel, _ context: GraphicsContext) {
        var shape = SwiftUI.Path(), extra = SwiftUI.Path()
        var fill = Color.white.opacity(0.08), middle = CGPoint(x: r.midX, y: r.midY)
        switch node.shape {
        case .box: shape = SwiftUI.Path(roundedRect: r, cornerRadius: 9, style: .continuous)
        case .round: shape = SwiftUI.Path(roundedRect: r, cornerRadius: min(r.height / 2, 18), style: .continuous)
        case .circle: shape = SwiftUI.Path(ellipseIn: r)
        case .diamond:
            shape.addLines([CGPoint(x: r.midX, y: r.minY), CGPoint(x: r.maxX, y: r.midY), CGPoint(x: r.midX, y: r.maxY), CGPoint(x: r.minX, y: r.midY)])
            shape.closeSubpath(); fill = Nacre.spectrumColors[1].opacity(0.20)
        case .hexagon:
            shape.addLines([CGPoint(x: r.minX + 14, y: r.minY), CGPoint(x: r.maxX - 14, y: r.minY), CGPoint(x: r.maxX, y: r.midY),
                            CGPoint(x: r.maxX - 14, y: r.maxY), CGPoint(x: r.minX + 14, y: r.maxY), CGPoint(x: r.minX, y: r.midY)])
            shape.closeSubpath(); fill = Nacre.spectrumColors[1].opacity(0.20)
        case .slant:
            shape.addLines([CGPoint(x: r.minX + 12, y: r.minY), CGPoint(x: r.maxX, y: r.minY), CGPoint(x: r.maxX - 12, y: r.maxY), CGPoint(x: r.minX, y: r.maxY)])
            shape.closeSubpath()
        case .store:
            let lip: CGFloat = 7
            shape.move(to: CGPoint(x: r.minX, y: r.minY + lip))
            shape.addQuadCurve(to: CGPoint(x: r.maxX, y: r.minY + lip), control: CGPoint(x: r.midX, y: r.minY - lip))
            shape.addLine(to: CGPoint(x: r.maxX, y: r.maxY - lip))
            shape.addQuadCurve(to: CGPoint(x: r.minX, y: r.maxY - lip), control: CGPoint(x: r.midX, y: r.maxY + lip))
            shape.closeSubpath()
            extra.move(to: CGPoint(x: r.minX, y: r.minY + lip))
            extra.addQuadCurve(to: CGPoint(x: r.maxX, y: r.minY + lip), control: CGPoint(x: r.midX, y: r.minY + lip * 3))
            fill = Nacre.cyan.opacity(0.13); middle.y += 4
        case .start: context.fill(SwiftUI.Path(ellipseIn: r.insetBy(dx: 1, dy: 1)), with: .color(.white.opacity(0.85))); return
        case .end:
            context.stroke(SwiftUI.Path(ellipseIn: r.insetBy(dx: 1, dy: 1)), with: .color(.white.opacity(0.85)), lineWidth: 1.5)
            context.fill(SwiftUI.Path(ellipseIn: r.insetBy(dx: 5, dy: 5)), with: .color(.white.opacity(0.85))); return
        }
        if tinted, let g = node.group { fill = Ink.series[g % Ink.series.count].opacity(0.28) }
        context.fill(shape, with: .color(Ink.surface))
        context.fill(shape, with: .color(fill))
        context.stroke(shape, with: Ink.rim(size), lineWidth: 1)
        context.stroke(extra, with: Ink.rim(size), lineWidth: 1)
        label.draw(context, at: middle, color: Ink.text)
    }
}

// MARK: - Séquences

struct SequenceChart {
    enum Step {
        case message(from: Int, to: Int, text: String, dashed: Bool, open: Bool)
        case note(from: Int, to: Int, side: Int, text: String)
        case open(String), middle(String), close
    }
    var title = ""
    var people: [String] = []
    var steps: [Step] = []

    init?(_ body: [String], title: String) {
        self.title = title
        var ids: [String: Int] = [:], names: [String] = [], numbered = false, count = 0
        func person(_ id: String, _ name: String? = nil) -> Int {
            let id = id.trimmingCharacters(in: .whitespaces)
            if let i = ids[id] { if let name { names[i] = name }; return i }
            names.append(name ?? Mermaid.clean(id)); ids[id] = names.count - 1
            return names.count - 1
        }
        for line in body {
            let text = line.trimmingCharacters(in: CharacterSet(charactersIn: " \t;"))
            if text.isEmpty { continue }
            let word = text.prefix { !$0.isWhitespace }.lowercased(), rest = Mermaid.clean(String(text.dropFirst(word.count)))
            switch word {
            case "title", "title:": self.title = rest; continue
            case "autonumber": numbered = true; continue
            case "activate", "deactivate", "box", "link", "links", "destroy": continue
            case "create": continue
            case "participant", "actor":
                if let m = Mermaid.groups("^(\\S+)\\s+as\\s+(.+)$", String(text.dropFirst(word.count)).trimmingCharacters(in: .whitespaces)) {
                    _ = person(m[1] ?? "", Mermaid.clean(m[2] ?? ""))
                } else { _ = person(String(text.dropFirst(word.count))) }
                continue
            case "loop", "alt", "opt", "par", "critical", "break", "rect":
                let name = ["loop": String(localized: "Boucle"), "alt": String(localized: "Si"), "opt": String(localized: "Option"),
                            "par": String(localized: "En parallèle"), "rect": ""][word] ?? word
                steps.append(.open(word == "rect" ? "" : [name, rest].filter { !$0.isEmpty }.joined(separator: " · "))); continue
            case "else", "and", "option":
                steps.append(.middle(rest.isEmpty ? String(localized: "Sinon") : rest)); continue
            case "end": steps.append(.close); continue
            default: break
            }
            if let m = Mermaid.groups("^(?i:note)\\s+(over|left of|right of)\\s+([^:]+):\\s*(.*)$", text) {
                let who = (m[2] ?? "").components(separatedBy: ",").map { person($0) }
                let side = m[1] == "over" ? 0 : m[1] == "left of" ? -1 : 1
                steps.append(.note(from: who.min()!, to: who.max()!, side: side, text: Mermaid.clean(m[3] ?? "")))
            } else if let m = Mermaid.groups("^(.+?)\\s*(<<-->>|<<->>|-->>|->>|-->|->|--x|-x|--\\)|-\\))\\s*[+-]?\\s*(.+?)\\s*:\\s*(.*)$", text), let arrow = m[2] {
                count += 1
                let said = Mermaid.clean(m[4] ?? "")
                steps.append(.message(from: person(m[1] ?? ""), to: person(m[3] ?? ""), text: numbered ? "\(count). \(said)" : said,
                                      dashed: arrow.contains("--"), open: arrow.hasSuffix("-") || arrow == "->" || arrow == "-->"))
            } else { return nil }
        }
        people = names
        guard !people.isEmpty, people.count <= 10, steps.count <= 80, !steps.isEmpty else { return nil }
        // Un cadre oublié ouvert se ferme à la fin.
        var depth = 0
        for step in steps { if case .open = step { depth += 1 } else if case .close = step { depth -= 1; if depth < 0 { return nil } } }
        for _ in 0..<max(0, depth) { steps.append(.close) }
    }
}

struct SequenceLayout {
    private enum Mark {
        case arrow(y: CGFloat, from: CGFloat, to: CGFloat, dashed: Bool, open: Bool, label: InkLabel)
        case note(CGRect, InkLabel)
        case frame(CGRect, InkLabel)
        case split(y: CGFloat, from: CGFloat, to: CGFloat, InkLabel)

        var isStep: Bool {
            switch self {
            case .arrow, .note: return true
            case .frame, .split: return false
            }
        }
    }
    var size = CGSize.zero
    private var heads: [(rect: CGRect, label: InkLabel)] = []
    private var marks: [Mark] = []
    /// Messages et notes, dans l'ordre : autant d'étapes.
    var steps: Int { marks.reduce(0) { $0 + ($1.isStep ? 1 : 0) } }

    init(_ chart: SequenceChart) {
        let names = chart.people.map { InkLabel($0, points: 12.5, weight: .semibold, width: 130) }
        let count = names.count
        // Écart entre deux colonnes voisines : le plus long texte qui passe entre elles.
        var gaps = (0..<max(0, count - 1)).map { names[$0].size.width / 2 + names[$0 + 1].size.width / 2 + 48 }
        var said: [Int: InkLabel] = [:], after: CGFloat = 0
        for (i, step) in chart.steps.enumerated() {
            switch step {
            case .message(let a, let b, let text, _, _):
                let label = InkLabel(text, points: 11.5, weight: .regular, width: a == b ? 130 : 150 * CGFloat(max(1, abs(a - b))))
                said[i] = label
                if a == b { if a < count - 1 { gaps[a] = max(gaps[a], label.size.width + 56) } else { after = max(after, label.size.width + 46) } }
                else {
                    let (l, r) = (min(a, b), max(a, b)), need = label.size.width + 28, have = gaps[l..<r].reduce(0, +)
                    if need > have { for g in l..<r { gaps[g] += (need - have) / CGFloat(r - l) } }
                }
            case .note(let a, _, let side, let text):
                let label = InkLabel(text, points: 11.5, weight: .regular, width: 150)
                said[i] = label
                if side > 0 { if a < count - 1 { gaps[a] = max(gaps[a], label.size.width + 44) } else { after = max(after, label.size.width + 34) } }
            default: break
            }
        }
        let margin: CGFloat = 22
        var x: [CGFloat] = [margin + (names.first?.size.width ?? 0) / 2 + 14]
        for g in gaps { x.append(x.last! + g) }
        let height = (names.map(\.size.height).max() ?? 16) + 16
        for (i, name) in names.enumerated() { heads.append((CGRect(x: x[i] - name.size.width / 2 - 14, y: 4, width: name.size.width + 28, height: height), name)) }
        let right = max(heads.last!.rect.maxX, x.last! + after) + 8
        var y = height + 22, open: [(top: CGFloat, label: InkLabel, depth: CGFloat)] = [], deepest: CGFloat = 0
        for (i, step) in chart.steps.enumerated() {
            switch step {
            case .message(let a, let b, _, let dashed, let isOpen):
                let label = said[i]!
                y += label.size.height + 6
                marks.append(.arrow(y: y, from: x[a], to: x[b], dashed: dashed, open: isOpen, label: label))
                y += a == b ? 30 : 16
            case .note(let a, let b, let side, _):
                let label = said[i]!, w = max(label.size.width + 20, side == 0 ? x[b] - x[a] + 40 : 0)
                let middle = side == 0 ? (x[a] + x[b]) / 2 : side > 0 ? x[a] + 12 + w / 2 : x[a] - 12 - w / 2
                marks.append(.note(CGRect(x: middle - w / 2, y: y, width: w, height: label.size.height + 12), label))
                y += label.size.height + 26
            case .open(let text):
                open.append((y, InkLabel(text, points: 11, weight: .semibold, width: 360), CGFloat(open.count)))
                deepest = max(deepest, CGFloat(open.count))
                y += text.isEmpty ? 8 : 26
            case .middle(let text):
                guard let last = open.last else { continue }
                marks.append(.split(y: y, from: 6 + last.depth * 6, to: right - last.depth * 6, InkLabel(text, points: 11, weight: .semibold, width: 360)))
                y += 24
            case .close:
                guard let last = open.popLast() else { continue }
                marks.append(.frame(CGRect(x: 6 + last.depth * 6, y: last.top, width: right - 6 - last.depth * 12, height: y - last.top), last.label))
                y += 14
            }
        }
        size = CGSize(width: right + 6, height: y + 6)
        // Une note à gauche de la première colonne peut dépasser.
        let left = marks.compactMap { if case .note(let r, _) = $0 { return r.minX } else { return nil } }.min() ?? 0
        if left < 4 {
            let dx = 4 - left
            size.width += dx
            heads = heads.map { ($0.rect.offsetBy(dx: dx, dy: 0), $0.label) }
            marks = marks.map {
                switch $0 {
                case .arrow(let y, let a, let b, let d, let o, let l): return .arrow(y: y, from: a + dx, to: b + dx, dashed: d, open: o, label: l)
                case .note(let r, let l): return .note(r.offsetBy(dx: dx, dy: 0), l)
                case .frame(let r, let l): return .frame(r.offsetBy(dx: dx, dy: 0), l)
                case .split(let y, let a, let b, let l): return .split(y: y, from: a + dx, to: b + dx, l)
                }
            }
        }
    }

    func draw(_ context: GraphicsContext, step: Int = .max) {
        // Hauteur dévoilée : celle du dernier message affiché.
        var limit = CGFloat.infinity
        if step < steps {
            let last = marks.filter(\.isStep)[max(0, step - 1)]
            if case .arrow(let y, _, _, _, _, _) = last { limit = y } else if case .note(let r, _) = last { limit = r.minY }
        }
        for mark in marks {
            guard case .frame(let r, let label) = mark, r.minY < limit else { continue }
            let shape = Path(roundedRect: r, cornerRadius: 10, style: .continuous)
            context.fill(shape, with: .color(.white.opacity(0.035)))
            context.stroke(shape, with: .color(.white.opacity(0.18)), lineWidth: 1)
            label.draw(context, at: CGPoint(x: r.minX + 10, y: r.minY + 13), x: 0, color: Ink.soft)
        }
        for head in heads {
            var line = Path()
            line.move(to: CGPoint(x: head.rect.midX, y: head.rect.maxY)); line.addLine(to: CGPoint(x: head.rect.midX, y: size.height))
            context.stroke(line, with: .color(.white.opacity(0.16)), lineWidth: 1)
            let shape = Path(roundedRect: head.rect, cornerRadius: 10, style: .continuous)
            context.fill(shape, with: .color(.white.opacity(0.09)))
            context.stroke(shape, with: Ink.rim(size), lineWidth: 1)
            head.label.draw(context, at: CGPoint(x: head.rect.midX, y: head.rect.midY), color: Ink.text)
        }
        for mark in marks {
            switch mark {
            case .arrow(let y, let a, let b, let dashed, let open, let label):
                guard y <= limit else { continue }
                var line = Path()
                line.move(to: CGPoint(x: a, y: y))
                let own = a == b, tip = CGPoint(x: b + (own ? 1 : 0), y: own ? y + 18 : y), d: CGFloat = own || b < a ? -1 : 1
                if own { line.addCurve(to: tip, control1: CGPoint(x: a + 34, y: y), control2: CGPoint(x: a + 34, y: y + 18)) } else { line.addLine(to: CGPoint(x: b - d, y: y)) }
                context.stroke(line, with: .color(.white.opacity(0.55)), style: StrokeStyle(lineWidth: 1.5, lineCap: .round, dash: dashed ? [5, 4] : []))
                if !open {
                    var head = Path()
                    head.addLines([tip, CGPoint(x: tip.x - d * 8, y: tip.y - 4.5), CGPoint(x: tip.x - d * 8, y: tip.y + 4.5)]); head.closeSubpath()
                    context.fill(head, with: .color(.white.opacity(0.85)))
                }
                if own { label.draw(context, at: CGPoint(x: a + 36, y: y + 9), x: 0, color: Ink.text) }
                else { label.draw(context, at: CGPoint(x: (a + b) / 2, y: y - 5 - label.size.height / 2), color: Ink.text) }
            case .note(let r, let label):
                guard r.minY <= limit else { continue }
                let shape = Path(roundedRect: r, cornerRadius: 7, style: .continuous)
                context.fill(shape, with: .color(Color(red: 0.24, green: 0.21, blue: 0.13)))
                context.stroke(shape, with: .color(Nacre.spectrumColors[3].opacity(0.4)), lineWidth: 1)
                label.draw(context, at: CGPoint(x: r.midX, y: r.midY), color: Ink.text)
            case .split(let y, let a, let b, let label):
                guard y < limit else { continue }
                var line = Path()
                line.move(to: CGPoint(x: a, y: y)); line.addLine(to: CGPoint(x: b, y: y))
                context.stroke(line, with: .color(.white.opacity(0.18)), style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
                label.draw(context, at: CGPoint(x: a + 10, y: y + 13), x: 0, color: Ink.soft)
            case .frame: break
            }
        }
    }
}

// MARK: - Frises

struct TimelineChart {
    struct Entry { let when: String; var events: [String]; let section: String? }
    var title = ""
    var entries: [Entry] = []

    init?(_ body: [String], title: String) {
        self.title = title
        var section: String?
        for line in body {
            let text = line.trimmingCharacters(in: .whitespaces)
            if text.isEmpty { continue }
            if text.hasPrefix("title ") { self.title = Mermaid.clean(String(text.dropFirst(6))); continue }
            if text.hasPrefix("section ") { section = Mermaid.clean(String(text.dropFirst(8))); continue }
            // « 14:30 : Pause » : l'heure garde ses deux-points, seul « espace : » sépare.
            let parts = text.replacingOccurrences(of: "\\s:\\s*|:\\s+|^:", with: "\u{1}", options: .regularExpression).components(separatedBy: "\u{1}").map(Mermaid.clean)
            if parts[0].isEmpty, !entries.isEmpty { entries[entries.count - 1].events += parts.dropFirst().filter { !$0.isEmpty } }
            else { entries.append(Entry(when: parts[0], events: parts.dropFirst().filter { !$0.isEmpty }, section: section)) }
        }
        guard !entries.isEmpty, entries.count <= 40 else { return nil }
    }
}

private struct TimelineFigure: View {
    let chart: TimelineChart
    var step = Int.max
    /// Largeur des dates.
    var dates: CGFloat = 112

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(chart.entries.enumerated()), id: \.offset) { i, entry in
                if let section = entry.section, i == 0 || chart.entries[i - 1].section != section {
                    Text(section).font(.system(size: 11, weight: .semibold)).foregroundStyle(Ink.soft)
                        .padding(.leading, dates + 30).padding(.top, i == 0 ? 0 : 10).padding(.bottom, 6).opacity(i < step ? 1 : 0)
                }
                HStack(alignment: .top, spacing: 0) {
                    Text(entry.when).font(.system(size: 12.5, weight: .semibold, design: .rounded)).foregroundStyle(Ink.text)
                        .multilineTextAlignment(.trailing).frame(width: dates, alignment: .trailing)
                    ZStack(alignment: .top) {
                        Rectangle().fill(i == chart.entries.count - 1 ? Color.clear : Color.white.opacity(0.18)).frame(width: 1.5).padding(.top, 8)
                        Circle().fill(LinearGradient(colors: [Nacre.spectrumColors[0], Nacre.spectrumColors[1]], startPoint: .top, endPoint: .bottom))
                            .frame(width: 9, height: 9).padding(.top, 4)
                    }
                    .frame(width: 30)
                    VStack(alignment: .leading, spacing: 3) {
                        ForEach(Array(entry.events.enumerated()), id: \.offset) { _, event in
                            Text(event).font(.system(size: 12.5)).foregroundStyle(Color.white.opacity(0.85)).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .padding(.bottom, 14)
                    Spacer(minLength: 0)
                }
                .fixedSize(horizontal: false, vertical: true)
                .opacity(i < step ? 1 : 0)
            }
        }
    }
}

// MARK: - Affichage

/// Le dessin seul, sans cadre ni boutons : c'est aussi l'image copiée ou épinglée.
struct VisualFigure: View {
    let visual: Visual
    var width: CGFloat = VisualFigure.standard
    var step = Int.max

    /// Place disponible dans le lanceur du Mac ; un iPhone tenu droit en a la moitié.
    static let standard: CGFloat = 684
    private var isNarrow: Bool { width < 480 }

    var body: some View {
        switch visual {
        case .flow(let chart):
            let layout = FlowLayout(chart)
            fitted(layout.size) { context in layout.draw(context, chart, step: step) }
        case .sequence(let chart):
            let layout = SequenceLayout(chart)
            fitted(layout.size) { context in layout.draw(context, step: step) }
        case .chart(let chart): DataChartFigure(chart: chart, room: isNarrow ? width / Self.standard : 1).frame(width: width)
        case .pie(let chart): PieFigure(chart: chart, isNarrow: isNarrow).frame(width: width, alignment: .leading)
        case .timeline(let chart): TimelineFigure(chart: chart, step: step, dates: isNarrow ? 78 : 112).frame(width: width, alignment: .leading)
        }
    }

    /// Un schéma trop large rétrécit, jusqu'à la limite du lisible ; au-delà il défile de côté.
    @ViewBuilder private func fitted(_ size: CGSize, _ draw: @escaping (GraphicsContext) -> Void) -> some View {
        let scale = max(0.62, min(1, width / size.width))
        let canvas = Canvas { context, _ in
            var context = context
            context.scaleBy(x: scale, y: scale)
            draw(context)
        }
        .frame(width: size.width * scale, height: size.height * scale)
        if size.width * scale > width + 1 { ScrollView(.horizontal) { canvas.padding(.bottom, 10) }.frame(width: width) }
        else { canvas.frame(maxWidth: .infinity) }
    }
}

#if os(macOS)
/// Un schéma dans une réponse : son titre, le dessin, et de quoi l'emporter.
struct VisualCard: View {
    let visual: Visual
    let code: String
    /// Place disponible dans le lanceur.
    static let width = VisualFigure.standard
    var width: CGFloat = VisualCard.width

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: visual.icon).font(.system(size: 11, weight: .semibold)).foregroundStyle(Ink.soft)
                Text(visual.title.isEmpty ? visual.kind : visual.title).font(.system(size: 13, weight: .semibold)).lineLimit(2)
                Spacer(minLength: 8)
                tool("pin", String(localized: "Épingler à l'écran")) { VisualExport.pin(visual) }
                tool("note.text.badge.plus", String(localized: "Mettre dans un post-it, prêt à présenter")) { VisualExport.note(visual, code) }
                tool("photo.on.rectangle", String(localized: "Copier l'image")) { VisualExport.copyImage(visual) }
                tool("curlybraces", String(localized: "Copier le code Mermaid")) {
                    LauncherAction.copy(code, title: String(localized: "Code Mermaid copié"))
                }
            }
            VisualFigure(visual: visual, width: width)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Ink.surface.opacity(0.72)))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.white.opacity(0.09)))
    }

    private func tool(_ icon: String, _ help: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 11, weight: .medium)).foregroundStyle(Color.white.opacity(0.75))
                .frame(width: 24, height: 24).background(Circle().fill(Color.white.opacity(0.07))).contentShape(Circle())
        }
        .buttonStyle(.plain).help(help).accessibilityLabel(help)
    }
}

#endif

enum VisualExport {
    /// Le schéma en image, sur son fond sombre, deux fois plus fin que l'écran.
    @MainActor static func image(_ visual: Visual) -> CGImage? {
        let width: CGFloat
        switch visual {
        // Entier, sans barre de défilement ni réduction.
        case .flow(let c): width = FlowLayout(c).size.width
        case .sequence(let c): width = SequenceLayout(c).size.width
        default: width = VisualFigure.standard
        }
        let page = VStack(alignment: .leading, spacing: 14) {
            if !visual.title.isEmpty { Text(visual.title).font(.system(size: 15, weight: .semibold)).foregroundColor(.white) }
            VisualFigure(visual: visual, width: width)
        }
        .padding(22).background(Ink.surface).environment(\.colorScheme, .dark)
        let renderer = ImageRenderer(content: page)
        renderer.scale = 2
        return renderer.cgImage
    }

    /// Une diapo toute faite : le titre du schéma et son code, dans un nouveau post-it.
    static func slide(_ visual: Visual, _ code: String) -> String {
        "## \(visual.title.isEmpty ? visual.kind : visual.title)\n\n```mermaid\n\(code.trimmingCharacters(in: .newlines))\n```\n"
    }

    #if os(macOS)
    @MainActor static func copyImage(_ visual: Visual) {
        guard let image = image(visual) else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects([NSImage(cgImage: image, size: NSSize(width: image.width / 2, height: image.height / 2))])
        Toast.show(icon: "photo.on.rectangle", title: String(localized: "Image copiée"), message: visual.title.isEmpty ? visual.kind : visual.title, autoHide: 2.5)
    }

    @MainActor static func note(_ visual: Visual, _ code: String) {
        let text = slide(visual, code)
        PostItController.shared.addNote(text: text)
        Toast.show(icon: "note.text.badge.plus", title: String(localized: "Schéma dans un post-it"), message: String(localized: "Son bouton ▶︎ le présente en plein écran."),
                   primary: (String(localized: "Présenter"), { LauncherController.shared.hide(); SlideShow.shared.present(text) }), autoHide: 8)
    }

    /// Pose le schéma au milieu de l'écran : il reste devant pendant qu'on présente, et s'annote.
    @MainActor static func pin(_ visual: Visual) {
        guard let image = image(visual), let screen = NSScreen.main?.visibleFrame else { return }
        let size = CGSize(width: CGFloat(image.width) / 2, height: CGFloat(image.height) / 2)
        let scale = min(1, screen.width * 0.9 / size.width, screen.height * 0.85 / size.height)
        let fitted = CGSize(width: size.width * scale, height: size.height * scale)
        LauncherController.shared.hide()
        PinnedCapture.pin(image, at: CGRect(x: screen.midX - fitted.width / 2, y: screen.midY - fitted.height / 2, width: fitted.width, height: fitted.height))
    }
    #endif
}
