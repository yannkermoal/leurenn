import Foundation

/// Reranker : relit la question avec chacun des meilleurs passages (modèle « cross-encoder ») et les reclasse.
/// Bien plus juste que la comparaison de vecteurs pour choisir les 8 passages envoyés à l'IA.
/// Serveur local (TEI, Infinity, vLLM, llama.cpp…) ou Voyage AI ; désactivé par défaut.
enum RerankConfig {
    enum Provider: String, CaseIterable { case off, local, voyage }

    static var provider: Provider {
        UserDefaults.standard.string(forKey: "rerankProvider").flatMap(Provider.init) ?? .off
    }
    /// Adresse du serveur, par exemple http://192.168.1.20:8081 (TEI) ou http://localhost:8080/v1.
    static var localURL: String { LocalServer.clean(UserDefaults.standard.string(forKey: "rerankURL") ?? "") }
    /// Nom du modèle, demandé par certains serveurs (llama.cpp, vLLM) ; ignoré par TEI.
    static var localModel: String { UserDefaults.standard.string(forKey: "rerankModel") ?? "bge-reranker-v2-m3" }
    static let voyageModel = "rerank-2.5-lite"
    /// Passages relus et longueur lue de chacun (mesuré : au-delà, plus lent sans gain).
    static let candidates = 24
    static let characters = 600

    static var ready: Bool {
        switch provider {
        case .off: return false
        case .local: return !localURL.isEmpty
        case .voyage: return KeyVault.has(.voyage)
        }
    }

    static var title: String {
        switch provider {
        case .off: return String(localized: "aucun")
        case .local: return localModel
        case .voyage: return "Voyage " + voyageModel
        }
    }
}

enum Reranker {
    enum Failure: LocalizedError {
        case unreachable(String), http(Int, String), format
        var errorDescription: String? {
            switch self {
            case .unreachable(let url): return String(localized: "Le reranker ne répond pas à \(url).")
            case .http(let code, let detail): return String(localized: "Reranker : erreur \(code)\(detail.isEmpty ? "" : " (\(detail))").")
            case .format: return String(localized: "Réponse du reranker illisible : est-ce bien un serveur de reranking (/rerank) ?")
            }
        }
    }

    /// Remplace l'appel réseau dans les essais hors ligne.
    static var override: ((String, [String]) async throws -> [Double])?

    /// Score de chaque texte pour la question, dans l'ordre des textes.
    static func scores(query: String, texts: [String]) async throws -> [Double] {
        if let override { return try await override(query, texts) }
        guard !texts.isEmpty else { return [] }
        switch RerankConfig.provider {
        case .off: return texts.map { _ in 0 }
        case .voyage: return try await voyage(query: query, texts: texts)
        case .local: return try await local(query: query, texts: texts)
        }
    }

    /// Lit les deux formes de réponse : TEI (`[{index, score}]`) et Cohere/Jina/Voyage
    /// (`{results|data: [{index, relevance_score}]}`).
    static func parse(_ data: Data, count: Int) -> [Double]? {
        let json = try? JSONSerialization.jsonObject(with: data)
        let items = (json as? [[String: Any]])
            ?? (json as? [String: Any]).flatMap { $0["results"] as? [[String: Any]] ?? $0["data"] as? [[String: Any]] }
        guard let items, !items.isEmpty else { return nil }
        var scores = [Double](repeating: -.infinity, count: count)
        for item in items {
            guard let i = item["index"] as? Int, scores.indices.contains(i),
                  let s = (item["score"] ?? item["relevance_score"]) as? NSNumber else { continue }
            scores[i] = s.doubleValue
        }
        return scores
    }

    private static func local(query: String, texts: [String]) async throws -> [Double] {
        let base = RerankConfig.localURL
        // Une requête comprise par TEI (« texts ») comme par les serveurs façon Cohere (« documents »).
        let body: [String: Any] = ["query": query, "texts": texts, "documents": texts, "model": RerankConfig.localModel,
                                   "truncate": true, "top_n": texts.count]
        let req = try LocalServer.request("/rerank", body: body, timeout: 30, base: base)
        let data: Data, response: URLResponse
        do { (data, response) = try await URLSession.shared.data(for: req) }
        catch { throw Failure.unreachable(base) }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else { throw Failure.http(status, LocalServer.detail(data)) }
        guard let scores = parse(data, count: texts.count) else { throw Failure.format }
        return scores
    }

    private static func voyage(query: String, texts: [String]) async throws -> [Double] {
        guard let key = KeyVault.read(.voyage) else { throw VoyageClient.Failure.noKey }
        var request = URLRequest(url: URL(string: "https://ai.mongodb.com/v1/rerank")!)
        request.httpMethod = "POST"
        request.timeoutInterval = 30
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "query": query, "documents": texts, "model": RerankConfig.voyageModel, "truncation": true,
        ] as [String: Any])
        let data: Data, response: URLResponse
        do { (data, response) = try await URLSession.shared.data(for: request) }
        catch { throw VoyageClient.Failure.network(error.localizedDescription) }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else {
            let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
            throw VoyageClient.Failure.http(status, json?["detail"] as? String ?? "")
        }
        guard let scores = parse(data, count: texts.count) else { throw Failure.format }
        return scores
    }

    /// Reclasse les premiers passages ; les suivants gardent leur place, après eux.
    static func rerank(_ query: String, _ hits: [PassageHit]) async throws -> [PassageHit] {
        let head = Array(hits.prefix(RerankConfig.candidates))
        guard head.count > 1 else { return hits }
        let texts = head.map { hit in String((hit.fullTitle + "\n" + LibraryStore.shared.body(of: hit)).prefix(RerankConfig.characters)) }
        let scores = try await scores(query: query, texts: texts)
        let order = head.indices.sorted { scores[$0] != scores[$1] ? scores[$0] > scores[$1] : $0 < $1 }
        return order.map { head[$0] } + hits.dropFirst(head.count)
    }

    /// Un vrai appel avec une question et trois passages d'essai : le bon doit passer premier.
    static func test() async -> (ok: Bool, message: String) {
        let start = Date()
        let texts = ["La recette de la pâte à crêpes demande de la farine et des œufs.",
                     "Le navigateur bloque la requête vers un autre domaine si le serveur n'envoie pas l'en-tête Access-Control-Allow-Origin.",
                     "Git permet de revenir à une version précédente d'un fichier."]
        do {
            let s = try await scores(query: "Pourquoi ma requête fetch vers une autre API est-elle bloquée (CORS) ?", texts: texts)
            let ms = Int(Date().timeIntervalSince(start) * 1000)
            guard s.count == 3, s[1] > s[0], s[1] > s[2] else {
                return (false, String(localized: "Le reranker répond, mais classe mal un exemple évident : est-ce bien un modèle de reranking ?"))
            }
            return (true, String(localized: "\(RerankConfig.title) répond et classe juste, en \(ms) ms."))
        } catch {
            return (false, error.localizedDescription)
        }
    }
}
