import AppKit

/// Outils du mode dessin.
enum Tool: Int, CaseIterable {
    // Outils principaux
    case pen, marker, laser, text, blur, eraser, move
    // Formes
    case arrow, doubleArrow, line, rectangle, ellipse, triangle, star, bubble, number

    var title: String {
        switch self {
        case .pen: String(localized: "Crayon")
        case .marker: String(localized: "Surligneur")
        case .laser: String(localized: "Pointeur laser")
        case .text: String(localized: "Texte")
        case .blur: String(localized: "Flouter une zone")
        case .eraser: String(localized: "Gomme")
        case .move: String(localized: "Déplacer")
        case .arrow: String(localized: "Flèche")
        case .doubleArrow: String(localized: "Double flèche")
        case .line: String(localized: "Ligne")
        case .rectangle: String(localized: "Rectangle")
        case .ellipse: String(localized: "Cercle")
        case .triangle: String(localized: "Triangle")
        case .star: String(localized: "Étoile")
        case .bubble: String(localized: "Bulle")
        case .number: String(localized: "Pastille numérotée")
        }
    }

    var symbol: String {
        switch self {
        case .pen: "pencil.tip"
        case .marker: "highlighter"
        case .laser: "laser.burst"
        case .text: "textformat"
        case .blur: "eye.slash"
        case .eraser: "eraser"
        case .move: "arrow.up.and.down.and.arrow.left.and.right"
        case .arrow: "arrow.up.right"
        case .doubleArrow: "arrow.up.left.and.arrow.down.right"
        case .line: "line.diagonal"
        case .rectangle: "rectangle"
        case .ellipse: "circle"
        case .triangle: "triangle"
        case .star: "star"
        case .bubble: "bubble.left"
        case .number: "1.circle"
        }
    }

    /// Touche à presser dans le mode dessin.
    var key: String {
        switch self {
        case .pen: "p"
        case .marker: "s"
        case .laser: "a"
        case .text: "t"
        case .blur: "h"
        case .eraser: "x"
        case .move: "m"
        case .arrow: "f"
        case .doubleArrow: "d"
        case .line: "l"
        case .rectangle: "r"
        case .ellipse: "c"
        case .triangle: "g"
        case .star: "e"
        case .bubble: "b"
        case .number: "n"
        }
    }

    var tooltip: String { "\(title) (\(key.uppercased()))" }

    /// Épaisseur pour la taille « moyenne ».
    var baseWidth: CGFloat {
        switch self {
        case .marker: 22
        case .pen: 4
        case .laser: 7
        default: 5
        }
    }

    var isShape: Bool { rawValue >= Tool.arrow.rawValue }
    /// Forme qu'on peut remplir de couleur.
    var isFillable: Bool { [.rectangle, .ellipse, .triangle, .star, .bubble].contains(self) }
    /// Trait droit (⇧ aligne sur 45°).
    var isStraight: Bool { [.arrow, .doubleArrow, .line].contains(self) }

    static let mainTools: [Tool] = [.pen, .marker, .laser, .text]
    static let editTools: [Tool] = [.blur, .eraser, .move]
    static let shapes: [Tool] = allCases.filter(\.isShape)

    /// Épaisseurs : fin, moyen, épais.
    static let widths: [CGFloat] = [0.6, 1.0, 1.8]
    static let widthNames = [String(localized: "Trait fin", defaultValue: "Fin"), String(localized: "Moyen"), String(localized: "Épais")]
    static let textSizes: [CGFloat] = [22, 30, 44]
}
