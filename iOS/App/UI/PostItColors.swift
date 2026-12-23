import SwiftUI

/// Les cinq papiers du Mac.
enum PostItColor {
    static func paper(_ key: String?) -> Color {
        switch key {
        case "rose": Color(red: 1.00, green: 0.78, blue: 0.84)
        case "bleu": Color(red: 0.74, green: 0.87, blue: 1.00)
        case "vert": Color(red: 0.76, green: 0.94, blue: 0.76)
        case "violet": Color(red: 0.86, green: 0.80, blue: 1.00)
        default: Color(red: 1.00, green: 0.92, blue: 0.55)
        }
    }

    static func name(_ key: String) -> String {
        switch key {
        case "rose": String(localized: "Rose")
        case "bleu": String(localized: "Bleu")
        case "vert": String(localized: "Vert")
        case "violet": String(localized: "Violet")
        default: String(localized: "Jaune")
        }
    }
}
