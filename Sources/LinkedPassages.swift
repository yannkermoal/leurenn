import Accelerate
import Foundation

/// Liens entre documents : pour un passage, les passages d'autres fichiers qui traitent du même sujet, d'après les
/// vecteurs déjà calculés pour la recherche par le sens. Rien n'est envoyé, rien n'est stocké.
///
/// La simple proximité ne suffit pas : dans des documents bâtis sur le même plan, une page « Questions » ressemble
/// d'abord aux autres pages « Questions ». On retire donc à chaque proximité ce que les deux passages ont en commun
/// avec tous les documents ; il reste ce qui les rapproche l'un de l'autre en particulier.
enum PassageLinks {
    struct Node {
        let id: Int64
        /// Fichier du passage (numéro) : un lien va toujours vers un autre fichier.
        let file: Int
        /// Vecteur normalisé.
        let vector: [Float]
    }

    /// Un lien est gardé si ce qui reste dépasse `margin` fois l'écart type des proximités de la bibliothèque.
    static let margin: Float = 1.1
    /// Deux textes identiques (le même document rangé à deux endroits) ne sont pas un lien utile.
    static let duplicate: Float = 0.985
    /// Documents les plus proches qui servent à mesurer ce qu'un passage a de commun avec tous les autres.
    static let hubSize = 10
    /// En dessous, trop peu de documents pour distinguer un lien d'un air de famille.
    static let minimumFiles = 4

    static func similarity(_ a: [Float], _ b: [Float]) -> Float {
        guard a.count == b.count, !a.isEmpty else { return 0 }
        var s: Float = 0
        vDSP_dotpr(a, 1, b, 1, &s, vDSP_Length(a.count))
        return s
    }

    /// Meilleure proximité du passage avec chaque autre fichier, et le passage concerné.
    private static func bestPerFile(_ node: Node, _ nodes: [Node]) -> [Int: (score: Float, index: Int)] {
        var best: [Int: (score: Float, index: Int)] = [:]
        for (i, other) in nodes.enumerated() where other.file != node.file {
            let s = similarity(node.vector, other.vector)
            guard s < duplicate else { continue }
            if s > (best[other.file]?.score ?? -1) { best[other.file] = (s, i) }
        }
        return best
    }

    /// Proximité moyenne avec les documents les plus proches : élevée pour une page de gabarit.
    private static func common(_ best: [Int: (score: Float, index: Int)]) -> Float {
        let top = best.values.map(\.score).sorted(by: >).prefix(hubSize)
        return top.isEmpty ? 0 : top.reduce(0, +) / Float(top.count)
    }

    /// Écart type des proximités entre fichiers différents, sur un échantillon régulier de passages.
    static func spread(_ nodes: [Node], sample: Int = 60) -> Float {
        guard Set(nodes.map(\.file)).count >= minimumFiles else { return 0 }
        var sum = 0.0, squares = 0.0, count = 0.0
        for i in stride(from: 0, to: nodes.count, by: max(1, nodes.count / sample)) {
            for other in nodes where other.file != nodes[i].file {
                let s = Double(similarity(nodes[i].vector, other.vector))
                sum += s; squares += s * s; count += 1
            }
        }
        guard count > 0 else { return 0 }
        let mean = sum / count
        return Float(max(0, squares / count - mean * mean).squareRoot())
    }

    /// Les passages liés, un par fichier, du plus proche au moins proche. `spread` nul : aucun lien.
    static func links(of id: Int64, in nodes: [Node], spread: Float, limit: Int = 3) -> [Int64] {
        guard spread > 0, let node = nodes.first(where: { $0.id == id }) else { return [] }
        let best = bestPerFile(node, nodes)
        guard best.count >= minimumFiles - 1 else { return [] }
        let own = common(best)
        // Ce qui est commun à l'autre passage se mesure à son tour, pour les candidats les plus proches seulement.
        return best.values.sorted { $0.score > $1.score }.prefix(12)
            .map { (id: nodes[$0.index].id, score: $0.score - (own + common(bestPerFile(nodes[$0.index], nodes))) / 2) }
            .filter { $0.score >= margin * spread }
            .sorted { $0.score > $1.score }.prefix(limit).map(\.id)
    }

    // MARK: Pour l'IA

    /// Ajouter aux passages envoyés à l'IA ceux qui leur sont liés (réglage, activé par défaut).
    static var enabledForAI: Bool { UserDefaults.standard.object(forKey: "answerLinks") as? Bool ?? true }
    /// Passages liés ajoutés au plus à une question.
    static let countForAI = 2

    /// Les passages, suivis de ceux qui sont liés aux trois premiers dans d'autres documents (deux au plus, jamais en
    /// double). Le filtre par date de la question vaut aussi pour eux.
    static func extended(_ passages: [PassageHit], in libraries: Set<UUID>, filter: DateFilter,
                         linked: (Int64, Set<UUID>) -> [Int64] = { VectorStore.shared.linked(to: $0, in: $1) },
                         hits: ([Int64]) -> [PassageHit] = { LibraryStore.shared.hits(for: $0) }) -> [PassageHit] {
        guard enabledForAI, !passages.isEmpty else { return passages }
        var known = Set(passages.map { "\($0.path)#\($0.page)#\($0.page > 0 ? 0 : $0.id)" })
        var added: [PassageHit] = []
        for passage in passages.prefix(3) {
            for hit in LibraryStore.shared.keep(hits(linked(passage.id, libraries)), filter) where added.count < countForAI {
                guard known.insert("\(hit.path)#\(hit.page)#\(hit.page > 0 ? 0 : hit.id)").inserted else { continue }
                var hit = hit
                hit.linked = true
                added.append(hit)
                break
            }
        }
        return passages + added
    }
}
