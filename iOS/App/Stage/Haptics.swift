import UIKit

/// Les vibrations de la scène : chacune a son sens, pour se comprendre sans regarder l'écran.
@MainActor
enum Haptics {
    static let key = "haptics"
    static var enabled: Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? true }

    enum Signal {
        /// Une diapo de plus ou de moins.
        case step
        /// Le bouton n'a rien changé (dernière diapo, Mac injoignable).
        case refused
        /// Il reste une minute.
        case lastMinute
        /// Le temps est écoulé.
        case timeUp
        /// Une question du public prend la tête.
        case question
    }

    static func play(_ signal: Signal) {
        guard enabled else { return }
        switch signal {
        case .step: UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        case .refused: UINotificationFeedbackGenerator().notificationOccurred(.error)
        case .lastMinute: UINotificationFeedbackGenerator().notificationOccurred(.warning)
        case .timeUp:
            Task {
                for _ in 0..<3 {
                    UIImpactFeedbackGenerator(style: .heavy).impactOccurred()
                    try? await Task.sleep(for: .milliseconds(180))
                }
            }
        case .question: UIImpactFeedbackGenerator(style: .soft).impactOccurred(intensity: 1)
        }
    }
}
