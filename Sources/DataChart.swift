import Charts
import SwiftUI

// Graphiques et tableaux des réponses de l'IA : barres et courbes (« xychart-beta »), camembert (« pie »),
// tableaux Markdown.

// MARK: - Barres et courbes

struct DataChart {
    struct Series { var name: String; let isLine: Bool; let values: [Double] }
    var title = ""
    var categories: [String] = []
    var xTitle = "", yTitle = ""
    var range: ClosedRange<Double>?
    var horizontal = false
    var series: [Series] = []

    init?(head: String, body: [String], title: String) {
        self.title = title
        horizontal = head.lowercased().contains("horizontal")
        var numeric: (Double, Double)?
        for line in body {
            let text = line.trimmingCharacters(in: .whitespaces)
            if text.isEmpty || text.hasPrefix("acc") { continue }
            let word = text.prefix { !$0.isWhitespace && $0 != "[" }.lowercased()
            let rest = text.dropFirst(word.count).trimmingCharacters(in: .whitespaces)
            switch word {
            case "title": self.title = Mermaid.clean(rest)
            case "x-axis":
                if let open = rest.firstIndex(of: "["), let close = rest.lastIndex(of: "]"), open < close {
                    xTitle = Mermaid.clean(String(rest[..<open]))
                    categories = Self.items(String(rest[rest.index(after: open)..<close])).map(Mermaid.clean)
                } else if let m = Mermaid.groups("^(.*?)\\s*(-?[\\d.]+)\\s*-->\\s*(-?[\\d.]+)$", rest) {
                    xTitle = Mermaid.clean(m[1] ?? "")
                    if let a = Double(m[2] ?? ""), let b = Double(m[3] ?? "") { numeric = (a, b) }
                } else { xTitle = Mermaid.clean(rest) }
            case "y-axis":
                if let m = Mermaid.groups("^(.*?)\\s*(-?[\\d.]+)\\s*-->\\s*(-?[\\d.]+)$", rest) {
                    yTitle = Mermaid.clean(m[1] ?? "")
                    if let a = Double(m[2] ?? ""), let b = Double(m[3] ?? ""), a < b { range = a...b }
                } else { yTitle = Mermaid.clean(rest) }
            case "bar", "line":
                guard let open = rest.firstIndex(of: "["), let close = rest.lastIndex(of: "]"), open < close else { return nil }
                let raw = Self.items(String(rest[rest.index(after: open)..<close]))
                let values = raw.compactMap { Double($0.replacingOccurrences(of: "[_ +]", with: "", options: .regularExpression)) }
                // Une valeur illisible fausserait tout le graphique : mieux vaut montrer le code.
                guard !values.isEmpty, values.count == raw.count, values.allSatisfy(\.isFinite) else { return nil }
                series.append(Series(name: Mermaid.clean(String(rest[..<open])), isLine: word == "line", values: values))
            default: return nil
            }
        }
        let count = series.map(\.values.count).max() ?? 0
        guard !series.isEmpty, series.count <= Ink.series.count, count <= 120 else { return nil }
        if categories.isEmpty {
            if let (a, b) = numeric, count > 1 {
                categories = (0..<count).map { Self.number(a + (b - a) * Double($0) / Double(count - 1)) }
            } else { categories = (1...count).map(String.init) }
        }
        guard categories.count >= count else { return nil }
        categories = Array(categories.prefix(count))
        for i in series.indices where series[i].name.isEmpty {
            series[i].name = series.count == 1 ? (yTitle.isEmpty ? String(localized: "Valeur") : yTitle) : String(localized: "Série \(i + 1)")
        }
    }

    /// Coupe aux virgules qui ne sont pas entre guillemets.
    private static func items(_ text: String) -> [String] {
        var out = [""], quoted = false
        for c in text {
            if c == "\"" { quoted.toggle() }
            if c == ",", !quoted { out.append("") } else { out[out.count - 1].append(c) }
        }
        return out.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    static func number(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(0...(abs(value) >= 100 ? 0 : 2))))
    }
    static func short(_ value: Double) -> String {
        abs(value) >= 10_000 ? value.formatted(.number.notation(.compactName).precision(.fractionLength(0...1))) : number(value)
    }

    var bars: [Series] { series.filter { !$0.isLine } }
    /// Des noms trop longs pour tenir côte à côte se lisent mieux en lignes ; une courbe reste horizontale dans le temps.
    var laidOnSide: Bool { laidOnSide(room: 1) }
    /// `room` : part de la largeur habituelle dont dispose le dessin (l'iPhone en a la moitié).
    func laidOnSide(room: CGFloat) -> Bool {
        guard bars.count == series.count else { return false }
        return horizontal || categories.count > 2 && categories.count <= 24
            && categories.contains { InkLabel($0, points: 11, width: 900).size.width > 560 * room / CGFloat(categories.count) }
    }

    /// Les barres partent toujours de zéro : une échelle coupée mentirait sur les écarts.
    var domain: ClosedRange<Double> {
        let all = series.flatMap(\.values)
        var low = all.min() ?? 0, high = all.max() ?? 1
        if let range, range.lowerBound <= low, range.upperBound >= high { low = range.lowerBound; high = range.upperBound }
        else if low != high { let room = (high - low) * 0.08; high += room; if low < 0 || bars.isEmpty { low -= room } }
        if !bars.isEmpty || low >= 0 && low < high * 0.4 { low = min(0, low); high = max(0, high) }
        if low == high { high = low + 1 }
        return low...high
    }
}

struct DataChartFigure: View {
    let chart: DataChart
    var plotHeight: CGFloat = 230
    var room: CGFloat = 1
    @ViewState private var hovered: Int?

    private struct Mark: Identifiable { let id: String; let series: Int; let place: Int; let value: Double }

    private var marks: [Mark] {
        chart.series.enumerated().flatMap { s, series in series.values.enumerated().map { Mark(id: "\(s)-\($0)", series: s, place: $0, value: $1) } }
    }

    var body: some View {
        let side = chart.laidOnSide(room: room)
        VStack(alignment: .leading, spacing: 10) {
            if chart.series.count > 1 { legend }
            if !chart.yTitle.isEmpty, !(chart.series.count == 1 && chart.yTitle == chart.title) {
                Text(chart.yTitle).font(.system(size: 11)).foregroundStyle(Ink.soft)
            }
            if side {
                // Les noms à gauche, chacun au milieu de sa bande.
                let band = CGFloat(max(1, chart.bars.count)) * 22 + 10
                HStack(alignment: .top, spacing: 10) {
                    VStack(alignment: .trailing, spacing: 0) {
                        ForEach(chart.categories.indices, id: \.self) { i in
                            Text(chart.categories[i]).font(.system(size: 11)).foregroundStyle(Color.white.opacity(0.8)).lineLimit(2)
                                .multilineTextAlignment(.trailing).frame(maxWidth: room < 1 ? 104 : 200, minHeight: band, maxHeight: band, alignment: .trailing)
                        }
                    }
                    .fixedSize(horizontal: true, vertical: false)
                    plot(side).frame(height: band * CGFloat(chart.categories.count) + (valuesOnBars ? 0 : 20))
                }
            } else { plot(side).frame(height: plotHeight) }
            if !chart.xTitle.isEmpty { Text(chart.xTitle).font(.system(size: 11)).foregroundStyle(Ink.soft).frame(maxWidth: .infinity) }
        }
    }

    /// Une seule série, peu de barres : chacune porte sa valeur.
    private var valuesOnBars: Bool { chart.series.count == 1 && chart.categories.count <= 12 }

    private var legend: some View {
        HStack(spacing: 14) {
            ForEach(Array(chart.series.enumerated()), id: \.offset) { i, series in
                HStack(spacing: 6) {
                    RoundedRectangle(cornerRadius: 2).fill(Ink.series[i]).frame(width: series.isLine ? 14 : 9, height: series.isLine ? 3 : 9)
                    Text(series.name).font(.system(size: 11.5)).foregroundStyle(Color.white.opacity(0.85)).lineLimit(1)
                }
            }
        }
    }

    private func plot(_ side: Bool) -> some View {
        let bars = chart.series.indices.filter { !chart.series[$0].isLine }
        // Une barre fait 24 points au plus ; les barres d'un même groupe se touchent presque.
        let slot = (side ? 32 : 600 * room / CGFloat(max(1, chart.categories.count)))
        let width = min(24, max(2, side ? 20 : slot * 0.72 / CGFloat(max(1, bars.count)) - 2))
        let labelled = valuesOnBars
        return Chart {
            ForEach(marks) { mark in
                let name = chart.series[mark.series].name
                if chart.series[mark.series].isLine {
                    LineMark(x: .value("x", "\(mark.place)"), y: .value("y", mark.value), series: .value("s", "\(mark.series)"))
                        .foregroundStyle(Ink.series[mark.series]).lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                    if hovered == mark.place || mark.place == chart.series[mark.series].values.count - 1 {
                        PointMark(x: .value("x", "\(mark.place)"), y: .value("y", mark.value))
                            .symbolSize(60).foregroundStyle(Ink.series[mark.series])
                            .annotation(position: .top, spacing: 4) { if labelled, hovered == nil { valueLabel(mark.value) } }
                    }
                } else if side {
                    BarMark(x: .value("y", mark.value), y: .value("x", "\(mark.place)"), height: .fixed(width))
                        .position(by: .value("s", "\(mark.series)")).cornerRadius(4)
                        .foregroundStyle(Ink.series[mark.series].opacity(hovered == nil || hovered == mark.place ? 1 : 0.45))
                        .annotation(position: mark.value < 0 ? .leading : .trailing, spacing: 5) { if labelled { valueLabel(mark.value) } }
                        .accessibilityLabel("\(name), \(chart.categories[mark.place])")
                } else {
                    BarMark(x: .value("x", "\(mark.place)"), y: .value("y", mark.value), width: .fixed(width))
                        .position(by: .value("s", "\(mark.series)")).cornerRadius(4)
                        .foregroundStyle(Ink.series[mark.series].opacity(hovered == nil || hovered == mark.place ? 1 : 0.45))
                        .annotation(position: mark.value < 0 ? .bottom : .top, spacing: 4) { if labelled { valueLabel(mark.value) } }
                        .accessibilityLabel("\(name), \(chart.categories[mark.place])")
                }
            }
            if let hovered, bars.isEmpty {
                RuleMark(x: .value("x", "\(hovered)")).foregroundStyle(Color.white.opacity(0.25)).lineStyle(StrokeStyle(lineWidth: 1))
            }
        }
        .chartLegend(.hidden)
        .modifier(Axes(chart: chart, side: side, room: room, hideValues: labelled && !bars.isEmpty))
        .chartOverlay { proxy in
            GeometryReader { geometry in
                #if os(macOS)
                let area = geometry[proxy.plotAreaFrame]
                #else
                let area = proxy.plotFrame.map { geometry[$0] } ?? .zero
                #endif
                let place = { (point: CGPoint) -> Int? in
                    guard area.contains(point) else { return nil }
                    let share = side ? (point.y - area.minY) / area.height : (point.x - area.minX) / area.width
                    return min(chart.categories.count - 1, max(0, Int(share * CGFloat(chart.categories.count))))
                }
                Rectangle().fill(.clear).contentShape(Rectangle())
                    #if os(macOS)
                    .onContinuousHover { phase in if case .active(let point) = phase { hovered = place(point) } else { hovered = nil } }
                    #else
                    // Un appui montre les valeurs, un second les cache.
                    .onTapGesture { point in hovered = place(point) == hovered ? nil : place(point) }
                    #endif
                if let hovered {
                    let step = (side ? area.height : area.width) / CGFloat(chart.categories.count)
                    let middle = (CGFloat(hovered) + 0.5) * step
                    tooltip(hovered).fixedSize()
                        .alignmentGuide(.leading) { d in
                            side ? -(area.maxX - d.width) : -min(max(area.minX, area.minX + middle + 12 + d.width > area.maxX ? area.minX + middle - 12 - d.width : area.minX + middle + 12), area.maxX - d.width)
                        }
                        .alignmentGuide(.top) { d in side ? -min(max(0, area.minY + middle - d.height / 2), area.maxY - d.height) : -area.minY }
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                        .allowsHitTesting(false)
                }
            }
        }
    }

    private func valueLabel(_ value: Double) -> some View {
        Text(DataChart.short(value)).font(.system(size: 10.5, weight: .medium)).monospacedDigit().foregroundStyle(Color.white.opacity(0.85))
    }

    private func tooltip(_ place: Int) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(chart.categories[place]).font(.system(size: 11, weight: .semibold)).foregroundStyle(Ink.text)
            ForEach(Array(chart.series.enumerated()), id: \.offset) { i, series in
                if series.values.indices.contains(place) {
                    HStack(spacing: 6) {
                        RoundedRectangle(cornerRadius: 2).fill(Ink.series[i]).frame(width: 8, height: 8)
                        Text(series.name).foregroundStyle(Ink.soft)
                        Text(DataChart.number(series.values[place])).foregroundStyle(Ink.text).monospacedDigit()
                    }
                    .font(.system(size: 11))
                }
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 7)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color(red: 0.16, green: 0.16, blue: 0.19)))
        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(Color.white.opacity(0.16)))
    }

    private struct Axes: ViewModifier {
        let chart: DataChart
        let side: Bool
        let room: CGFloat
        /// Chaque barre porte déjà sa valeur : l'échelle n'ajouterait rien.
        let hideValues: Bool

        /// Une étiquette sur deux, trois… quand elles se toucheraient.
        private var step: Int {
            if side { return 1 }
            let widest = chart.categories.map { InkLabel($0, points: 10.5, width: 900).size.width }.max() ?? 0
            return max(1, Int(ceil((widest + 10) * CGFloat(chart.categories.count) / (620 * room))))
        }

        func body(content: Content) -> some View {
            let places = chart.categories.indices.map(String.init), shown = chart.categories.indices.filter { $0 % step == 0 }.map(String.init)
            if side {
                content.chartXScale(domain: chart.domain).chartYScale(domain: places)
                    .chartXAxis { AxisMarks(values: .automatic(desiredCount: 4)) { mark in
                        if !hideValues { AxisGridLine(stroke: StrokeStyle(lineWidth: 1)).foregroundStyle(Ink.grid); AxisValueLabel { number(mark) } }
                    } }
                    .chartYAxis(.hidden)
            } else {
                content.chartYScale(domain: chart.domain).chartXScale(domain: places)
                    .chartYAxis { AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { mark in
                        if !hideValues { AxisGridLine(stroke: StrokeStyle(lineWidth: 1)).foregroundStyle(Ink.grid); AxisValueLabel { number(mark) } }
                    } }
                    .chartXAxis { AxisMarks(values: shown) { mark in AxisValueLabel(collisionResolution: .disabled) { name(mark) } } }
            }
        }

        @ViewBuilder private func number(_ mark: AxisValue) -> some View {
            if let value = mark.as(Double.self) { Text(DataChart.short(value)).font(.system(size: 10.5)).monospacedDigit().foregroundStyle(Ink.soft) }
        }
        @ViewBuilder private func name(_ mark: AxisValue) -> some View {
            if let id = mark.as(String.self), let place = Int(id), chart.categories.indices.contains(place) {
                Text(chart.categories[place]).font(.system(size: 10.5)).foregroundStyle(Color.white.opacity(0.75)).lineLimit(1).fixedSize()
            }
        }
    }
}

// MARK: - Camembert

struct PieChart {
    struct Slice { let name: String; let value: Double }
    var title = ""
    var slices: [Slice] = []
    var total: Double { slices.map(\.value).reduce(0, +) }

    init?(head: String, body: [String], title: String) {
        self.title = title
        if let range = head.range(of: "title ") { self.title = Mermaid.clean(String(head[range.upperBound...])) }
        for line in body {
            let text = line.trimmingCharacters(in: .whitespaces)
            if text.isEmpty || text == "showData" || text.hasPrefix("acc") { continue }
            if text.hasPrefix("title ") { self.title = Mermaid.clean(String(text.dropFirst(6))); continue }
            guard let m = Mermaid.groups("^(\"[^\"]*\"|'[^']*')\\s*:\\s*([\\d.]+)\\s*%?$", text), let value = Double(m[2] ?? ""), value >= 0 else { return nil }
            slices.append(Slice(name: Mermaid.clean(m[1] ?? ""), value: value))
        }
        slices = slices.filter { $0.value > 0 }.sorted { $0.value > $1.value }
        guard !slices.isEmpty else { return nil }
        // Au-delà de six couleurs, on ne les distingue plus : les plus petites parts se regroupent.
        if slices.count > Ink.series.count {
            let kept = Ink.series.count - 1
            slices = Array(slices.prefix(kept)) + [Slice(name: String(localized: "Autres (\(slices.count - kept))"), value: slices.dropFirst(kept).map(\.value).reduce(0, +))]
        }
    }
}

struct PieFigure: View {
    let chart: PieChart
    /// La légende passe sous le dessin.
    var isNarrow = false

    var body: some View {
        let layout = isNarrow ? AnyLayout(VStackLayout(alignment: .leading, spacing: 18)) : AnyLayout(HStackLayout(spacing: 28))
        layout {
            Canvas { context, size in
                let center = CGPoint(x: size.width / 2, y: size.height / 2), outer = size.width / 2 - 2, inner = outer * 0.6
                var start = -Double.pi / 2
                for (i, slice) in chart.slices.enumerated() {
                    let end = start + slice.value / chart.total * 2 * .pi
                    // Deux points d'écart entre deux parts, à l'extérieur comme à l'intérieur.
                    let gap = chart.slices.count > 1 ? 1.0 : 0
                    var path = Path()
                    if end - start > 2.5 * gap / inner {
                        path.addArc(center: center, radius: outer, startAngle: .radians(start + gap / outer), endAngle: .radians(end - gap / outer), clockwise: false)
                        path.addArc(center: center, radius: inner, startAngle: .radians(end - gap / inner), endAngle: .radians(start + gap / inner), clockwise: true)
                        path.closeSubpath()
                    }
                    context.fill(path, with: .color(Ink.series[i]))
                    start = end
                }
            }
            .frame(width: 168, height: 168)
            .frame(maxWidth: isNarrow ? .infinity : nil)
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 9) {
                ForEach(Array(chart.slices.enumerated()), id: \.offset) { i, slice in
                    GridRow {
                        RoundedRectangle(cornerRadius: 3).fill(Ink.series[i]).frame(width: 11, height: 11)
                        Text(slice.name).font(.system(size: 12.5)).foregroundStyle(Ink.text).lineLimit(2)
                        Text((slice.value / chart.total).formatted(.percent.precision(.fractionLength(0...1))))
                            .font(.system(size: 12.5, weight: .semibold)).monospacedDigit().foregroundStyle(Ink.text).gridColumnAlignment(.trailing)
                        // Les valeurs sont déjà des pourcentages : inutile de les écrire deux fois.
                        if abs(chart.total - 100) > 1 {
                            Text(DataChart.number(slice.value)).font(.system(size: 12)).monospacedDigit().foregroundStyle(Ink.soft).gridColumnAlignment(.trailing)
                        }
                    }
                }
            }
            if !isNarrow { Spacer(minLength: 0) }
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Tableaux

struct AnswerTable {
    enum Side { case left, center, right }
    let head: [AttributedString]
    let rows: [[AttributedString]]
    let sides: [Side]
    /// Le tableau tel qu'il se colle dans un tableur : une tabulation entre les colonnes.
    let plain: String

    /// Cherche les tableaux Markdown d'un texte ; rend les morceaux dans l'ordre.
    static func split(_ text: String) -> [(text: String, table: [[String]]?, sides: [Side])] {
        let lines = text.components(separatedBy: "\n")
        var out: [(text: String, table: [[String]]?, sides: [Side])] = [], prose: [String] = [], i = 0
        func flush() {
            let joined = prose.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            if !joined.isEmpty { out.append((joined, nil, [])) }
            prose = []
        }
        while i < lines.count {
            if i + 1 < lines.count, lines[i].contains("|"), let sides = rule(lines[i + 1]), cells(lines[i]).count == sides.count {
                flush()
                var rows = [cells(lines[i])]
                i += 2
                while i < lines.count, lines[i].contains("|"), !lines[i].trimmingCharacters(in: .whitespaces).isEmpty {
                    let row = cells(lines[i])
                    rows.append(Array((row + Array(repeating: "", count: sides.count)).prefix(sides.count)))
                    i += 1
                }
                out.append(("", rows, sides))
            } else { prose.append(lines[i]); i += 1 }
        }
        flush()
        return out
    }

    private static func rule(_ line: String) -> [Side]? {
        guard line.contains("-"), line.contains("|") else { return nil }
        let parts = cells(line)
        guard !parts.isEmpty, parts.allSatisfy({ $0.range(of: "^:?-+:?$", options: .regularExpression) != nil }) else { return nil }
        return parts.map { $0.hasSuffix(":") ? ($0.hasPrefix(":") ? .center : .right) : .left }
    }

    private static func cells(_ line: String) -> [String] {
        var text = line.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "\\|", with: "\u{2}")
        if text.hasPrefix("|") { text.removeFirst() }
        if text.hasSuffix("|") { text.removeLast() }
        return text.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "\u{2}", with: "|") }
    }
}

struct AnswerTableView: View {
    let table: AnswerTable
    /// Entier, sans défilement de côté (diapos).
    var whole = false
    @ViewState private var over = false
    #if os(macOS)
    private static let column: CGFloat = 160
    #else
    private static let column: CGFloat = 116
    #endif

    var body: some View {
        // Peu de colonnes : elles se partagent la largeur ; beaucoup : le tableau défile de côté.
        #if os(macOS)
        let wide = table.head.count > 5 && !whole
        #else
        // Des cellules courtes tiennent à quatre de front.
        let isShort = table.head.count <= 4 && ([table.head] + table.rows).allSatisfy { $0.allSatisfy { $0.characters.count <= 9 } }
        let wide = table.head.count > 2 && !whole && !isShort
        #endif
        Group {
            if wide { ScrollView(.horizontal) { grid(Self.column).padding(.bottom, 8) } } else { grid(nil) }
        }
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Ink.surface.opacity(0.6)))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.white.opacity(0.09)))
        #if os(macOS)
        .overlay(alignment: .topTrailing) {
            if over {
                Button { LauncherAction.copy(table.plain, title: String(localized: "Tableau copié")) } label: {
                    Image(systemName: "doc.on.doc").font(.system(size: 11, weight: .medium)).frame(width: 24, height: 24)
                        .background(Circle().fill(Color(red: 0.2, green: 0.2, blue: 0.24)))
                }
                .buttonStyle(.plain).padding(6).help(String(localized: "Copier le tableau")).accessibilityLabel(String(localized: "Copier le tableau"))
            }
        }
        .onHover { over = $0 }
        #endif
    }

    private func grid(_ width: CGFloat?) -> some View {
        Grid(alignment: .topLeading, horizontalSpacing: 0, verticalSpacing: 0) {
            GridRow { ForEach(table.head.indices, id: \.self) { cell(table.head[$0], $0, true, width) } }
                .background(Color.white.opacity(0.06))
            ForEach(table.rows.indices, id: \.self) { r in
                Rectangle().fill(Color.white.opacity(0.07)).frame(height: 1)
                GridRow { ForEach(table.rows[r].indices, id: \.self) { cell(table.rows[r][$0], $0, false, width) } }
            }
        }
    }

    private func cell(_ text: AttributedString, _ column: Int, _ head: Bool, _ width: CGFloat?) -> some View {
        let side = table.sides[column]
        return Text(text).font(.system(size: 12.5, weight: head ? .semibold : .regular)).monospacedDigit()
            .foregroundStyle(head ? Ink.text : Color.white.opacity(0.85)).textSelection(.enabled)
            .multilineTextAlignment(side == .left ? .leading : side == .right ? .trailing : .center)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 12).padding(.vertical, 8)
            .frame(minWidth: width, maxWidth: width == nil ? .infinity : 260, alignment: side == .left ? .leading : side == .right ? .trailing : .center)
    }
}
