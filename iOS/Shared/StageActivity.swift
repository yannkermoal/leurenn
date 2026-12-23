import ActivityKit
import AppIntents
import Foundation

/// La carte de l'écran verrouillé et de la Dynamic Island pendant une présentation.
struct StageAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        /// Place de la diapo, à partir de 1 (0 : pas de diaporama Leurenn, le Mac reçoit des flèches).
        var index: Int
        var count: Int
        var title: String
        var next: String?
        var clock: StageClock
        var questions: Int
        /// Faux quand le dernier appui n'a pas atteint le Mac.
        var reachable = true
    }

    /// Nom du Mac, ou « iPhone » quand les diapos partent du téléphone.
    var source: String
}

/// Diapo précédente ou suivante depuis l'écran verrouillé. L'action s'exécute dans l'app, sans l'ouvrir.
struct StageStepIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Changer de diapo"
    static let isDiscoverable = false

    @Parameter(title: "Diapo suivante")
    var forward: Bool

    init() { forward = true }
    init(forward: Bool) { self.forward = forward }

    func perform() async throws -> some IntentResult {
        await StageRelay.step(forward)
        return .result()
    }
}

/// L'app s'inscrit ici au lancement. L'extension, elle, ne fait que dessiner les boutons.
@MainActor
enum StageRelay {
    static var handler: ((Bool) async -> Void)?
    static func step(_ forward: Bool) async { await handler?(forward) }
}
