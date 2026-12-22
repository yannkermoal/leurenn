import Foundation

/// L'écran d'un terminal, en texte : curseur, déplacements, effacements, défilement, écran secondaire.
/// Un programme comme Claude Code place ses mots par des déplacements du curseur (« va à la colonne 8 ») et
/// redessine ses menus sur place ; ce qui sort par le haut de l'écran rejoint `scrollback`.
/// Les couleurs sont ignorées.
final class TerminalScreen {
    /// Une case par colonne ; une case vide "" suit un caractère large (emoji, chinois).
    private struct Row {
        var cells: [String] = []
        /// La ligne continue sur la suivante : elle a seulement atteint le bord droit.
        var wrapped = false
    }

    private static let blank = " "
    private static let maxScrollback = 120_000

    let columns: Int
    let rows: Int
    private var lines: [Row]
    private var row = 0
    /// Vaut `columns` juste après le dernier caractère d'une ligne pleine : le suivant ira à la ligne.
    private var column = 0
    private var top = 0
    private var bottom: Int
    private var saved = (row: 0, column: 0)
    private var mainScreen: (lines: [Row], row: Int, column: Int)?
    private var scrollback = ""
    private var truncated = false
    private var pending = ""
    private var lastPrinted = ""

    private var cursorHidden = false
    /// Le programme attend les flèches sous leur forme « application » (␛O au lieu de ␛[).
    private(set) var applicationCursor = false
    /// Réponses que le programme attend du terminal (position du curseur, type de terminal).
    private(set) var replies = ""

    /// Le programme gère lui-même l'écran (menu, saisie dessinée) : les touches lui reviennent.
    var isInteractive: Bool { cursorHidden || mainScreen != nil }

    init(columns: Int, rows: Int) {
        self.columns = columns
        self.rows = rows
        bottom = rows - 1
        lines = Array(repeating: Row(), count: rows)
    }

    func takeReplies() -> String { defer { replies = "" }; return replies }

    // MARK: Texte affiché

    var text: String {
        var out = mainScreen == nil ? scrollback : ""
        if truncated, mainScreen == nil { out = String(localized: "… (début coupé)") + "\n" + out }
        let last = max(row, lines.lastIndex { !Self.string($0, keeping: 0).isEmpty } ?? 0)
        for i in 0...last {
            out += Self.string(lines[i], keeping: i == row ? column : 0)
            if i < last, !continues(lines[i], on: lines[i + 1]) { out += "\n" }
        }
        return out
    }

    /// Une ligne pleine se lit d'un trait avec la suivante, sauf si celle-ci a été vidée depuis.
    private func continues(_ row: Row, on next: Row) -> Bool {
        guard row.wrapped, row.cells.contains(where: { $0 != Self.blank }), next.cells.contains(where: { $0 != Self.blank }) else { return false }
        // Pleine, ou à une case près quand un caractère large n'y tenait plus.
        return row.cells.count == columns || (row.cells.count == columns - 1 && next.cells.count > 1 && next.cells[1].isEmpty)
    }

    /// La ligne sans ses espaces de fin, sauf ceux qui précèdent le curseur (« Mot de passe : »).
    private static func string(_ row: Row, keeping kept: Int) -> String {
        var end = row.cells.count
        if !row.wrapped { while end > kept, row.cells[end - 1] == blank { end -= 1 } }
        return row.cells[..<end].joined()
    }

    // MARK: Lecture

    func feed(_ raw: String) {
        // « ^D » que le terminal affiche puis fait reculer : il n'a rien à faire dans la sortie.
        let input = Array((pending + raw).replacingOccurrences(of: "^D\u{08}\u{08}", with: "").unicodeScalars)
        pending = ""
        var i = 0
        while i < input.count {
            if input[i] == "\u{1B}" {
                guard let next = escape(input, from: i) else {
                    // Séquence coupée en fin de morceau : elle attend la suite.
                    var rest = String.UnicodeScalarView()
                    rest.append(contentsOf: input[i...])
                    pending = String(rest)
                    return
                }
                i = next
            } else {
                put(input[i])
                i += 1
            }
        }
    }

    private func put(_ scalar: Unicode.Scalar) {
        switch scalar {
        case "\r": column = 0
        case "\n", "\u{0B}", "\u{0C}": column = 0; lineFeed()
        case "\u{08}": column = max(0, min(column, columns) - 1)
        case "\t":
            // Elle avance le curseur sans rien effacer ; les cases vides sont comblées à la prochaine lettre.
            if column < columns { column = min(columns - 1, (column / 8 + 1) * 8) }
        default:
            guard scalar.value >= 0x20, scalar.value != 0x7F, !(0x80..<0xA0).contains(scalar.value) else { return }
            print(String(scalar), width: Self.width(scalar))
        }
    }

    private func print(_ character: String, width: Int) {
        if width == 0 {
            // Accent combinant, sélecteur d'emoji : il complète le caractère précédent.
            var c = min(column, lines[row].cells.count) - 1
            while c > 0, lines[row].cells[c].isEmpty { c -= 1 }
            if c >= 0 { lines[row].cells[c] += character }
            return
        }
        if column + width > columns {
            lines[row].wrapped = true
            column = 0
            lineFeed()
        }
        pad(row, to: column + width)
        split(at: column)
        if width == 2 { split(at: column + 1) }
        lines[row].cells[column] = character
        if width == 2 { lines[row].cells[column + 1] = "" }
        column += width
        lastPrinted = character
        // Réécrite depuis le début, une ligne ne continue plus forcément sur la suivante.
        if column < columns, lines[row].cells.count < columns { lines[row].wrapped = false }
    }

    private func pad(_ r: Int, to count: Int) {
        let missing = count - lines[r].cells.count
        if missing > 0 { lines[r].cells.append(contentsOf: repeatElement(Self.blank, count: missing)) }
    }

    /// Un caractère large dont une moitié est réécrite disparaît en entier.
    private func split(at c: Int) {
        guard lines[row].cells.indices.contains(c) else { return }
        if lines[row].cells[c].isEmpty, c > 0 { lines[row].cells[c - 1] = Self.blank; lines[row].cells[c] = Self.blank }
        if lines[row].cells.indices.contains(c + 1), lines[row].cells[c + 1].isEmpty { lines[row].cells[c + 1] = Self.blank }
    }

    private func lineFeed() {
        if row == bottom { scrollUp(1) } else if row < rows - 1 { row += 1 }
    }

    private func scrollUp(_ count: Int) {
        for _ in 0..<min(count, bottom - top + 1) {
            let gone = lines.remove(at: top)
            lines.insert(Row(), at: bottom)
            if top == 0, mainScreen == nil { keep(gone) }
        }
    }

    private func scrollDown(_ count: Int) {
        for _ in 0..<min(count, bottom - top + 1) {
            lines.remove(at: bottom)
            lines.insert(Row(), at: top)
        }
    }

    private func keep(_ gone: Row) {
        scrollback += Self.string(gone, keeping: 0) + (continues(gone, on: lines[0]) ? "" : "\n")
        guard scrollback.utf8.count > Self.maxScrollback * 5 / 4 else { return }
        let tail = scrollback.suffix(Self.maxScrollback)
        scrollback = String(tail.firstIndex(of: "\n").map { tail[tail.index(after: $0)...] } ?? tail)
        truncated = true
    }

    // MARK: Séquences d'échappement

    /// Traite la séquence qui commence en `start` ; nil si la fin n'est pas encore arrivée.
    private func escape(_ s: [Unicode.Scalar], from start: Int) -> Int? {
        guard start + 1 < s.count else { return nil }
        switch s[start + 1] {
        case "[":
            var i = start + 2
            while i < s.count, (0x20..<0x40).contains(s[i].value) { i += 1 }
            guard i < s.count else { return i - start > 64 ? i : nil }
            guard (0x40..<0x7F).contains(s[i].value) else { return i }      // séquence abîmée : on reprend ici
            var body = String.UnicodeScalarView()
            body.append(contentsOf: s[(start + 2)..<i])
            control(s[i], String(body))
            return i + 1
        case "]", "P", "_", "^", "X":
            // Titre de fenêtre, lien… : tout est ignoré jusqu'à sa fin (BEL ou ␛\).
            var i = start + 2
            while i < s.count {
                if s[i] == "\u{07}" { return i + 1 }
                if s[i] == "\u{1B}" {
                    guard i + 1 < s.count else { return nil }
                    return s[i + 1] == "\\" ? i + 2 : i
                }
                i += 1
            }
            return s.count - start > 8192 ? s.count : nil
        case "(", ")", "*", "+", "#", "%", " ":
            return start + 2 < s.count ? start + 3 : nil
        case "7": saved = (row, column)
        case "8": row = saved.row; column = saved.column
        case "D": lineFeed()
        case "E": column = 0; lineFeed()
        case "M": if row == top { scrollDown(1) } else { row = max(0, row - 1) }
        case "c": reset()
        default: break
        }
        return start + 2
    }

    private func reset() {
        lines = Array(repeating: Row(), count: rows)
        (row, column, top, bottom) = (0, 0, 0, rows - 1)
        (cursorHidden, applicationCursor, mainScreen) = (false, false, nil)
    }

    private func control(_ final: Unicode.Scalar, _ body: String) {
        if let mark = body.unicodeScalars.first, "?<=>".unicodeScalars.contains(mark) {
            if mark == "?", final == "h" || final == "l" {
                for mode in body.dropFirst().split(separator: ";") { setMode(String(mode), on: final == "h") }
            }
            return
        }
        // Avec un caractère intermédiaire (forme du curseur…) : sans effet sur le texte.
        guard !body.unicodeScalars.contains(where: { (0x20..<0x30).contains($0.value) }) else { return }
        let values = body.split(separator: ";", omittingEmptySubsequences: false).map { min(Int($0) ?? 0, 9999) }
        func value(_ i: Int) -> Int { values.indices.contains(i) ? values[i] : 0 }
        let n = max(1, value(0))
        let c = min(column, columns - 1)
        switch final {
        case "A", "F": row = max(row >= top ? top : 0, row - n); column = final == "F" ? 0 : c
        case "B", "E", "e": row = min(row <= bottom ? bottom : rows - 1, row + n); column = final == "E" ? 0 : c
        case "C", "a": column = min(columns - 1, c + n)
        case "D": column = max(0, c - n)
        case "G", "`": column = min(columns, n) - 1
        case "d": row = min(rows, n) - 1; column = c
        case "H", "f": row = min(rows, n) - 1; column = min(columns, max(1, value(1))) - 1
        case "J": eraseScreen(value(0))
        case "K": eraseLine(value(0))
        case "L", "M":
            guard (top...bottom).contains(row) else { return }
            for _ in 0..<min(n, bottom - row + 1) {
                lines.remove(at: final == "L" ? bottom : row)
                lines.insert(Row(), at: final == "L" ? row : bottom)
            }
        case "@":
            pad(row, to: c)
            if lines[row].cells.indices.contains(c), lines[row].cells[c].isEmpty { split(at: c) }
            lines[row].cells.insert(contentsOf: repeatElement(Self.blank, count: min(n, columns - c)), at: c)
            lines[row].cells = Array(lines[row].cells.prefix(columns))
        case "P":
            let end = min(lines[row].cells.count, c + n)
            if c < end { split(at: c); split(at: end - 1); lines[row].cells.removeSubrange(c..<end) }
            lines[row].wrapped = false
        case "X": erase(c..<min(columns, c + n))
        case "S": scrollUp(n)
        case "T": scrollDown(n)
        case "b": if !lastPrinted.isEmpty { for _ in 0..<min(n, columns * rows) { print(lastPrinted, width: Self.width(lastPrinted.unicodeScalars.first!)) } }
        case "r":
            let first = max(1, value(0)) - 1, last = (value(1) == 0 ? rows : min(rows, value(1))) - 1
            if first < last { (top, bottom, row, column) = (first, last, 0, 0) }
        case "s": saved = (row, column)
        case "u": row = saved.row; column = saved.column
        case "n":
            if value(0) == 6 { replies += "\u{1B}[\(row + 1);\(c + 1)R" } else if value(0) == 5 { replies += "\u{1B}[0n" }
        case "c": if value(0) == 0 { replies += "\u{1B}[?1;2c" }
        default: break      // couleurs et réglages sans effet sur le texte
        }
    }

    private func setMode(_ mode: String, on: Bool) {
        switch mode {
        case "1": applicationCursor = on
        case "25": cursorHidden = !on
        case "47", "1047", "1049":
            if on, mainScreen == nil {
                mainScreen = (lines, row, column)
                lines = Array(repeating: Row(), count: rows)
            } else if !on, let main = mainScreen {
                (lines, row, column) = main
                mainScreen = nil
            }
        default: break
        }
    }

    private func erase(_ range: Range<Int>) {
        let end = min(range.upperBound, lines[row].cells.count)
        guard range.lowerBound < end else { return }
        split(at: range.lowerBound); split(at: end - 1)
        for i in range.lowerBound..<end { lines[row].cells[i] = Self.blank }
    }

    private func eraseLine(_ mode: Int) {
        switch mode {
        case 1: erase(0..<min(columns, column + 1))
        case 2: lines[row] = Row()
        default:
            erase(column..<max(column, columns))
            lines[row].wrapped = false
        }
    }

    private func eraseScreen(_ mode: Int) {
        switch mode {
        case 1:
            for r in 0..<row { lines[r] = Row() }
            eraseLine(1)
        case 2: lines = Array(repeating: Row(), count: rows)
        case 3: scrollback = ""; truncated = false
        default:
            eraseLine(0)
            for r in (row + 1)..<max(row + 1, rows) { lines[r] = Row() }
        }
    }

    // MARK: Largeur

    static func width(_ scalar: Unicode.Scalar) -> Int {
        let v = scalar.value
        if v < 0x300 { return 1 }
        switch scalar.properties.generalCategory {
        case .nonspacingMark, .enclosingMark, .format: return 0
        default: break
        }
        switch v {
        case 0x1100...0x115F, 0x2E80...0x303E, 0x3041...0xA4CF, 0xAC00...0xD7A3, 0xF900...0xFAFF, 0xFE30...0xFE6F,
             0xFF00...0xFF60, 0xFFE0...0xFFE6, 0x20000...0x3FFFD: return 2
        default: return v >= 0x231A && scalar.properties.isEmojiPresentation ? 2 : 1
        }
    }
}
