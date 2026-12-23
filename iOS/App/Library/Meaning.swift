import Foundation
import NaturalLanguage

/// Donne à un texte un vecteur : deux textes qui disent la même chose avec d'autres mots en ont de proches.
protocol Meaning: Sendable {
    var model: String { get }
    var isReady: Bool { get async }
    func vector(of text: String) async -> [Float]?
}

/// Le modèle de langue d'Apple, sur l'appareil : rien ne part sur le réseau, rien n'est facturé.
actor AppleMeaning: Meaning {
    nonisolated let model: String
    private let embedding: NLContextualEmbedding?
    private var isLoaded = false
    private var hasAsked = false

    init() {
        embedding = NLContextualEmbedding(script: .latin)
        model = embedding?.modelIdentifier ?? ""
    }

    /// iOS télécharge le modèle s'il n'y est pas encore ; en attendant, la recherche se fait par les mots.
    var isReady: Bool {
        get async {
            guard let embedding, !isLoaded else { return isLoaded }
            if !embedding.hasAvailableAssets {
                guard !hasAsked else { return false }
                hasAsked = true
                guard (try? await embedding.requestAssets()) == .available else { return false }
            }
            isLoaded = isLoaded || (try? embedding.load()) != nil
            return isLoaded
        }
    }

    func vector(of text: String) async -> [Float]? {
        guard let embedding, isLoaded, !text.isEmpty, let result = try? embedding.embeddingResult(for: text, language: nil) else { return nil }
        var sum = [Double](repeating: 0, count: embedding.dimension), count = 0.0
        result.enumerateTokenVectors(in: text.startIndex..<text.endIndex) { vector, _ in
            for place in 0..<min(vector.count, sum.count) { sum[place] += vector[place] }
            count += 1
            return true
        }
        return count > 0 ? sum.map { Float($0 / count) } : nil
    }
}
