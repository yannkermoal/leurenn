import Foundation
import Observation

/// L'onglet et la vue affichés : un rappel, Siri ou l'accueil peuvent y mener.
@MainActor
@Observable
final class Router {
    static let shared = Router()

    enum Screen: Hashable { case home, listen, ask, documents, tasks }

    var screen: Screen = .home
    var tasks: TaskFilter = .all

    func show(_ tasks: TaskFilter) {
        self.tasks = tasks
        screen = .tasks
    }
}
