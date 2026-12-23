import SwiftUI

/// Style « Nacre noire », comme sur le Mac : fond fumé sombre, contours neutres. L'irisé montre seulement ce qui
/// est choisi ou en cours.
enum Nacre {
    /// Spectre du liseré : cyan, violet, rose, ambre.
    static let spectrum: [(red: Double, green: Double, blue: Double)] = [
        (0.49, 0.98, 1.00), (0.69, 0.55, 1.00), (1.00, 0.54, 0.85), (1.00, 0.82, 0.48),
    ]
    static let spectrumColors: [Color] = (spectrum + [spectrum[0]]).map { Color(red: $0.red, green: $0.green, blue: $0.blue) }
    static let cyan = spectrumColors[0]
    static let glow = spectrumColors[1]
    static let amber = spectrumColors[3]

    /// Une échéance passée.
    static let late = Color(red: 1, green: 0.52, blue: 0.48)

    /// Fond des écrans, et fond d'une carte posée dessus.
    static let ink = Color(red: 0.035, green: 0.035, blue: 0.06)
    static let card = Color(red: 0.085, green: 0.085, blue: 0.125)
    /// Contour neutre d'une pièce au repos.
    static let edge = Color.white.opacity(0.10)
    static let secondary = Color.white.opacity(0.62)
}
