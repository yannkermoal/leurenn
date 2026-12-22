import AppKit
import CryptoKit
import Security
import SQLite3

// MARK: - Coffre des clés

/// Services d'IA facultatifs, chacun avec la clé API de l'utilisateur.
enum AIProvider: String, CaseIterable, Identifiable {
    case claude, voyage, google, local, appleWeather
    var id: String { rawValue }

    var title: String {
        switch self {
        case .claude: return "Claude (Anthropic)"; case .voyage: return "Voyage AI (MongoDB)"
        case .google: return "Google AI Studio (Gemini)"; case .local: return String(localized: "Serveur local")
        case .appleWeather: return "Apple Weather"
        }
    }
    var usage: String {
        switch self {
        case .claude: return String(localized: "Réponses rédigées avec leurs sources")
        case .voyage: return String(localized: "Recherche par le sens")
        case .google: return String(localized: "Recherche par le sens · offre gratuite possible")
        case .local: return String(localized: "Facultative : seulement si votre serveur en demande une")
        case .appleWeather: return String(localized: "Météo")
        }
    }
    var console: String {
        switch self {
        case .claude: return "Console Claude · platform.claude.com"
        case .voyage: return "MongoDB Atlas › AI Model APIs"
        case .google: return "aistudio.google.com › Get API key"
        case .local: return String(localized: "vLLM, serveur protégé…")
        case .appleWeather: return "developer.apple.com"
        }
    }
    var placeholder: String {
        switch self {
        case .claude: return "sk-ant-…"; case .voyage: return String(localized: "Clé de modèle Atlas")
        case .google: return String(localized: "Clé Gemini API (AIza…)"); case .local: return String(localized: "Clé du serveur")
        case .appleWeather: return "AuthKey.p8"
        }
    }
    fileprivate var service: String {
        switch self {
        case .claude: return "Touch Present · Claude API"
        case .voyage: return "Touch Present · Voyage AI"
        case .google: return "Touch Present · Google AI Studio"
        case .local: return "Touch Present · Serveur local"
        case .appleWeather: return "Touch Present · Apple Weather"
        }
    }
}

/// Les clés vivent dans le Trousseau Apple, jamais dans les préférences ni dans le dépôt.
/// L'app tente d'abord le Trousseau iCloud (synchronisé et sauvegardé) ; macOS ne l'ouvre
/// qu'aux apps signées par un compte développeur Apple, sinon la clé va dans le trousseau
/// de session de ce Mac, qui est inclus dans les sauvegardes Time Machine.
enum KeyVault {
    enum Location: String { case icloud, local }

    private static let account = "api-key"

    static func location(_ provider: AIProvider) -> Location? {
        migrate()
        return UserDefaults.standard.string(forKey: "aiKey.\(provider.rawValue)").flatMap(Location.init)
    }

    static func has(_ provider: AIProvider) -> Bool { location(provider) != nil }

    private static func base(_ provider: AIProvider, icloud: Bool) -> [String: Any] {
        var item: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                   kSecAttrService as String: provider.service,
                                   kSecAttrAccount as String: account]
        if icloud {
            item[kSecUseDataProtectionKeychain as String] = true
            item[kSecAttrSynchronizable as String] = true
        }
        return item
    }

    /// Enregistre la clé ; renvoie l'endroit où elle a été rangée, ou nil en cas d'échec.
    @discardableResult
    static func save(_ key: String, for provider: AIProvider) -> Location? {
        let key = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { return nil }
        delete(provider)
        var stored: Location?
        for (location, icloud) in [(Location.icloud, true), (.local, false)] {
            var item = base(provider, icloud: icloud)
            item[kSecValueData as String] = Data(key.utf8)
            item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlocked
            item[kSecAttrLabel as String] = provider.service
            if SecItemAdd(item as CFDictionary, nil) == errSecSuccess { stored = location; break }
        }
        UserDefaults.standard.set(stored?.rawValue, forKey: "aiKey.\(provider.rawValue)")
        NotificationCenter.default.post(name: .aiSettingsChanged, object: nil)
        return stored
    }

    static func read(_ provider: AIProvider) -> String? {
        let order: [Bool] = location(provider) == .icloud ? [true, false] : [false, true]
        for icloud in order {
            var query = base(provider, icloud: icloud)
            query[kSecReturnData as String] = true
            query[kSecMatchLimit as String] = kSecMatchLimitOne
            var out: CFTypeRef?
            if SecItemCopyMatching(query as CFDictionary, &out) == errSecSuccess,
               let data = out as? Data, let key = String(data: data, encoding: .utf8), !key.isEmpty {
                return key
            }
        }
        return nil
    }

    static func delete(_ provider: AIProvider) {
        SecItemDelete(base(provider, icloud: true) as CFDictionary)
        SecItemDelete(base(provider, icloud: false) as CFDictionary)
        UserDefaults.standard.removeObject(forKey: "aiKey.\(provider.rawValue)")
        NotificationCenter.default.post(name: .aiSettingsChanged, object: nil)
    }

    /// Clé Claude enregistrée par la version précédente (trousseau de session).
    private static func migrate() {
        let d = UserDefaults.standard
        if d.bool(forKey: "claudeKeySet"), d.string(forKey: "aiKey.claude") == nil {
            d.set(Location.local.rawValue, forKey: "aiKey.claude")
        }
        d.removeObject(forKey: "claudeKeySet")
    }
}

extension Notification.Name {
    static let aiSettingsChanged = Notification.Name("TouchPresentAISettingsChanged")
}

// MARK: - Embeddings (Voyage AI)

enum EmbeddingConfig {
    struct Model { let id: String; let name: String; let note: String }

    enum Provider: String, CaseIterable { case local, voyage, google }
    static var provider: Provider {
        UserDefaults.standard.string(forKey: "embeddingProvider").flatMap(Provider.init) ?? .local
    }
    /// Modèle d'embeddings du serveur local (Ollama : mxbai-embed-large, qwen3-embedding, bge-m3…).
    static var localModel: String { UserDefaults.standard.string(forKey: "localEmbeddingModel") ?? "mxbai-embed-large" }
    /// Identifie les vecteurs : changer de modèle ou de fournisseur ne mélange jamais deux espaces.
    static var modelKey: String {
        switch provider {
        case .local: return "local:" + localModel
        case .voyage: return model
        case .google: return "google:" + googleModel
        }
    }
    static var modelName: String {
        switch provider {
        case .local: return localModel
        case .voyage: return models.first { $0.id == model }?.name ?? model
        case .google: return googleModels.first { $0.id == googleModel }?.name ?? googleModel
        }
    }

    /// Gemini API (Google AI Studio). Offre gratuite : Google peut se servir des textes envoyés pour améliorer
    /// ses produits ; l'offre payante non.
    static let googleModels = [
        Model(id: "gemini-embedding-2", name: "Gemini Embedding 2", note: String(localized: "multilingue, le plus récent")),
        Model(id: "gemini-embedding-001", name: "Gemini Embedding 001", note: String(localized: "génération précédente")),
    ]
    static var googleModel: String { UserDefaults.standard.string(forKey: "googleEmbeddingModel") ?? "gemini-embedding-2" }
    /// Poids du sens face aux mots dans le classement mêlé, mesuré sur 190 questions de cours et 80 reformulées
    /// sans le vocabulaire du cours (MRR, mots seuls : 0,70 et 0,48) :
    /// - bge-m3, multilingue : à poids égal, 0,72 et 0,58 ;
    /// - mxbai-embed-large et nomic, entraînés surtout en anglais : à poids égal ils brouillent les mots ;
    ///   à 0,25, 0,64 et 0,50.
    /// Voyage n'est pas encore mesuré : 0,5 en attendant.
    static var semanticWeight: Double {
        guard provider == .local else { return 0.5 }
        let m = localModel.lowercased()
        return m.contains("mxbai") || m.contains("nomic") ? 0.25 : 1.0
    }

    static let models = [
        Model(id: "voyage-4-lite", name: "Voyage 4 Lite", note: String(localized: "rapide, le moins cher")),
        Model(id: "voyage-4", name: "Voyage 4", note: String(localized: "équilibré")),
        Model(id: "voyage-4-large", name: "Voyage 4 Large", note: String(localized: "le plus précis")),
    ]
    static let defaultModel = "voyage-4"
    /// Vecteurs plus courts que les 1024 par défaut : quatre fois moins de place, presque aussi précis.
    static let dimension = 512

    static var enabled: Bool { UserDefaults.standard.bool(forKey: "embeddingsEnabled") }
    static var model: String { UserDefaults.standard.string(forKey: "embeddingModel") ?? defaultModel }
    static var ready: Bool {
        guard enabled else { return false }
        switch provider {
        case .voyage: return KeyVault.has(.voyage)
        case .google: return KeyVault.has(.google)
        case .local: return !LocalServer.embeddingURL.isEmpty
        }
    }
}

/// Le fournisseur choisi : Voyage AI ou le serveur local.
enum Embedder {
    /// Remplace l'appel réseau dans les essais hors ligne.
    static var override: (([String], String) async throws -> [[Float]])?

    static var batchSize: Int {
        switch EmbeddingConfig.provider { case .local: return 16; case .voyage: return 48; case .google: return 50 }
    }

    /// Un vrai appel avec une phrase d'essai : dit si le fournisseur répond, en combien de temps et en combien de dimensions.
    static func test() async -> (ok: Bool, message: String) {
        let start = Date()
        do {
            let vector = try await embed(["Le navigateur bloque ma requête vers un autre serveur."], inputType: "query").first ?? []
            guard !vector.isEmpty else { return (false, String(localized: "Réponse vide : le modèle ne renvoie pas de vecteur.")) }
            let ms = Int(Date().timeIntervalSince(start) * 1000)
            return (true, String(localized: "\(EmbeddingConfig.modelName) répond : vecteur de \(vector.count) dimensions en \(ms) ms."))
        } catch {
            return (false, error.localizedDescription)
        }
    }

    static func embed(_ texts: [String], inputType: String) async throws -> [[Float]] {
        if let override { return try await override(texts, inputType) }
        switch EmbeddingConfig.provider {
        case .voyage: return try await VoyageClient.embed(texts, inputType: inputType)
        case .google: return try await GeminiClient.embed(texts, inputType: inputType, model: EmbeddingConfig.googleModel)
        case .local: return try await LocalServer.embed(texts, inputType: inputType, model: EmbeddingConfig.localModel,
                                                         base: LocalServer.embeddingURL)
        }
    }
}

// MARK: - Serveur local (API compatible OpenAI)

/// Ollama, LM Studio, llama.cpp, vLLM… sur ce Mac ou sur une machine du réseau :
/// tous exposent /v1/models, /v1/embeddings et /v1/chat/completions.
enum LocalServer {
    enum Failure: LocalizedError {
        case unreachable(String), http(Int, String)
        var errorDescription: String? {
            switch self {
            case .unreachable(let url):
                return String(localized: "Le serveur local ne répond pas à \(url). Lancez Ollama (ou LM Studio), ou vérifiez l'adresse dans Réglages › IA.")
            case .http(404, let detail):
                return String(localized: "Modèle introuvable sur le serveur local\(detail.isEmpty ? "" : " : \(detail)"). Avec Ollama : ollama pull <modèle>.")
            case .http(let code, let detail):
                return String(localized: "Serveur local : erreur \(code)\(detail.isEmpty ? "" : " (\(detail))").")
            }
        }
    }

    static let defaultURL = "http://localhost:11434/v1"
    static func clean(_ url: String) -> String {
        url.trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
    }
    static var baseURL: String { clean(UserDefaults.standard.string(forKey: "localURL") ?? defaultURL) }
    /// Les embeddings ont leur propre adresse : ils peuvent venir d'une autre machine (un serveur TEI sur le
    /// réseau, par exemple) que le modèle qui rédige les réponses. Vide : Ollama sur ce Mac.
    static var embeddingURL: String {
        let own = clean(UserDefaults.standard.string(forKey: "localEmbeddingURL") ?? "")
        return own.isEmpty ? defaultURL : own
    }
    static var chatModel: String { UserDefaults.standard.string(forKey: "localChatModel") ?? "qwen3:8b" }

    static func request(_ path: String, body: [String: Any]? = nil, timeout: TimeInterval = 300,
                        base: String = baseURL) throws -> URLRequest {
        guard let url = URL(string: base + path), url.scheme?.hasPrefix("http") == true else {
            throw Failure.unreachable(base)
        }
        var request = URLRequest(url: url)
        request.timeoutInterval = timeout
        if let body {
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        if let key = KeyVault.has(.local) ? KeyVault.read(.local) : nil {
            request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        }
        return request
    }

    static func detail(_ data: Data) -> String {
        let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        return (json?["error"] as? [String: Any])?["message"] as? String ?? json?["error"] as? String ?? ""
    }

    /// Modèles installés sur le serveur. Un serveur TEI n'a pas de /v1/models : son /info nomme le modèle servi.
    static func models(base: String = baseURL) async throws -> [String] {
        let data: Data, response: URLResponse
        do { (data, response) = try await URLSession.shared.data(for: try request("/models", timeout: 5, base: base)) }
        catch let failure as Failure { throw failure }
        catch { throw Failure.unreachable(base) }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status != 200 {
            let root = base.hasSuffix("/v1") ? String(base.dropLast(3)) : base
            if let info = try? await URLSession.shared.data(for: try request("/info", timeout: 5, base: root)).0,
               let json = try? JSONSerialization.jsonObject(with: info) as? [String: Any],
               let name = json["served_model_name"] as? String ?? json["model_id"] as? String {
                return [name]
            }
            throw Failure.http(status, detail(data))
        }
        let items = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["data"] as? [[String: Any]] ?? []
        return items.compactMap { $0["id"] as? String }.sorted()
    }

    static func looksLikeEmbedder(_ name: String) -> Bool {
        let n = name.lowercased()
        return ["embed", "bge", "e5", "gte", "minilm", "arctic"].contains { n.contains($0) }
    }

    /// Préfixes attendus par certains modèles pour distinguer question et passage.
    static func prefix(model: String, inputType: String) -> String {
        let m = model.lowercased()
        let query = inputType == "query"
        if m.contains("nomic") { return query ? "search_query: " : "search_document: " }
        if m.contains("mxbai") { return query ? "Represent this sentence for searching relevant passages: " : "" }
        if m.contains("e5") { return query ? "query: " : "passage: " }
        if m.contains("qwen") && m.contains("embed") {
            return query ? "Instruct: Given a question, retrieve the passages that answer it\nQuery: " : ""
        }
        return ""
    }

    static func embed(_ texts: [String], inputType: String, model: String, base: String) async throws -> [[Float]] {
        let prefix = prefix(model: model, inputType: inputType)
        let req = try request("/embeddings", body: ["model": model, "input": texts.map { prefix + $0 }], base: base)
        let data: Data, response: URLResponse
        do { (data, response) = try await URLSession.shared.data(for: req) }
        catch { throw Failure.unreachable(base) }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200,
              let items = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["data"] as? [[String: Any]]
        else { throw Failure.http(status, detail(data)) }
        var vectors = [[Float]](repeating: [], count: texts.count)
        for (n, item) in items.enumerated() {
            let i = item["index"] as? Int ?? n
            guard vectors.indices.contains(i), let values = item["embedding"] as? [NSNumber] else { continue }
            vectors[i] = values.map(\.floatValue)
        }
        return vectors
    }
}

enum VoyageClient {
    enum Failure: LocalizedError {
        case noKey, http(Int, String), network(String)
        var errorDescription: String? {
            switch self {
            case .noKey: return String(localized: "Aucune clé Voyage AI : ajoutez-la dans Réglages › IA.")
            case .http(401, _), .http(403, _): return String(localized: "Clé Voyage AI refusée : vérifiez-la dans Réglages › IA.")
            case .http(429, _): return String(localized: "Trop de demandes à Voyage AI : nouvel essai dans un instant.")
            case .http(let code, let detail): return detail.isEmpty ? String(localized: "Erreur \(code) de Voyage AI.") : String(localized: "Voyage AI : \(detail)")
            case .network(let message): return String(localized: "Voyage AI injoignable (\(message)).")
            }
        }
    }

    /// `document` pour les passages, `query` pour la question : les vecteurs sont faits pour se répondre.
    static func embed(_ texts: [String], inputType: String, model: String = EmbeddingConfig.model) async throws -> [[Float]] {
        guard let key = KeyVault.read(.voyage) else { throw Failure.noKey }
        var request = URLRequest(url: URL(string: "https://ai.mongodb.com/v1/embeddings")!)
        request.httpMethod = "POST"
        request.timeoutInterval = 60
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "input": texts, "model": model, "input_type": inputType,
            "output_dimension": EmbeddingConfig.dimension,
        ] as [String: Any])
        for attempt in 0..<4 {
            let data: Data, response: URLResponse
            do { (data, response) = try await URLSession.shared.data(for: request) }
            catch { throw Failure.network(error.localizedDescription) }
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            if status == 429 || status >= 500, attempt < 3 {
                try await Task.sleep(nanoseconds: UInt64(pow(2, Double(attempt)) * 1_500_000_000))
                continue
            }
            let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
            guard status == 200, let items = json?["data"] as? [[String: Any]] else {
                throw Failure.http(status, json?["detail"] as? String ?? "")
            }
            var vectors = [[Float]](repeating: [], count: texts.count)
            for item in items {
                guard let i = item["index"] as? Int, vectors.indices.contains(i),
                      let values = item["embedding"] as? [NSNumber] else { continue }
                vectors[i] = values.map(\.floatValue)
            }
            return vectors
        }
        throw Failure.http(429, "")
    }
}

// MARK: - Google AI Studio

/// Embeddings de la Gemini API : un appel batchEmbedContents par lot, clé dans l'en-tête x-goog-api-key.
enum GeminiClient {
    enum Failure: LocalizedError {
        case noKey, http(Int, String), network(String)
        var errorDescription: String? {
            switch self {
            case .noKey: return String(localized: "Aucune clé Google AI Studio : ajoutez-la dans Réglages › IA.")
            case .http(400, let d) where d.localizedCaseInsensitiveContains("API key"),
                 .http(401, let d), .http(403, let d):
                return String(localized: "Clé Google AI Studio refusée\(d.isEmpty ? "" : " (\(d))"). Vérifiez-la dans Réglages › IA.")
            case .http(429, _):
                return String(localized: "Limite de l'offre gratuite de Google atteinte : la vectorisation reprendra plus tard, ou passez à l'offre payante dans AI Studio.")
            case .http(let code, let detail): return detail.isEmpty ? String(localized: "Erreur \(code) de Google AI Studio.") : String(localized: "Google AI Studio : \(detail)")
            case .network(let message): return String(localized: "Google AI Studio injoignable (\(message)).")
            }
        }
    }

    static func embed(_ texts: [String], inputType: String, model: String) async throws -> [[Float]] {
        guard let key = KeyVault.read(.google) else { throw Failure.noKey }
        let query = inputType == "query"
        let requests: [[String: Any]] = texts.map { text in
            var item: [String: Any] = ["model": "models/\(model)", "output_dimensionality": 768]
            if model == "gemini-embedding-001" {
                // L'ancienne génération prend le type de tâche en paramètre.
                item["content"] = ["parts": [["text": text]]]
                item["task_type"] = query ? "RETRIEVAL_QUERY" : "RETRIEVAL_DOCUMENT"
            } else {
                // Embeddings 2 : la tâche s'écrit dans le texte (formats de la documentation Google).
                let formatted = query ? "task: question answering | query: \(text)" : "title: none | text: \(text)"
                item["content"] = ["parts": [["text": formatted]]]
            }
            return item
        }
        var request = URLRequest(url: URL(string: "https://generativelanguage.googleapis.com/v1beta/models/\(model):batchEmbedContents")!)
        request.httpMethod = "POST"
        request.timeoutInterval = 60
        request.setValue(key, forHTTPHeaderField: "x-goog-api-key")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: ["requests": requests])
        // L'offre gratuite limite les demandes par minute : on patiente plus longtemps qu'avec Voyage.
        for attempt in 0..<5 {
            let data: Data, response: URLResponse
            do { (data, response) = try await URLSession.shared.data(for: request) }
            catch { throw Failure.network(error.localizedDescription) }
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            if status == 429 || status >= 500, attempt < 4 {
                try await Task.sleep(nanoseconds: UInt64(pow(2, Double(attempt)) * 5_000_000_000))
                continue
            }
            let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
            guard status == 200, let items = json?["embeddings"] as? [[String: Any]] else {
                let detail = (json?["error"] as? [String: Any])?["message"] as? String ?? ""
                throw Failure.http(status, detail)
            }
            return items.map { ($0["values"] as? [NSNumber] ?? []).map(\.floatValue) }
        }
        throw Failure.http(429, "")
    }
}

// MARK: - Vecteurs

/// Un vecteur par passage, calculé une fois et rangé sur ce Mac (vecteurs.sqlite), retrouvé par
/// l'empreinte du texte : réindexer un fichier inchangé ne coûte rien.
final class VectorStore: ObservableObject {
    static let shared = VectorStore()

    @Published private(set) var progress: (done: Int, total: Int)?
    @Published private(set) var vectorCount = 0
    @Published private(set) var passageCount = 0
    @Published private(set) var lastError: String?

    private var db: OpaquePointer?
    private let queue = DispatchQueue(label: "io.github.touchpresent.vectors", qos: .utility)
    /// En mémoire, pour le modèle courant : passage → (bibliothèque, vecteur normalisé).
    private var index: [Int64: (library: UUID, vector: [Float])] = [:]
    /// Fichier de chaque passage (numéro) et écart type des proximités, pour les liens entre documents.
    private var fileOf: [Int64: Int] = [:]
    private var spread: Float = 0
    /// Liens déjà calculés (passage et bibliothèques cherchées) ; vidé quand les vecteurs changent.
    private var linkCache: [String: [Int64]] = [:]
    private let lock = NSLock()
    private var task: Task<Void, Never>?
    private var queryCache: [String: [Float]] = [:]
    private var observers: [Any] = []
    private var pendingSync: DispatchWorkItem?

    var hasVectors: Bool { lock.lock(); defer { lock.unlock() }; return !index.isEmpty }
    var isRunning: Bool { progress != nil }

    private init() {
        let url = LibraryStore.folder.appendingPathComponent("vecteurs.sqlite")
        if sqlite3_open_v2(url.path, &db, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX, nil) == SQLITE_OK {
            exec("PRAGMA journal_mode = WAL")
            exec("CREATE TABLE IF NOT EXISTS vectors(hash TEXT PRIMARY KEY, model TEXT, vector BLOB)")
        } else { db = nil }
        for name in [Notification.Name.librariesChanged, .aiSettingsChanged] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                self?.scheduleSync()
            })
        }
    }

    /// Après une indexation ou un changement de réglage : calcule ce qui manque, sans se répéter.
    func scheduleSync(after delay: TimeInterval = 2) {
        pendingSync?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.sync() }
        pendingSync = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    func stop() {
        task?.cancel()
        task = nil
        progress = nil
    }

    func sync() {
        guard EmbeddingConfig.ready else {
            lock.lock(); index = [:]; fileOf = [:]; spread = 0; linkCache = [:]; lock.unlock()
            vectorCount = 0
            return
        }
        // Occupé : ce qui vient de changer attend la fin, sinon ses vecteurs ne seraient demandés qu'au prochain changement.
        guard task == nil, LibraryStore.shared.progress.isEmpty else {
            scheduleSync(after: 3)
            return
        }
        lastError = nil
        let model = EmbeddingConfig.modelKey
        task = Task.detached(priority: .utility) { [weak self] in
            await self?.run(model: model)
            await MainActor.run { self?.task = nil; self?.progress = nil }
        }
    }

    private func run(model: String) async {
        let passages = LibraryStore.shared.allPassages()
        var hashes: [Int64: String] = [:]
        for p in passages { hashes[p.id] = Self.hash(model: model, text: p.text) }
        var stored: [String: [Float]] = [:]
        queue.sync {
            query("SELECT hash, vector FROM vectors WHERE model = ?", [model]) { row in
                stored[Self.text(row, 0)] = Self.floats(row, 1)
            }
        }
        let missing = passages.filter { stored[hashes[$0.id]!] == nil }
        // En attendant un nouveau vecteur, celui du même texte sans contexte sert encore : la recherche par le sens
        // n'est jamais coupée, même si le service met du temps ou refuse.
        var bare: [Int64: String] = [:]
        for p in missing {
            let h = Self.hash(model: model, text: p.bare)
            if stored[h] != nil { bare[p.id] = h }
        }
        func vector(_ id: Int64) -> [Float]? { stored[hashes[id]!] ?? bare[id].flatMap { stored[$0] } }
        if !missing.isEmpty { await publish(passages.map { ($0.id, $0.library, $0.path) }, vector) }
        await MainActor.run {
            self.passageCount = passages.count
            if !missing.isEmpty { self.progress = (passages.count - missing.count, passages.count) }
        }
        let size = Embedder.batchSize
        for start in stride(from: 0, to: missing.count, by: size) {
            if Task.isCancelled { break }
            let batch = Array(missing[start..<min(start + size, missing.count)])
            do {
                let vectors = try await Embedder.embed(batch.map(\.text), inputType: "document")
                queue.sync {
                    exec("BEGIN")
                    for (p, v) in zip(batch, vectors) where !v.isEmpty {
                        let h = hashes[p.id]!
                        stored[h] = v
                        insert(hash: h, model: model, vector: v)
                    }
                    exec("COMMIT")
                }
                let done = passages.count - missing.count + start + batch.count
                await MainActor.run { self.progress = (done, passages.count) }
            } catch {
                await MainActor.run {
                    self.lastError = error.localizedDescription
                    // Quota ou panne : ce qui manque est redemandé plus tard, sans attendre la prochaine ouverture.
                    self.scheduleSync(after: Self.retryDelay)
                }
                break
            }
        }
        // Les empreintes qui ne correspondent plus à aucun passage sont effacées.
        let live = Set(hashes.values).union(bare.filter { stored[hashes[$0.key]!] == nil }.values)
        queue.sync {
            var gone: [String] = []
            query("SELECT hash FROM vectors WHERE model = ?", [model]) { row in
                let h = Self.text(row, 0)
                if !live.contains(h) { gone.append(h) }
            }
            if !gone.isEmpty {
                exec("BEGIN")
                for h in gone { exec("DELETE FROM vectors WHERE hash = ?", [h]) }
                exec("COMMIT")
            }
        }
        await publish(passages.map { ($0.id, $0.library, $0.path) }, vector)
    }

    /// Délai avant de redemander les vecteurs refusés (quota par minute ou par jour, serveur éteint).
    static let retryDelay: TimeInterval = 1800

    /// Met en mémoire les vecteurs disponibles, pour la recherche et les liens entre documents.
    private func publish(_ passages: [(id: Int64, library: UUID, path: String)], _ vector: (Int64) -> [Float]?) async {
        var built: [Int64: (UUID, [Float])] = [:]
        for p in passages { if let v = vector(p.id) { built[p.id] = (p.library, Self.normalized(v)) } }
        var numbers: [String: Int] = [:]
        var files: [Int64: Int] = [:]
        for p in passages where built[p.id] != nil {
            files[p.id] = numbers[p.path] ?? { numbers[p.path] = numbers.count; return numbers.count - 1 }()
        }
        let spread = PassageLinks.spread(built.map { PassageLinks.Node(id: $0.key, file: files[$0.key] ?? 0, vector: $0.value.1) }
            .sorted { $0.id < $1.id })
        lock.lock()
        index = built.mapValues { (library: $0.0, vector: $0.1) }
        fileOf = files
        self.spread = spread
        linkCache = [:]
        lock.unlock()
        await MainActor.run { self.vectorCount = built.count }
    }

    /// Les passages les plus proches de la question (produit scalaire de vecteurs normalisés).
    func nearest(_ query: [Float], in libraries: Set<UUID>, limit: Int = 30) -> [Int64] {
        let q = Self.normalized(query)
        lock.lock(); let snapshot = index; lock.unlock()
        var scored: [(Int64, Float)] = []
        scored.reserveCapacity(snapshot.count)
        for (id, entry) in snapshot where libraries.contains(entry.library) {
            var s: Float = 0
            let v = entry.vector
            for i in 0..<min(v.count, q.count) { s += v[i] * q[i] }
            scored.append((id, s))
        }
        return scored.sorted { $0.1 > $1.1 }.prefix(limit).map(\.0)
    }

    /// Passages d'autres documents liés à celui-ci par le sens (trois au plus), dans ces bibliothèques.
    func linked(to id: Int64, in libraries: Set<UUID>) -> [Int64] {
        let key = "\(id)|" + libraries.map(\.uuidString).sorted().joined(separator: ",")
        lock.lock()
        if let known = linkCache[key] { lock.unlock(); return known }
        let (snapshot, files, spread) = (index, fileOf, self.spread)
        lock.unlock()
        guard spread > 0, snapshot[id] != nil else { return [] }
        let nodes = snapshot.compactMap { entry -> PassageLinks.Node? in
            guard libraries.contains(entry.value.library), let file = files[entry.key] else { return nil }
            return PassageLinks.Node(id: entry.key, file: file, vector: entry.value.vector)
        }
        let found = PassageLinks.links(of: id, in: nodes, spread: spread)
        // Les vecteurs ont pu changer pendant le calcul : on ne garde que ce qui vaut encore.
        lock.lock()
        if self.spread == spread { linkCache[key] = found }
        lock.unlock()
        return found
    }

    /// Vecteur de la question, gardé en mémoire pour les frappes répétées.
    func queryVector(_ text: String) async throws -> [Float] {
        let key = EmbeddingConfig.modelKey + "|" + text
        if let cached = await MainActor.run(body: { self.queryCache[key] }) { return cached }
        let vector = try await Embedder.embed([text], inputType: "query").first ?? []
        await MainActor.run {
            if self.queryCache.count > 300 { self.queryCache.removeAll() }
            self.queryCache[key] = vector
        }
        return vector
    }

    // MARK: Fusion

    /// Classement mêlé : rang dans la recherche par mots et rang dans la recherche par le sens
    /// (fusion par rangs réciproques, k = 60), une page au plus.
    static func fuse(words: [PassageHit], semantic: [Int64], limit: Int = 24) -> [PassageHit] {
        var score: [Int64: Double] = [:]
        for (i, hit) in words.enumerated() { score[hit.id, default: 0] += 1 / (60 + Double(i + 1)) }
        for (i, id) in semantic.enumerated() { score[id, default: 0] += EmbeddingConfig.semanticWeight / (60 + Double(i + 1)) }
        let known = Dictionary(words.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let extra = LibraryStore.shared.hits(for: semantic.filter { known[$0] == nil })
        let all = known.merging(Dictionary(extra.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })) { a, _ in a }
        var seen = Set<String>()
        var result: [PassageHit] = []
        for (id, _) in score.sorted(by: { $0.value > $1.value }) {
            guard let hit = all[id], seen.insert("\(hit.path)#\(hit.page)").inserted || hit.page == 0 else { continue }
            result.append(hit)
            if result.count == limit { break }
        }
        return result
    }

    // MARK: SQLite

    static func hash(model: String, text: String) -> String {
        SHA256.hash(data: Data((model + "\n" + text).utf8)).map { String(format: "%02x", $0) }.joined()
    }

    static func normalized(_ v: [Float]) -> [Float] {
        let n = v.reduce(0) { $0 + $1 * $1 }.squareRoot()
        return n > 0 ? v.map { $0 / n } : v
    }

    private static let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    private func exec(_ sql: String, _ args: [String] = []) { query(sql, args) { _ in } }

    private func insert(hash: String, model: String, vector: [Float]) {
        guard let db else { return }
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, "INSERT OR REPLACE INTO vectors(hash, model, vector) VALUES (?, ?, ?)", -1, &stmt, nil) == SQLITE_OK,
              let stmt else { return }
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_text(stmt, 1, hash, -1, Self.transient)
        sqlite3_bind_text(stmt, 2, model, -1, Self.transient)
        vector.withUnsafeBytes { raw in _ = sqlite3_bind_blob(stmt, 3, raw.baseAddress, Int32(raw.count), Self.transient) }
        sqlite3_step(stmt)
    }

    private func query(_ sql: String, _ args: [String], _ row: (OpaquePointer) -> Void) {
        guard let db else { return }
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { return }
        defer { sqlite3_finalize(stmt) }
        for (i, arg) in args.enumerated() { sqlite3_bind_text(stmt, Int32(i + 1), arg, -1, Self.transient) }
        while sqlite3_step(stmt) == SQLITE_ROW { row(stmt) }
    }

    private static func text(_ row: OpaquePointer, _ column: Int32) -> String {
        sqlite3_column_text(row, column).map { String(cString: $0) } ?? ""
    }

    private static func floats(_ row: OpaquePointer, _ column: Int32) -> [Float] {
        let count = Int(sqlite3_column_bytes(row, column)) / MemoryLayout<Float>.size
        guard count > 0, let raw = sqlite3_column_blob(row, column) else { return [] }
        return Array(UnsafeBufferPointer(start: raw.assumingMemoryBound(to: Float.self), count: count))
    }
}
