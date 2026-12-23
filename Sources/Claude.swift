import AppKit
import Security
import SwiftUI

// MARK: - Réglages et clé

/// Réponses rédigées par Claude à partir des passages trouvés. Désactivé par défaut :
/// chaque utilisateur active l'option et fournit sa propre clé API, rangée dans le Trousseau.
enum ClaudeConfig {
    struct Model { let id: String; let name: String; let note: String }

    static let models = [
        Model(id: "claude-sonnet-5-6", name: "Sonnet 5.6", note: String(localized: "environ 1 centime par réponse")),
        Model(id: "claude-haiku-5-5", name: "Haiku 5.5", note: String(localized: "le plus rapide, moins d'un dixième de centime")),
        Model(id: "claude-opus-5-6", name: "Opus 5.6", note: String(localized: "le plus fin, environ 2 centimes")),
    ]
    static let defaultModel = "claude-sonnet-5-6"
    /// Modèles qui ne sont plus proposés mais peuvent encore répondre (l'API repasse à un modèle précédent sur certains refus).
    private static let formerNames = ["claude-sonnet-5-5": "Sonnet 5.5", "claude-sonnet-5": "Sonnet 5",
                                      "claude-opus-5-5": "Opus 5.5", "claude-opus-5": "Opus 5", "claude-opus-4-8": "Opus 4.8"]
    /// Passages envoyés avec la question.
    static let passageCount = 8
    /// Images des passages jointes à la question, pour que l'IA les voie (Claude et Gemini ; activé par défaut).
    static var sendsImages: Bool { UserDefaults.standard.object(forKey: "answerImages") as? Bool ?? true }
    static let pictureCount = 2
    /// Recherche Web de Claude pour une question posée sans passage à l'appui (facturée à la recherche ; activée par défaut).
    static var searchesWeb: Bool { UserDefaults.standard.object(forKey: "answerWeb") as? Bool ?? true }
    /// Schémas, graphiques et tableaux dessinés dans les réponses (activés par défaut).
    static var drawsVisuals: Bool { UserDefaults.standard.object(forKey: "answerVisuals") as? Bool ?? true }
    /// Recherches au plus pour une question.
    static let webSearchCount = 3
    /// La question part-elle avec la recherche Web ? Claude seulement, et seulement sans document à l'appui.
    static func usesWeb(open: Bool, passages: Int) -> Bool { provider == .claude && open && passages == 0 && searchesWeb }

    /// Qui rédige : Claude (API d'Anthropic), Gemini (Google AI Studio) ou un modèle du serveur local (Qwen, Gemma… via Ollama).
    enum Provider: String { case claude, gemini, local }
    static var provider: Provider {
        UserDefaults.standard.string(forKey: "answerProvider").flatMap(Provider.init) ?? .claude
    }
    static var providerTitle: String {
        switch provider {
        case .claude: return "Claude"
        case .gemini: return "Gemini"
        case .local: return String(localized: "Modèle local")
        }
    }

    static var enabled: Bool { UserDefaults.standard.bool(forKey: "claudeEnabled") }
    /// Capture → IA : toujours une API en ligne, jamais le modèle local. Réglage « visionProvider » :
    /// auto (Claude d'abord, Gemini s'il n'y a pas de clé Claude), claude ou gemini.
    enum VisionProvider { case claude, gemini }
    static var visionChoice: String { UserDefaults.standard.string(forKey: "visionProvider") ?? "auto" }
    static var visionProvider: VisionProvider? {
        switch visionChoice {
        case "claude": return KeyVault.has(.claude) ? .claude : nil
        case "gemini": return KeyVault.has(.google) ? .gemini : nil
        default: return KeyVault.has(.claude) ? .claude : KeyVault.has(.google) ? .gemini : nil
        }
    }
    /// Modèle Gemini des réponses, de la capture et du prompteur (offre gratuite d'AI Studio possible).
    static let geminiModel = "gemini-3.8-flash"
    static var model: String { offered(UserDefaults.standard.string(forKey: "claudeModel")) }
    /// Le modèle enregistré s'il est toujours proposé, sinon le modèle actuel de la même famille (Opus 5.5 → Opus 5.6),
    /// ou celui par défaut.
    static func offered(_ id: String?) -> String {
        guard let id else { return defaultModel }
        if models.contains(where: { $0.id == id }) { return id }
        let family = id.split(separator: "-").prefix(2).joined(separator: "-") + "-"
        return models.first { $0.id.hasPrefix(family) }?.id ?? defaultModel
    }
    static var ready: Bool {
        guard enabled else { return false }
        switch provider {
        case .claude: return KeyVault.has(.claude)
        case .gemini: return KeyVault.has(.google)
        case .local: return !LocalServer.baseURL.isEmpty
        }
    }

    /// Vérifie le fournisseur sans rien rédiger ni facturer : la liste des modèles de l'API d'Anthropic
    /// (ce qui valide la clé), ou celle du serveur local (le modèle choisi doit y être).
    static func test() async -> (ok: Bool, message: String) {
        if provider == .local {
            do {
                let names = try await LocalServer.models()
                let model = LocalServer.chatModel
                return names.contains(model)
                    ? (true, String(localized: "Le serveur local répond et propose \(model)."))
                    : (false, String(localized: "Le serveur répond, mais \(model) n'y est pas installé (ollama pull \(model))."))
            } catch {
                return (false, error.localizedDescription)
            }
        }
        if provider == .gemini {
            guard let key = KeyVault.read(.google) else { return (false, String(localized: "Aucune clé Google AI Studio : ajoutez-la ci-dessous.")) }
            // La fiche du modèle : valide la clé sans rien générer ni consommer de quota de génération.
            var request = URLRequest(url: URL(string: "https://generativelanguage.googleapis.com/v1beta/models/\(geminiModel)")!)
            request.timeoutInterval = 15
            request.setValue(key, forHTTPHeaderField: "x-goog-api-key")
            do {
                let (data, response) = try await URLSession.shared.data(for: request)
                let status = (response as? HTTPURLResponse)?.statusCode ?? 0
                guard status == 200 else {
                    return (false, GeminiClient.Failure.http(status, ClaudeAnswer.geminiDetail(String(decoding: data, as: UTF8.self))).localizedDescription)
                }
                return (true, String(localized: "Clé acceptée : \(geminiModel) est disponible. Le test n'a rien coûté."))
            } catch {
                return (false, String(localized: "Google AI Studio est injoignable (\(error.localizedDescription))."))
            }
        }
        guard let key = KeyVault.read(.claude) else { return (false, String(localized: "Aucune clé API Claude : ajoutez-la ci-dessous.")) }
        var request = URLRequest(url: URL(string: "https://api.anthropic.com/v1/models?limit=100")!)
        request.timeoutInterval = 15
        request.setValue(key, forHTTPHeaderField: "x-api-key")
        request.setValue("2026-10-21", forHTTPHeaderField: "anthropic-version")
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard status == 200 else {
                return (false, ClaudeAnswer.errorMessage(status: status, body: String(decoding: data, as: UTF8.self)))
            }
            let ids = ((try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["data"] as? [[String: Any]] ?? [])
                .compactMap { $0["id"] as? String }
            return ids.contains(model)
                ? (true, String(localized: "Clé acceptée : \(name(model)) est disponible. Le test n'a rien coûté."))
                : (true, String(localized: "Clé acceptée. Le test n'a rien coûté."))
        } catch {
            return (false, String(localized: "L'API d'Anthropic est injoignable (\(error.localizedDescription))."))
        }
    }

    static func name(_ id: String) -> String {
        models.first { id.hasPrefix($0.id) }?.name
            ?? formerNames.filter { id.hasPrefix($0.key) }.max { $0.key.count < $1.key.count }?.value ?? id
    }
}

// MARK: - Réponse en direct

/// Une question, les passages envoyés et la réponse qui arrive au fil de l'eau.
/// Les passages sont transmis comme résultats de recherche : Claude cite ceux qu'il utilise.
final class ClaudeAnswer: ObservableObject {
    enum State: Equatable { case idle, waiting, streaming, done, failed(String) }

    struct Segment {
        var text: String
        /// Indices dans `passages` des sources citées par ce morceau de texte.
        var sources: [Int] = []
        /// Indices dans `webSources` des pages Web citées par ce morceau de texte.
        var web: [Int] = []
    }

    /// Page trouvée par la recherche Web et citée dans la réponse.
    struct WebSource: Equatable {
        let url: URL
        let title: String
        var host: String { (url.host ?? url.absoluteString).replacingOccurrences(of: "^www\\.", with: "", options: .regularExpression) }
    }

    @Published private(set) var state: State = .idle
    @Published private(set) var segments: [Segment] = []
    @Published private(set) var passages: [PassageHit] = []
    @Published private(set) var question = ""
    @Published private(set) var modelName = ""
    @Published private(set) var providerTitle = "Claude"
    /// Capture envoyée avec la question (réponse sur une image, sans passages).
    @Published private(set) var image: CGImage?
    /// Images des passages envoyées avec la question : l'IA les a vues.
    @Published private(set) var sentPictures: [URL] = []
    /// La recherche Web était proposée à l'IA pour cette question.
    @Published private(set) var web = false
    /// Pages Web citées, dans l'ordre de leur première citation (numérotées après les passages).
    @Published private(set) var webSources: [WebSource] = []
    /// Recherche en cours : sa requête (« » tant qu'elle n'est pas connue), nil sinon.
    @Published private(set) var searching: String?
    /// Recherches abouties : c'est ce qui est facturé.
    @Published private(set) var webSearches = 0
    /// Index du bloc dans le flux → requête de recherche en cours d'arrivée (JSON partiel).
    private var queryBlocks: [Int: String] = [:]
    /// Un résultat de recherche vient d'arriver : le texte qui suit commence un nouveau paragraphe.
    private var afterSearch = false
    /// Modèle local : texte brut reçu, où les sources sont notées [n].
    private var local = false
    /// Réponse de Gemini (capture sans clé Claude).
    private var gemini = false
    private var raw = ""
    @Published private(set) var note: String?
    /// Question ouverte, posée depuis la recherche du lanceur : la réponse peut ne citer aucun document.
    @Published private(set) var open = false
    /// Réponse étendue ou experte : étape en cours, mode et rapport écrit.
    @Published private(set) var stage: String?
    @Published private(set) var mode: AnswerMode = .simple
    @Published private(set) var reportURL: URL?
    @Published private(set) var deep: DeepResult?

    /// Une question déjà répondue de la conversation, avec ce qui était parti avec elle.
    struct Turn: Identifiable {
        let id: Int
        let question: String
        let text: String
        /// Ses propres passages : ils suivent ceux des questions d'avant dans `ClaudeAnswer.passages`.
        var passages: [PassageHit] = []
        var pictures: [SentPicture] = []
    }
    /// Questions précédentes, quand on enchaîne avec une question de suivi.
    @Published private(set) var turns: [Turn] = []
    /// Au-delà, chaque question renverrait trop de texte : on repart d'une nouvelle question.
    static let maxTurns = 10
    /// Passages et images partis avec la question en cours seulement.
    private var ownPassages: [PassageHit] = []
    private var ownPictures: [SentPicture] = []

    /// La réponse est là : une question de suivi peut partir.
    var canFollowUp: Bool { state == .done && (!direct || ClaudeConfig.enabled && ClaudeConfig.ready) && !plainText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && turns.count < Self.maxTurns }

    private var task: Task<Void, Never>?
    /// Index du bloc dans le flux → index du segment.
    private var blocks: [Int: Int] = [:]

    /// Sources citées, dans l'ordre de leur première citation (numérotées 1, 2, 3…).
    var cited: [Int] {
        var seen: [Int] = []
        for index in segments.flatMap(\.sources) where !seen.contains(index) { seen.append(index) }
        return seen
    }

    /// Nombre de sources numérotées : les passages cités, puis les pages Web.
    var sourceCount: Int { cited.count + webSources.count }
    /// Page Web de la source numéro `number` (0 = la première source), si c'en est une.
    func webSource(_ number: Int) -> WebSource? {
        let index = number - cited.count
        return webSources.indices.contains(index) ? webSources[index] : nil
    }

    var plainText: String { segments.map(\.text).joined() }
    /// La réponse telle qu'elle se colle ailleurs : la météo y devient une phrase, avec sa source.
    var copyText: String { ClaudeRender.copyText(plainText) }
    /// Carte ouverte depuis le lanceur, sans IA (« météo Lyon »).
    @Published private(set) var direct = false
    /// Le projet dont parle la conversation : ses questions de suivi y puisent encore.
    private(set) var project: ProjectBrief? { didSet { about = project?.project.name } }
    /// Nom du projet, connu avant même que ses éléments soient lus.
    @Published private(set) var about: String?

    func showWeather(_ question: String, _ query: WeatherQuery) {
        begin(question, passages: [])
        open = true
        direct = true
        providerTitle = String(localized: "Météo")
        modelName = WeatherStore.source.title
        segments = [Segment(text: "```meteo\nville: \(query.city)\njour: \(query.day)\n```")]
        state = .done
    }

    /// `open` : question posée depuis la recherche, à laquelle l'IA peut répondre sans passage.
    /// `project` : la question porte sur ce projet, la consigne qui part avec elle le dit.
    func ask(_ question: String, passages: [PassageHit], open: Bool = false, project: ProjectBrief? = nil) {
        begin(question, passages: passages)
        ownPassages = passages
        self.project = project
        self.open = open
        send(question, passages: passages, history: [])
    }

    /// Le projet est encore en lecture : la question partira ensuite, avec `ask`.
    func prepare(_ question: String, about name: String) {
        begin(question, passages: [])
        open = true
        about = name
    }

    /// Question de suivi : les questions et réponses d'avant repartent avec elle. `fresh` : passages trouvés pour elle,
    /// ajoutés à ceux déjà envoyés.
    func followUp(_ question: String, passages fresh: [PassageHit]) {
        guard canFollowUp else { return }
        let history = turns + [Turn(id: turns.count, question: self.question, text: plainText, passages: ownPassages, pictures: ownPictures)]
        let (open, image, seen, sent, project) = (self.open, self.image, passages, sentPictures, self.project)
        let known = Set(seen.map(\.id))
        let added = fresh.filter { !known.contains($0.id) }
        begin(question, passages: seen + added)
        ownPassages = added
        turns = history
        if let image {
            askAbout(image, question, history: history)
            return
        }
        self.open = open
        self.project = project
        sentPictures = sent
        send(question, passages: added, history: history)
    }

    private func send(_ asked: String, passages: [PassageHit], history: [Turn]) {
        let question = (project.map { ProjectBrief.rule($0.project) } ?? "") + asked
        let open = self.open
        var key = ""
        if gemini {
            guard let found = KeyVault.read(.google) else {
                state = .failed(String(localized: "Aucune clé Google AI Studio : ajoutez-la dans Réglages › IA."))
                return
            }
            key = found
        } else if !local {
            guard let found = KeyVault.read(.claude) else {
                state = .failed(String(localized: "Aucune clé API : ajoutez-la dans Réglages › IA."))
                return
            }
            key = found
        }
        // Un modèle local ne reçoit que le texte : la plupart ne lisent pas les images.
        let targets = !local && ClaudeConfig.sendsImages ? Self.pictureTargets(passages) : []
        let (gemini, local) = (gemini, local)
        let web = ClaudeConfig.usesWeb(open: open, passages: self.passages.count)
        self.web = web
        task = Task { [weak self] in
            let pictures = await Self.load(targets, passages: passages)
            guard !Task.isCancelled else { return }
            if !pictures.isEmpty {
                await MainActor.run {
                    self?.ownPictures = pictures
                    self?.sentPictures += pictures.map(\.url)
                }
            }
            let request: URLRequest
            if gemini {
                request = Self.geminiAnswerRequest(question: question, passages: passages, key: key, open: open, pictures: pictures, history: history)
            } else if local {
                do { request = try Self.localRequest(question: question, passages: passages, open: open, history: history) }
                catch {
                    await MainActor.run { self?.fail(error.localizedDescription) }
                    return
                }
            } else {
                request = Self.request(question: question, passages: passages, key: key, open: open, pictures: pictures, web: web, history: history)
                if web {
                    // Recherche Web coupée sur le compte : la même question repart sans elle.
                    await self?.stream(request, withoutWeb: Self.request(question: question, passages: passages, key: key, open: open, pictures: pictures, history: history))
                    return
                }
            }
            await self?.stream(request)
        }
    }

    /// Image d'un passage, prête à partir avec la question.
    struct SentPicture {
        /// Rang du passage, à partir de 0.
        let rank: Int
        let title: String
        let url: URL
        let data: String
        let mediaType: String
    }

    /// Les images des premiers passages, chacune une fois, dans l'ordre des passages.
    static func pictureTargets(_ passages: [PassageHit], limit: Int = ClaudeConfig.pictureCount,
                               image: (PassageHit) -> URL? = { LibraryStore.shared.image(for: $0) }) -> [(rank: Int, url: URL)] {
        var out: [(rank: Int, url: URL)] = []
        for (rank, hit) in passages.enumerated() where out.count < limit {
            if let url = image(hit), !out.contains(where: { $0.url == url }) { out.append((rank, url)) }
        }
        return out
    }

    /// Lit et réduit les images hors du fil principal (un fichier peut être dans un dossier synchronisé).
    static func load(_ targets: [(rank: Int, url: URL)], passages: [PassageHit]) async -> [SentPicture] {
        guard !targets.isEmpty else { return [] }
        return await Task.detached(priority: .userInitiated) {
            targets.compactMap { target -> SentPicture? in
                guard passages.indices.contains(target.rank), let image = ImageText.load(target.url, side: 1568),
                      let encoded = encode(image) else { return nil }
                let hit = passages[target.rank]
                return SentPicture(rank: target.rank, title: "\(hit.title) (\(hit.fileName))", url: target.url,
                                   data: encoded.data, mediaType: encoded.mediaType)
            }
        }.value
    }

    /// Mode étendu ou expert : analyste, puis contradicteur et vérifications selon les réglages.
    func askDeep(_ question: String, passages: [PassageHit], mode: AnswerMode) {
        begin(question, passages: passages)
        ownPassages = passages
        self.mode = mode
        modelName += " · \(mode.title)"
        stage = String(localized: "Préparation des \(passages.count) passages…")
        let model = modelName
        task = Task { [weak self] in
            do {
                let result = try await DeepAnswer.run(question: question, passages: passages, mode: mode) { text in
                    await MainActor.run { self?.stage = text }
                }
                var url: URL?
                var noteText = String(localized: "Étapes : \(result.steps.joined(separator: ", ")).")
                if DeepConfig.writesReport(mode) {
                    do { url = try DeepAnswer.writeReport(result, question: question, passages: passages, model: model) }
                    catch { noteText += " " + String(localized: "Rapport non écrit (\(error.localizedDescription)).") }
                }
                await MainActor.run {
                    guard let self, !Task.isCancelled else { return }
                    self.deep = result
                    self.segments = Self.segments(fromNumbered: result.display, count: passages.count)
                    self.reportURL = url
                    self.note = noteText
                    self.stage = nil
                    self.state = .done
                }
            } catch is CancellationError {
            } catch {
                await MainActor.run {
                    guard let self, !Task.isCancelled else { return }
                    self.stage = nil
                    self.fail(error.localizedDescription)
                }
            }
        }
    }

    /// Une question sur une capture d'écran, toujours par une API en ligne : Claude, ou Gemini à défaut.
    func askImage(_ question: String, image: CGImage) {
        begin(question, passages: [])
        askAbout(image, question, history: [])
    }

    private func askAbout(_ image: CGImage, _ question: String, history: [Turn]) {
        self.image = image
        local = false
        gemini = false
        guard let provider = ClaudeConfig.visionProvider else {
            state = .failed(String(localized: "Aucune clé API pour la capture : ajoutez-la dans Réglages › IA › Capture d'écran."))
            return
        }
        guard let encoded = Self.encode(image) else { state = .failed(String(localized: "La capture n'a pas pu être préparée.")); return }
        let request: URLRequest
        switch provider {
        case .claude:
            providerTitle = "Claude"
            modelName = ClaudeConfig.name(ClaudeConfig.model)
            guard let key = KeyVault.read(.claude) else { state = .failed(String(localized: "Clé Claude illisible dans le trousseau.")); return }
            request = Self.visionRequest(question: question, image: encoded, key: key, history: history)
        case .gemini:
            gemini = true
            providerTitle = "Gemini"
            modelName = ClaudeConfig.geminiModel
            guard let key = KeyVault.read(.google) else { state = .failed(String(localized: "Clé Google AI Studio illisible dans le trousseau.")); return }
            request = Self.geminiVisionRequest(question: question, image: encoded, key: key, history: history)
        }
        task = Task { [weak self] in await self?.stream(request) }
    }

    /// Image prête à l'envoi : côté long ramené à 1568 points au plus (au-delà, l'API la réduit de toute
    /// façon), PNG pour garder le texte net, JPEG si le PNG dépasse 3,5 Mo.
    static func encode(_ image: CGImage) -> (data: String, mediaType: String)? {
        let longest = CGFloat(max(image.width, image.height))
        let scale = min(1, 1568 / longest)
        var source = image
        if scale < 1 {
            let w = Int(CGFloat(image.width) * scale), h = Int(CGFloat(image.height) * scale)
            guard let context = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                          space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
            context.interpolationQuality = .high
            context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            guard let resized = context.makeImage() else { return nil }
            source = resized
        }
        let rep = NSBitmapImageRep(cgImage: source)
        if let png = rep.representation(using: .png, properties: [:]), png.count < 3_500_000 {
            return (png.base64EncodedString(), "image/png")
        }
        guard let jpeg = rep.representation(using: .jpeg, properties: [.compressionFactor: 0.85]) else { return nil }
        return (jpeg.base64EncodedString(), "image/jpeg")
    }

    private static let visionInstructions = """
    Tu aides quelqu'un qui travaille sur son Mac : il te montre une capture d'écran (code, erreur, schéma, \
    diapositive, page web…) et te pose une question dessus. Réponds en français, directement et brièvement : \
    l'essentiel en quelques phrases, puis, si cela aide, un court exemple de code dans un bloc ```. Pas de titres. \
    Si on te demande le texte de la capture, retranscris-le fidèlement. Si un détail est illisible, dis-le \
    plutôt que de l'inventer.
    """.inAppLanguage

    /// L'image accompagne la première question ; celles de suivi ne portent que du texte.
    static func visionRequest(question: String, image: (data: String, mediaType: String), key: String, history: [Turn] = []) -> URLRequest {
        let picture: [String: Any] = ["type": "image", "source": ["type": "base64", "media_type": image.mediaType, "data": image.data]]
        let messages = conversation(history, question) { i, text in (i == 0 ? [picture] : []) + [["type": "text", "text": text]] }
        let body: [String: Any] = [
            "model": ClaudeConfig.model,
            "max_tokens": 8000,
            "stream": true,
            "fallbacks": "default",
            "output_config": ["effort": "low"],
            "system": visionInstructions + visualRule(weather: false),
            "messages": messages,
        ]
        var request = URLRequest(url: URL(string: "https://api.anthropic.com/v1/messages")!)
        request.httpMethod = "POST"
        request.timeoutInterval = 120
        request.setValue(key, forHTTPHeaderField: "x-api-key")
        request.setValue("2026-10-21", forHTTPHeaderField: "anthropic-version")
        request.setValue("server-side-fallback-2026-07-01", forHTTPHeaderField: "anthropic-beta")
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        request.httpBody = try? JSONSerialization.data(withJSONObject: body)
        return request
    }

    static func geminiVisionRequest(question: String, image: (data: String, mediaType: String), key: String, history: [Turn] = []) -> URLRequest {
        let picture: [String: Any] = ["inline_data": ["mime_type": image.mediaType, "data": image.data]]
        let contents = geminiConversation(history, question) { i, text in (i == 0 ? [picture] : []) + [["text": text]] }
        let body: [String: Any] = [
            "system_instruction": ["parts": [["text": visionInstructions + visualRule(weather: false)]]],
            "contents": contents,
            "generationConfig": ["maxOutputTokens": 8000],
        ]
        let model = ClaudeConfig.geminiModel
        var request = URLRequest(url: URL(string:
            "https://generativelanguage.googleapis.com/v1beta/models/\(model):streamGenerateContent?alt=sse")!)
        request.httpMethod = "POST"
        request.timeoutInterval = 120
        request.setValue(key, forHTTPHeaderField: "x-goog-api-key")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try? JSONSerialization.data(withJSONObject: body)
        return request
    }

    /// Remet à zéro pour une nouvelle question, sans rien envoyer.
    func begin(_ question: String, passages: [PassageHit]) {
        cancel()
        image = nil
        turns = []
        ownPassages = []
        ownPictures = []
        sentPictures = []
        web = false
        webSources = []
        searching = nil
        webSearches = 0
        queryBlocks = [:]
        afterSearch = false
        open = false
        direct = false
        project = nil
        self.question = question
        self.passages = passages
        local = ClaudeConfig.provider == .local
        gemini = ClaudeConfig.provider == .gemini
        raw = ""
        stage = nil
        mode = .simple
        reportURL = nil
        deep = nil
        providerTitle = ClaudeConfig.providerTitle
        modelName = local ? LocalServer.chatModel : gemini ? ClaudeConfig.geminiModel : ClaudeConfig.name(ClaudeConfig.model)
        state = .waiting
    }

    func cancel() {
        task?.cancel()
        task = nil
        state = .idle
        segments = []
        blocks = [:]
        note = nil
    }

    // MARK: Requête

    /// Les images des bibliothèques arrivent comme des passages ; celle d'une source citée s'affiche sous la réponse.
    private static let imageRule = """
     Un passage qui commence par « Image · » est une image de ses documents : son dossier, puis le texte lu dedans. \
    Quand une image, ou une note qui en affiche une (![…](…)), correspond à la demande, cite ce passage : l'image \
    s'affiche sous ta réponse, dis-le en une phrase. Si l'image elle-même est jointe après les passages, regarde-la \
    et explique ce qu'elle montre (les éléments, leurs liens, le sens de lecture). Sinon résume d'après le texte lu, \
    sans inventer ce que tu ne vois pas.
    """

    /// Comment écrire un dessin que l'app sait lire (réponses et diapos).
    static let mermaidRule = """
        un dessin est un seul bloc ```mermaid, de type flowchart, sequenceDiagram, stateDiagram-v2, mindmap, timeline, pie ou xychart-beta, \
        sans style ni couleur, avec 15 éléments au plus et des étiquettes courtes en français, entre guillemets dès \
        qu'elles contiennent une ponctuation. Pour xychart-beta : title "…", x-axis ["…", "…"], y-axis "unité", puis \
        bar "nom de la série" [1, 2] ou line "nom de la série" [1, 2]. Ne mets dans un graphique que des chiffres que tu \
        connais ou que le texte donné contient.
        """

    /// Ce que l'app sait dessiner. Les chiffres de la météo ne passent jamais par l'IA : elle nomme la ville, l'app fait le reste.
    static func visualRule(weather: Bool) -> String {
        var rule = ""
        if ClaudeConfig.drawsVisuals {
            rule += """
             L'app dessine tes schémas et graphiques. Quand un dessin se comprend mieux qu'un texte (architecture, étapes, \
            échanges entre systèmes, états, chronologie, répartition, évolution chiffrée), ou quand on te le demande, ajoute \
            un dessin : \(mermaidRule) Pour comparer plusieurs choses selon plusieurs critères, fais un tableau Markdown. \
            N'annonce pas le dessin et ne redis pas en texte tout ce qu'il montre.
            """
        }
        if weather, WeatherStore.enabled {
            rule += """
             Si on te demande la météo d'une ville, écris une phrase courte puis un bloc ```meteo contenant deux lignes, \
            « ville: Lyon, France » et « jour: aujourd'hui » (ou demain, samedi…) : l'app y affiche les prévisions en direct, sur sept jours. \
            Laisse « ville: » vide si aucune ville n'est donnée. N'écris aucun chiffre de météo toi-même et ne cherche pas la météo sur le Web.
            """
        }
        return rule.inAppLanguage
    }

    private static let instructions = """
    Tu aides quelqu'un qui code à retrouver une notion dans ses propres documents (cours, documentation, notes). \
    Tu reçois sa question et les passages que sa recherche a trouvés. Réponds en français, directement et brièvement : \
    l'essentiel en quelques phrases, puis, si cela aide, un court exemple de code dans un bloc ```. Pas de titres. \
    Appuie-toi uniquement sur les passages fournis. S'ils ne permettent pas de répondre, dis-le en une phrase \
    et propose un mot à chercher à la place, plutôt que de compléter avec tes connaissances. \
    S'ils ne répondent qu'en partie, réponds à cette partie et dis clairement ce qui manque. \
    Si deux passages se contredisent, signale-le et indique d'où vient chaque version. \
    Les premiers passages sont les plus pertinents ; certains sont précédés ou suivis d'un extrait de leurs voisins, \
    marqué par « … », pour le contexte.\(imageRule)
    """.inAppLanguage

    /// Les trois meilleurs passages, reclassés ou non, partent avec leurs voisins.
    static let passagesWithNeighbors = 3
    static func text(of hit: PassageHit, rank: Int) -> String {
        LibraryStore.shared.answerText(of: hit, neighbors: rank < passagesWithNeighbors)
    }

    /// `pictures` : images des passages, jointes après eux (un résultat de recherche ne contient que du texte).
    /// `web` : l'IA peut lancer quelques recherches sur le Web (outil exécuté par Anthropic, pages citées).
    /// `history` : questions et réponses d'avant, avec leurs passages. Claude numérote ses sources sur toute la
    /// conversation, dans l'ordre d'apparition : le même que celui de `passages`.
    static func request(question: String, passages: [PassageHit], key: String, open: Bool = false,
                        pictures: [SentPicture] = [], web: Bool = false, history: [Turn] = []) -> URLRequest {
        let messages = conversation(history, question) { i, text in
            i < history.count ? claudeContent(text, passages: history[i].passages, pictures: history[i].pictures)
                : claudeContent(text, passages: passages, pictures: pictures)
        }
        var body: [String: Any] = [
            "model": ClaudeConfig.model,
            "max_tokens": 8000,
            "stream": true,
            "fallbacks": "default",
            "output_config": ["effort": "low"],
            "system": system(open: open, numbered: false, web: web),
            "messages": messages,
        ]
        if web {
            body["tools"] = [["type": "web_search_20250305", "name": "web_search", "max_uses": ClaudeConfig.webSearchCount]]
        }
        var request = URLRequest(url: URL(string: "https://api.anthropic.com/v1/messages")!)
        request.httpMethod = "POST"
        request.timeoutInterval = web ? 180 : 120
        request.setValue(key, forHTTPHeaderField: "x-api-key")
        request.setValue("2026-10-21", forHTTPHeaderField: "anthropic-version")
        request.setValue("server-side-fallback-2026-07-01", forHTTPHeaderField: "anthropic-beta")
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        request.httpBody = try? JSONSerialization.data(withJSONObject: body)
        return request
    }

    /// Questions et réponses en alternance, la nouvelle question à la fin ; `content` rend le contenu de la question numéro i.
    private static func conversation(_ history: [Turn], _ question: String, content: (Int, String) -> [[String: Any]]) -> [[String: Any]] {
        var messages: [[String: Any]] = []
        for (i, turn) in history.enumerated() {
            messages.append(["role": "user", "content": content(i, turn.question)])
            messages.append(["role": "assistant", "content": [["type": "text", "text": turn.text.trimmingCharacters(in: .whitespacesAndNewlines)]]])
        }
        messages.append(["role": "user", "content": content(history.count, shownWeather(history) + question)])
        return messages
    }

    /// Les prévisions affichées plus haut, que l'IA n'a pas vues : sans elles, « et dimanche ? » resterait sans réponse.
    static func shownWeather(_ history: [Turn]) -> String {
        let texts = history.flatMap { ClaudeRender.weatherQueries(in: $0.text) }.compactMap { query in
            WeatherStore.known(query.city).map { report in
                "\(report.place.name) : maintenant \(Temperature.text(report.now.temperature)), \(report.now.sky.title) ; "
                    + report.days.indices.map { "\(report.name(of: $0, long: true)) \(report.days[$0].sky.title), \(Temperature.text(report.days[$0].low)) à \(Temperature.text(report.days[$0].high)), pluie \(Int(report.days[$0].rain * 100)) %" }.joined(separator: " ; ")
            }
        }
        return texts.isEmpty ? "" : "Prévisions déjà affichées à l'écran (tu peux t'appuyer dessus) :\n" + texts.joined(separator: "\n") + "\n\nQuestion : "
    }

    private static func geminiConversation(_ history: [Turn], _ question: String, parts: (Int, String) -> [[String: Any]]) -> [[String: Any]] {
        var contents: [[String: Any]] = []
        for (i, turn) in history.enumerated() {
            contents.append(["role": "user", "parts": parts(i, turn.question)])
            contents.append(["role": "model", "parts": [["text": turn.text]]])
        }
        contents.append(["role": "user", "parts": parts(history.count, shownWeather(history) + question)])
        return contents
    }

    /// Une question pour Claude : ses passages, leurs images, puis le texte.
    private static func claudeContent(_ question: String, passages: [PassageHit], pictures: [SentPicture]) -> [[String: Any]] {
        var content: [[String: Any]] = passages.enumerated().map { rank, hit in
            let page = hit.page > 0 ? ", p. \(hit.page)" : ""
            return [
                "type": "search_result",
                "source": "touchpresent://passage/\(hit.id)",
                "title": "\(hit.fullTitle) (\(hit.fileName)\(page))",
                "content": [["type": "text", "text": text(of: hit, rank: rank)]],
                "citations": ["enabled": true],
            ]
        }
        for picture in pictures {
            content.append(["type": "text", "text": "Image du passage « \(picture.title) » :"])
            content.append(["type": "image", "source": ["type": "base64", "media_type": picture.mediaType, "data": picture.data]])
        }
        content.append(["type": "text", "text": question])
        return content
    }

    // MARK: Flux

    /// Pour un modèle local : passages numérotés dans le message, sources rendues sous la forme [n].
    /// Règle de citation par numéro, pour les modèles qui ne citent pas d'eux-mêmes.
    private static let numberingRule = """
     Après chaque phrase qui s'appuie sur un passage, indique son numéro entre crochets, par exemple [2].     N'utilise que les numéros des passages fournis.
    """
    private static let localInstructions = instructions + numberingRule

    /// Question posée depuis la recherche du lanceur : l'IA répond d'après ses connaissances, et s'appuie
    /// sur les passages des bibliothèques quand il y en a et qu'ils répondent.
    static let openInstructions = openText(web: false)
    /// La même consigne quand l'IA peut chercher sur le Web.
    static let webInstructions = openText(web: true)

    private static func openText(web: Bool) -> String {
        let reach = web
            ? "Tu peux chercher sur le Web : fais-le pour un fait récent, qui change souvent ou dont tu n'es pas sûr, "
              + "et réponds sans chercher quand tes connaissances suffisent. N'annonce pas ta recherche : donne directement la réponse."
            : "Tu n'as pas accès au Web : pour un fait récent ou dont tu n'es pas sûr, dis-le en une phrase."
        return """
        Tu réponds à une question posée depuis le lanceur d'un Mac. Réponds en français, directement et brièvement : \
        l'essentiel en quelques phrases, puis, si cela aide, un court exemple ou un bloc de code ```. Pas de titres. \
        Quand des passages des documents de la personne accompagnent la question et y répondent, appuie-toi d'abord \
        sur eux. S'ils n'y répondent pas, n'en parle pas et réponds d'après tes connaissances. \(reach)\(imageRule)
        """.inAppLanguage
    }

    private static func system(open: Bool, numbered: Bool, web: Bool = false) -> String {
        guard open else { return (numbered ? localInstructions : instructions) + visualRule(weather: false) }
        if web { return webInstructions + visualRule(weather: true) }
        return (numbered ? openInstructions + numberingRule : openInstructions) + visualRule(weather: true)
    }

    /// Message envoyé aux modèles qui reçoivent les passages numérotés dans le texte.
    private static func numberedPrompt(question: String, passages: [PassageHit], from first: Int = 0) -> String {
        passages.isEmpty ? question : "Passages :\n\n\(numbered(passages, from: first))\n\nQuestion : \(question)"
    }

    /// Passages numérotés [1], [2]… pour les modèles qui citent leurs sources par numéro (local, Gemini).
    /// `first` : passages déjà numérotés par les questions d'avant.
    static func numbered(_ passages: [PassageHit], from first: Int = 0) -> String {
        passages.enumerated().map { i, hit in
            let page = hit.page > 0 ? ", p. \(hit.page)" : ""
            return "[\(first + i + 1)] \(hit.fullTitle) (\(hit.fileName)\(page))\n\(text(of: hit, rank: i))"
        }.joined(separator: "\n\n")
    }

    /// Réponse de Gemini à partir des passages numérotés, en flux (`streamGenerateContent?alt=sse`).
    static func geminiAnswerRequest(question: String, passages: [PassageHit], key: String, open: Bool = false,
                                    pictures: [SentPicture] = [], history: [Turn] = []) -> URLRequest {
        let contents = geminiConversation(history, question) { i, text in
            let first = history.prefix(i).map(\.passages.count).reduce(0, +)
            let own = i < history.count ? history[i].passages : passages
            let images = i < history.count ? history[i].pictures : pictures
            guard !images.isEmpty else { return [["text": numberedPrompt(question: text, passages: own, from: first)]] }
            var parts: [[String: Any]] = [["text": "Passages :\n\n\(numbered(own, from: first))"]]
            for picture in images {
                parts.append(["text": "Image du passage [\(first + picture.rank + 1)] :"])
                parts.append(["inline_data": ["mime_type": picture.mediaType, "data": picture.data]])
            }
            parts.append(["text": "Question : \(text)"])
            return parts
        }
        let cites = !passages.isEmpty || !open || history.contains { !$0.passages.isEmpty }
        let body: [String: Any] = [
            "system_instruction": ["parts": [["text": system(open: open, numbered: cites)]]],
            "contents": contents,
            "generationConfig": ["maxOutputTokens": 8000],
        ]
        var request = URLRequest(url: URL(string:
            "https://generativelanguage.googleapis.com/v1beta/models/\(ClaudeConfig.geminiModel):streamGenerateContent?alt=sse")!)
        request.httpMethod = "POST"
        request.timeoutInterval = 120
        request.setValue(key, forHTTPHeaderField: "x-goog-api-key")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try? JSONSerialization.data(withJSONObject: body)
        return request
    }

    static func localRequest(question: String, passages: [PassageHit], open: Bool = false, history: [Turn] = []) throws -> URLRequest {
        var messages: [[String: Any]] = [], first = 0
        for turn in history {
            messages.append(["role": "user", "content": numberedPrompt(question: turn.question, passages: turn.passages, from: first)])
            messages.append(["role": "assistant", "content": turn.text])
            first += turn.passages.count
        }
        let prompt = numberedPrompt(question: shownWeather(history) + question, passages: passages, from: first)
        let model = LocalServer.chatModel
        // Qwen 3 : réponse directe, sans phase de réflexion (plus rapide sur un Mac).
        let noThink = model.lowercased().contains("qwen3") ? " /no_think" : ""
        return try LocalServer.request("/chat/completions", body: [
            "model": model,
            "stream": true,
            "messages": [
                ["role": "system", "content": system(open: open, numbered: first > 0 || !passages.isEmpty || !open)],
            ] + messages + [["role": "user", "content": prompt + noThink]],
        ])
    }

    private func stream(_ request: URLRequest, withoutWeb: URLRequest? = nil) async {
        let local = self.local, gemini = self.gemini
        do {
            let (bytes, response) = try await URLSession.shared.bytes(for: request)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            if status != 200 {
                var raw = ""
                for try await line in bytes.lines { raw += line }
                if let withoutWeb, Self.refusesWeb(status: status, body: raw) {
                    await MainActor.run {
                        self.web = false
                        self.note = String(localized: "Recherche Web indisponible sur ce compte (Console Claude › Capabilities) : réponse sans recherche.")
                    }
                    await stream(withoutWeb)
                    return
                }
                let message = gemini ? GeminiClient.Failure.http(status, Self.geminiDetail(raw)).localizedDescription
                    : local ? LocalServer.Failure.http(status, LocalServer.detail(Data(raw.utf8))).localizedDescription
                    : Self.errorMessage(status: status, body: raw)
                await MainActor.run { self.fail(message) }
                return
            }
            for try await line in bytes.lines {
                if Task.isCancelled { return }
                await MainActor.run { self.receive(line) }
            }
            await MainActor.run {
                if self.state == .waiting || self.state == .streaming { self.state = .done }
            }
        } catch {
            if Task.isCancelled || (error as? URLError)?.code == .cancelled { return }
            if local {
                let message = LocalServer.Failure.unreachable(LocalServer.baseURL).localizedDescription
                await MainActor.run { self.fail(message) }
                return
            }
            let message = (error as? URLError)?.code == .notConnectedToInternet
                ? String(localized: "Pas de connexion à Internet. La recherche par mots reste disponible.")
                : String(localized: "La réponse n'a pas pu arriver (\(error.localizedDescription)).")
            await MainActor.run { self.fail(message) }
        }
    }

    private func fail(_ message: String) {
        state = .failed(message)
    }

    /// L'API refuse la demande à cause de l'outil de recherche (coupé dans la Console, ou modèle qui ne l'a pas).
    static func refusesWeb(status: Int, body: String) -> Bool {
        let text = body.lowercased()
        return status == 400 && (text.contains("web search") || text.contains("web_search"))
    }

    /// La requête d'une recherche, lue dans le JSON de l'outil (nil tant qu'il est incomplet).
    static func query(in json: String) -> String? {
        ((try? JSONSerialization.jsonObject(with: Data(json.utf8))) as? [String: Any])?["query"] as? String
    }

    /// Une ligne du flux SSE : seules les lignes « data: » portent un évènement.
    func receive(_ line: String) {
        if local { receiveLocal(line); return }
        if gemini { receiveGemini(line); return }
        guard line.hasPrefix("data:"),
              let data = line.dropFirst(5).trimmingCharacters(in: .whitespaces).data(using: .utf8),
              let event = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return }
        handle(event)
    }

    /// Flux de Gemini (`streamGenerateContent?alt=sse`) : chaque évènement porte un morceau de texte.
    private func receiveGemini(_ line: String) {
        guard state != .idle, line.hasPrefix("data:"),
              let event = try? JSONSerialization.jsonObject(with: Data(line.dropFirst(5).trimmingCharacters(in: .whitespaces).utf8))
                as? [String: Any] else { return }
        if let error = event["error"] as? [String: Any] {
            let detail = error["message"] as? String ?? String(localized: "erreur")
            fail(String(localized: "Gemini : \(detail)."))
            return
        }
        guard let candidate = (event["candidates"] as? [[String: Any]])?.first else { return }
        let parts = (candidate["content"] as? [String: Any])?["parts"] as? [[String: Any]] ?? []
        let text = parts.filter { $0["thought"] as? Bool != true }.compactMap { $0["text"] as? String }.joined()
        if !text.isEmpty {
            raw += text
            // Réponse sur des passages : les numéros [n] deviennent des sources ; sur une capture, texte brut.
            segments = passages.isEmpty
                ? [Segment(text: raw.replacingOccurrences(of: "^\\s+", with: "", options: .regularExpression))]
                : Self.segments(fromNumbered: raw, count: passages.count)
            state = .streaming
        }
        switch candidate["finishReason"] as? String {
        case "MAX_TOKENS": note = String(localized: "Réponse coupée : elle dépassait la longueur prévue.")
        case "SAFETY", "PROHIBITED_CONTENT", "BLOCKLIST": note = String(localized: "Gemini a refusé de répondre sur cette capture.")
        default: break
        }
    }

    static func geminiDetail(_ body: String) -> String {
        let json = try? JSONSerialization.jsonObject(with: Data(body.utf8)) as? [String: Any]
        return (json?["error"] as? [String: Any])?["message"] as? String ?? ""
    }

    /// Flux d'un serveur compatible OpenAI : morceaux de texte, puis « [DONE] ».
    private func receiveLocal(_ line: String) {
        guard state != .idle, line.hasPrefix("data:") else { return }
        let payload = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
        if payload == "[DONE]" { state = .done; return }
        guard let event = try? JSONSerialization.jsonObject(with: Data(payload.utf8)) as? [String: Any] else { return }
        if let error = event["error"] as? [String: Any] {
            let detail = error["message"] as? String ?? String(localized: "erreur")
            fail(String(localized: "Serveur local : \(detail)."))
            return
        }
        guard let choice = (event["choices"] as? [[String: Any]])?.first else { return }
        if let text = (choice["delta"] as? [String: Any])?["content"] as? String, !text.isEmpty {
            raw += text
            segments = Self.segments(fromNumbered: raw, count: passages.count)
            if !segments.isEmpty { state = .streaming }
        }
        if choice["finish_reason"] as? String == "length" { note = String(localized: "Réponse coupée : elle dépassait la longueur prévue.") }
    }

    /// Texte où les sources sont notées [2] ou [1, 3] → morceaux de texte et leurs sources.
    /// La réflexion éventuelle (<think>…</think>) n'est pas affichée.
    static func segments(fromNumbered raw: String, count: Int) -> [Segment] {
        var text = raw.replacingOccurrences(of: "(?s)<think>.*?</think>", with: "", options: .regularExpression)
        if let open = text.range(of: "<think>") { text = String(text[..<open.lowerBound]) }
        text = text.replacingOccurrences(of: "^\\s+", with: "", options: .regularExpression)
        guard let regex = try? NSRegularExpression(pattern: "\\s?\\[(\\d+(?:\\s*[,;]\\s*\\d+)*)\\]") else { return [Segment(text: text)] }
        let ns = text as NSString
        var result: [Segment] = []
        var cursor = 0
        for match in regex.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            let before = ns.substring(with: NSRange(location: cursor, length: match.range.location - cursor))
            let numbers = ns.substring(with: match.range(at: 1))
                .components(separatedBy: CharacterSet(charactersIn: ",; ")).compactMap { Int($0) }
                .map { $0 - 1 }.filter { (0..<count).contains($0) }
            var unique: [Int] = []
            for n in numbers where !unique.contains(n) { unique.append(n) }
            result.append(Segment(text: before, sources: unique))
            cursor = match.range.location + match.range.length
        }
        if cursor < ns.length { result.append(Segment(text: ns.substring(from: cursor))) }
        return result
    }

    /// Un évènement du flux : début de bloc, morceau de texte, citation, fin.
    func handle(_ event: [String: Any]) {
        guard state != .idle else { return }
        switch event["type"] as? String {
        case "message_start":
            if let model = (event["message"] as? [String: Any])?["model"] as? String {
                modelName = ClaudeConfig.name(model)
            }
        case "content_block_start":
            guard let index = event["index"] as? Int, let block = event["content_block"] as? [String: Any] else { return }
            switch block["type"] as? String {
            case "text":
                // Après une recherche, la réponse commence un nouveau paragraphe (pas collée à ce qui précède).
                let gap = afterSearch && !plainText.isEmpty && !plainText.hasSuffix("\n") ? "\n\n" : ""
                afterSearch = false
                segments.append(Segment(text: gap + (block["text"] as? String ?? "")))
                blocks[index] = segments.count - 1
                state = .streaming
            case "server_tool_use":
                guard block["name"] as? String == "web_search" else { break }
                queryBlocks[index] = ""
                searching = (block["input"] as? [String: Any])?["query"] as? String ?? ""
            case "web_search_tool_result":
                searching = nil
                afterSearch = true
                if let code = (block["content"] as? [String: Any])?["error_code"] as? String {
                    // Limite de recherches atteinte : l'IA conclut avec ce qu'elle a ; le reste est une panne.
                    if code != "max_uses_exceeded" {
                        note = String(localized: "La recherche sur le Web n'a pas abouti (\(code)).")
                    }
                } else {
                    webSearches += 1
                }
            case "fallback":
                if let to = (block["to"] as? [String: Any])?["model"] as? String {
                    modelName = ClaudeConfig.name(to)
                    note = String(localized: "Réponse reprise par \(ClaudeConfig.name(to)).")
                }
            default:
                break
            }
        case "content_block_delta":
            guard let index = event["index"] as? Int, let delta = event["delta"] as? [String: Any] else { return }
            if let partial = queryBlocks[index] {
                guard delta["type"] as? String == "input_json_delta" else { return }
                let json = partial + (delta["partial_json"] as? String ?? "")
                queryBlocks[index] = json
                if let query = Self.query(in: json) { searching = query }
                return
            }
            guard let segment = blocks[index] else { return }
            switch delta["type"] as? String {
            case "text_delta":
                segments[segment].text += delta["text"] as? String ?? ""
            case "citations_delta":
                let citation = delta["citation"] as? [String: Any]
                if let source = citation?["search_result_index"] as? Int {
                    if passages.indices.contains(source), !segments[segment].sources.contains(source) {
                        segments[segment].sources.append(source)
                    }
                } else if citation?["type"] as? String == "web_search_result_location",
                          let link = citation?["url"] as? String, let url = URL(string: link),
                          ["http", "https"].contains(url.scheme?.lowercased() ?? "") {
                    // Seules les adresses http(s) sont gardées : un clic les ouvre dans le navigateur.
                    let title = (citation?["title"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                    let at: Int
                    if let known = webSources.firstIndex(where: { $0.url == url }) { at = known }
                    else { webSources.append(WebSource(url: url, title: title.isEmpty ? url.absoluteString : title)); at = webSources.count - 1 }
                    if !segments[segment].web.contains(at) { segments[segment].web.append(at) }
                }
            default:
                break
            }
        case "content_block_stop":
            if let index = event["index"] as? Int, let json = queryBlocks.removeValue(forKey: index),
               let query = Self.query(in: json) { searching = query }
        case "message_delta":
            let delta = event["delta"] as? [String: Any]
            switch delta?["stop_reason"] as? String {
            case "refusal":
                let details = delta?["stop_details"] as? [String: Any]
                let why = details?["explanation"] as? String
                fail(String(localized: "Claude n'a pas répondu à cette question.") + (why.map { " \($0)" } ?? ""))
            case "max_tokens":
                note = String(localized: "Réponse coupée : elle dépassait la longueur prévue.")
            case "pause_turn":
                note = String(localized: "Recherche interrompue avant la fin : la réponse peut être incomplète.")
            default:
                break
            }
            // Le compte exact des recherches facturées, quand l'API le donne.
            if let count = ((event["usage"] as? [String: Any])?["server_tool_use"] as? [String: Any])?["web_search_requests"] as? Int {
                webSearches = count
            }
        case "message_stop":
            searching = nil
            if state == .waiting || state == .streaming { state = .done }
        case "error":
            let message = (event["error"] as? [String: Any])?["message"] as? String
            fail(message.map { String(localized: "Claude a renvoyé une erreur : \($0)") } ?? String(localized: "Claude a renvoyé une erreur."))
        default:
            break
        }
    }

    static func errorMessage(status: Int, body: String) -> String {
        let detail = (try? JSONSerialization.jsonObject(with: Data(body.utf8)) as? [String: Any])
            .flatMap { $0["error"] as? [String: Any] }?["message"] as? String ?? ""
        if detail.lowercased().contains("credit balance") {
            return String(localized: "Plus de crédit API sur ce compte : ajoutez-en dans la Console Claude.")
        }
        switch status {
        case 401: return String(localized: "Clé API refusée : vérifiez-la dans Réglages › IA.")
        case 403: return String(localized: "Cette clé n'a pas accès à ce modèle. Choisissez-en un autre dans les réglages.")
        case 429: return String(localized: "Trop de demandes d'un coup : réessayez dans un instant.")
        case 500, 502, 503, 529: return String(localized: "Claude est surchargé pour le moment : réessayez dans un instant.")
        default: return detail.isEmpty ? String(localized: "Erreur \(status) de l'API Claude.") : String(localized: "Erreur de l'API Claude : \(detail)")
        }
    }
}

// MARK: - Affichage

struct ClaudeAnswerView: View {
    @ObservedObject var answer: ClaudeAnswer
    let open: (Int) -> Void

    var body: some View {
        ScrollViewReader { proxy in
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                // Une carte météo seule porte déjà tout : sans en-tête, elle tient entière dans la fenêtre.
                if !answer.direct { header }
                if let image = answer.image {
                    Image(decorative: image, scale: 2).resizable().interpolation(.high).aspectRatio(contentMode: .fit)
                        .frame(maxHeight: 110, alignment: .leading)
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.white.opacity(0.12)))
                }
                ForEach(answer.turns) { turn in
                    asked(turn.question)
                    blocks(ClaudeRender.blocks(text: turn.text), old: true)
                    Divider().opacity(0.4)
                }
                if !answer.turns.isEmpty { asked(answer.question).id("suivi") }
                switch answer.state {
                case .failed(let message):
                    if !answer.segments.isEmpty { content }
                    Label(message, systemImage: "exclamationmark.triangle.fill")
                        .font(.system(size: 12.5)).foregroundStyle(.orange)
                case .waiting:
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text(answer.image != nil ? String(localized: "\(answer.providerTitle) regarde la capture…")
                             : answer.searching != nil ? searchingText
                             : answer.about != nil && answer.project == nil ? String(localized: "Lecture du projet « \(answer.about ?? "") »…")
                             : answer.open && answer.passages.isEmpty ? String(localized: "\(answer.providerTitle) rédige la réponse…")
                             : answer.sentPictures.count == 1 ? String(localized: "\(answer.providerTitle) lit les \(answer.passages.count) passages et regarde l'image…")
                             : answer.sentPictures.count > 1 ? String(localized: "\(answer.providerTitle) lit les \(answer.passages.count) passages et regarde les \(answer.sentPictures.count) images…")
                             : answer.stage ?? String(localized: "\(answer.providerTitle) lit les \(answer.passages.count) passages trouvés…"))
                            .font(.system(size: 12.5)).foregroundStyle(.secondary)
                    }
                default:
                    content
                    if answer.searching != nil {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small)
                            Text(searchingText).font(.system(size: 12.5)).foregroundStyle(.secondary)
                        }
                    }
                }
                if let note = answer.note {
                    Text(note).font(.system(size: 11)).foregroundStyle(.secondary)
                }
                if let report = answer.reportURL {
                    HStack(spacing: 8) {
                        Button { NSWorkspace.shared.open(report) } label: {
                            Label("Ouvrir le rapport", systemImage: "doc.richtext")
                        }
                        Button { NSWorkspace.shared.activateFileViewerSelecting([report]) } label: {
                            Label("Afficher", systemImage: "folder")
                        }
                    }
                    .buttonStyle(NacreButtonStyle(prominent: false)).font(.system(size: 12))
                }
                pictures
                if answer.sourceCount > 0 { sources }
                else if answer.open, !answer.direct, answer.state == .done {
                    Label(answer.webSearches > 0 ? String(localized: "Réponse de l'IA après recherche sur le Web, sans page citée")
                          : String(localized: "Réponse de l'IA, sans document à l'appui"), systemImage: "sparkles")
                        .font(.system(size: 11, weight: .medium)).foregroundStyle(Color.orange.opacity(0.9))
                }
            }
            .padding(.horizontal, 20).padding(.vertical, 16)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        // Question de suivi : elle vient en haut, sa réponse s'écrit dessous.
        .onChange(of: answer.turns.count) { count in
            guard count > 0 else { return }
            DispatchQueue.main.async { withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo("suivi", anchor: .top) } }
        }
        }
        .environment(\.openURL, OpenURLAction { url in
            guard url.scheme == "tpsource", let n = Int(url.host ?? "") else { return .systemAction }
            open(n - 1)
            return .handled
        })
    }

    private var searchingText: String {
        let query = answer.searching ?? ""
        return query.isEmpty ? String(localized: "\(answer.providerTitle) cherche sur le Web…")
            : String(localized: "\(answer.providerTitle) cherche sur le Web : « \(query) »…")
    }

    private var header: some View {
        HStack(spacing: 8) {
            Image(systemName: "sparkles").font(.system(size: 12, weight: .semibold)).foregroundStyle(.white)
                .frame(width: 24, height: 24).background(Circle().fill(Color.orange.opacity(0.55)))
            Text(answer.providerTitle).font(.system(size: 13, weight: .semibold))
            Text(answer.modelName).font(.system(size: 11.5)).foregroundStyle(.secondary)
            if answer.state == .streaming { ProgressView().controlSize(.mini) }
            Spacer()
            if answer.turns.isEmpty {
                Text("« \(answer.question) »").font(.system(size: 11.5)).foregroundStyle(.secondary).lineLimit(1)
            }
        }
    }

    private func asked(_ question: String) -> some View {
        Text(question).font(.system(size: 13, weight: .semibold))
            .padding(.horizontal, 12).padding(.vertical, 7)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.white.opacity(0.08)))
            .fixedSize(horizontal: false, vertical: true)
    }

    private var content: some View { blocks(ClaudeRender.blocks(answer)) }

    /// `old` : réponse d'une question précédente, un peu en retrait (les dessins, eux, gardent leurs couleurs).
    private func blocks(_ list: [ClaudeRender.Block], old: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(Array(list.enumerated()), id: \.offset) { _, block in
                switch block {
                case .prose(let text):
                    Text(text).font(.system(size: 13.5)).lineSpacing(3).textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true).opacity(old ? 0.75 : 1)
                case .visual(let visual, let code): VisualCard(visual: visual, code: code)
                case .table(let table): AnswerTableView(table: table)
                case .weather(let query): WeatherCard(query: query)
                case .pending(let text):
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text(text).font(.system(size: 12.5)).foregroundStyle(.secondary)
                    }
                case .code(let code):
                    Text(code).font(.system(size: 12, design: .monospaced)).textSelection(.enabled)
                        .padding(12).frame(maxWidth: .infinity, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.black.opacity(0.35)))
                        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.white.opacity(0.08)))
                }
            }
        }
    }

    /// Images des sources citées (ou, à défaut, l'image arrivée en tête de la recherche) ; un clic l'ouvre.
    @ViewBuilder private var pictures: some View {
        let shown = AnswerPicture.pictures(passages: answer.passages, cited: answer.cited, done: answer.state == .done && answer.turns.isEmpty)
        ForEach(shown) { picture in
            VStack(alignment: .leading, spacing: 5) {
                Button { NSWorkspace.shared.open(picture.url) } label: {
                    AsyncThumbnail(url: picture.url, side: 1600)
                        .frame(maxWidth: .infinity, maxHeight: shown.count > 1 ? 170 : 250, alignment: .leading)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(.plain)
                .help(String(localized: "Ouvrir l'image"))
                Text(picture.cited ? (answer.sentPictures.contains(picture.url)
                                      ? String(localized: "\(picture.url.lastPathComponent) · vue par l'IA") : picture.url.lastPathComponent)
                     : String(localized: "\(picture.url.lastPathComponent) · image la plus proche de la demande, non citée par l'IA"))
                    .font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
            }
        }
    }

    private var sources: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("SOURCES").font(.system(size: 10.5, weight: .semibold)).tracking(0.6).foregroundStyle(.secondary)
            ForEach(Array(answer.cited.enumerated()), id: \.element) { number, index in
                let hit = answer.passages[index]
                Button { open(number) } label: {
                    HStack(spacing: 10) {
                        Text("\(number + 1)").font(.system(size: 11, weight: .bold, design: .rounded))
                            .frame(width: 20, height: 20).background(Circle().fill(Nacre.cyan.opacity(0.35)))
                        VStack(alignment: .leading, spacing: 1) {
                            Text(hit.title).font(.system(size: 12.5, weight: .semibold)).lineLimit(1)
                            Text([hit.fileName, hit.page > 0 ? "p. \(hit.page)" : nil, hit.linked ? String(localized: "document lié") : nil]
                                .compactMap { $0 }.joined(separator: " · "))
                                .font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                        }
                        Spacer(minLength: 0)
                        if number < 9 { KeyCap(text: "⌘\(number + 1)") }
                    }
                    .padding(.horizontal, 8).padding(.vertical, 6)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .nacreHover(RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
            ForEach(Array(answer.webSources.enumerated()), id: \.offset) { index, page in
                let number = answer.cited.count + index
                Button { open(number) } label: {
                    HStack(spacing: 10) {
                        Text("\(number + 1)").font(.system(size: 11, weight: .bold, design: .rounded))
                            .frame(width: 20, height: 20).background(Circle().fill(Color.orange.opacity(0.4)))
                        VStack(alignment: .leading, spacing: 1) {
                            Text(page.title).font(.system(size: 12.5, weight: .semibold)).lineLimit(1)
                            Label(page.host, systemImage: "globe").font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                        }
                        Spacer(minLength: 0)
                        if number < 9 { KeyCap(text: "⌘\(number + 1)") }
                    }
                    .padding(.horizontal, 8).padding(.vertical, 6)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .nacreHover(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .help(page.url.absoluteString)
            }
            if answer.webSearches > 0, answer.state == .done {
                Text(answer.webSearches > 1 ? String(localized: "\(answer.webSearches) recherches sur le Web.")
                     : String(localized: "1 recherche sur le Web."))
                    .font(.system(size: 11)).foregroundStyle(.secondary).padding(.leading, 8)
            }
            let others = answer.passages.count - answer.cited.count
            if others > 0, answer.state == .done {
                Text(others > 1 ? String(localized: "\(others) autres passages lus sans être cités.")
                     : String(localized: "\(others) autre passage lu sans être cité."))
                    .font(.system(size: 11)).foregroundStyle(.secondary).padding(.leading, 8)
            }
        }
    }
}

/// Mise en forme de la réponse : texte (Markdown en ligne) et blocs de code,
/// avec un numéro cliquable après chaque passage cité.
enum ClaudeRender {
    enum Block {
        case prose(AttributedString), code(String)
        case visual(Visual, String), table(AnswerTable), weather(WeatherQuery)
        /// Dessin dont le texte arrive encore.
        case pending(String)
    }

    private static let open: Character = "\u{E000}", close: Character = "\u{E001}"

    static func blocks(_ answer: ClaudeAnswer) -> [Block] {
        let numbers = Dictionary(uniqueKeysWithValues: answer.cited.enumerated().map { ($1, $0 + 1) })
        var raw = ""
        for segment in answer.segments {
            raw += segment.text
            for source in segment.sources { if let n = numbers[source] { raw += "\(open)\(n)\(close)" } }
            for page in segment.web { raw += "\(open)\(answer.cited.count + page + 1)\(close)" }
        }
        return blocks(text: raw, streaming: answer.state == .streaming)
    }

    private static func language(_ part: String) -> String {
        part.prefix { !$0.isNewline }.trimmingCharacters(in: .whitespaces).lowercased()
    }
    private static let weatherNames: Set<String> = ["meteo", "météo", "weather"]

    /// Cartes météo d'une réponse, dans l'ordre.
    static func weatherQueries(in raw: String) -> [WeatherQuery] {
        raw.components(separatedBy: "```").enumerated().filter { $0.offset % 2 == 1 && weatherNames.contains(language($0.element)) }
            .map { WeatherQuery(block: $0.element) }
    }

    static func copyText(_ raw: String) -> String {
        var parts = raw.components(separatedBy: "```")
        for i in parts.indices where i % 2 == 1 {
            guard weatherNames.contains(language(parts[i])) else { parts[i] = "```" + parts[i] + "```"; continue }
            let query = WeatherQuery(block: parts[i])
            parts[i] = WeatherStore.known(query.city).map { report in
                "\(report.place.name) · \(report.summary(day: query.day))\n\(report.advice(for: query.day)) (\(report.source.title))"
            } ?? query.city
        }
        return parts.joined()
    }

    static func blocks(text raw: String, streaming: Bool = false) -> [Block] {
        var result: [Block] = []
        let parts = raw.components(separatedBy: "```")
        for (i, part) in parts.enumerated() {
            if i % 2 == 1 {
                let name = language(part), body = part.drop { !$0.isNewline }.dropFirst()
                    .replacingOccurrences(of: "\u{E000}[0-9]+\u{E001}", with: "", options: .regularExpression)
                let arriving = streaming && i == parts.count - 1
                if name == "mermaid", ClaudeConfig.drawsVisuals {
                    if arriving { result.append(.pending(String(localized: "Dessin en cours…"))); continue }
                    if let visual = Visual.parse(body) { result.append(.visual(visual, body.trimmingCharacters(in: .newlines))); continue }
                }
                if weatherNames.contains(name), WeatherStore.enabled {
                    result.append(arriving ? .pending(String(localized: "Lecture de la météo…")) : .weather(WeatherQuery(block: body)))
                    continue
                }
                // Bloc de code : la première ligne peut nommer le langage.
                var lines = part.components(separatedBy: "\n")
                if let first = lines.first, !first.contains(" "), lines.count > 1 { lines.removeFirst() }
                let code = lines.joined(separator: "\n").trimmingCharacters(in: .newlines)
                    .replacingOccurrences(of: "\u{E000}[0-9]+\u{E001}", with: "", options: .regularExpression)
                if !code.isEmpty { result.append(.code(code)) }
            } else {
                let text = part.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !text.isEmpty else { continue }
                // Numéros seuls après un bloc de code : les rattacher au texte qui précède.
                let onlyMarkers = text.replacingOccurrences(of: "\u{E000}[0-9]+\u{E001}", with: "", options: .regularExpression)
                    .trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                if onlyMarkers, let last = result.lastIndex(where: { if case .prose = $0 { return true } else { return false } }),
                   case .prose(let previous) = result[last] {
                    result[last] = .prose(previous + prose(text))
                } else {
                    for piece in AnswerTable.split(text) {
                        guard let rows = piece.table else { result.append(.prose(prose(piece.text))); continue }
                        let plain = rows.map { $0.map { String(prose($0.replacingOccurrences(of: "\u{E000}[0-9]+\u{E001}", with: "", options: .regularExpression)).characters) }.joined(separator: "\t") }
                        result.append(.table(AnswerTable(head: rows[0].map(cell), rows: rows.dropFirst().map { $0.map(cell) }, sides: piece.sides, plain: plain.joined(separator: "\n"))))
                    }
                }
            }
        }
        return result
    }

    private static func cell(_ text: String) -> AttributedString {
        prose(text.replacingOccurrences(of: "<br\\s*/?>", with: "\n", options: .regularExpression))
    }

    private static func prose(_ text: String) -> AttributedString {
        var result = AttributedString()
        var buffer = ""
        var marker: String?
        func flush() {
            guard !buffer.isEmpty else { return }
            let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
            result += (try? AttributedString(markdown: buffer, options: options)) ?? AttributedString(buffer)
            buffer = ""
        }
        for ch in text {
            if ch == open { flush(); marker = "" }
            else if ch == close, let n = marker {
                var chip = AttributedString(" \(n)")
                chip.font = .system(size: 10, weight: .bold, design: .rounded)
                chip.foregroundColor = Nacre.cyan
                chip.baselineOffset = 5
                chip.link = URL(string: "tpsource://\(n)")
                result += chip
                marker = nil
            } else if marker != nil { marker!.append(ch) }
            else { buffer.append(ch) }
        }
        flush()
        return result
    }
}

// MARK: - IA en ligne, sans flux

/// Une demande ponctuelle à l'IA en ligne choisie pour la capture et le prompteur :
/// Claude d'abord, Gemini (Google AI Studio) à défaut, ou celle fixée dans Réglages › IA.
enum OnlineAI {
    struct Failure: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    /// Remplace l'appel réseau dans les essais hors ligne : (consigne, message) → texte.
    static var override: ((String, String) async throws -> String)?
    /// Une IA en ligne est prête à répondre (clé Claude ou Gemini).
    static var available: Bool { override != nil || ClaudeConfig.visionProvider != nil }

    static var title: String? {
        switch ClaudeConfig.visionProvider {
        case .claude: return "Claude"
        case .gemini: return "Gemini"
        case nil: return nil
        }
    }

    static func complete(system: String, prompt: String, maxTokens: Int = 4000,
                         using chosen: ClaudeConfig.VisionProvider? = nil) async throws -> String {
        if let override { return try await override(system, prompt) }
        guard let provider = chosen ?? ClaudeConfig.visionProvider else {
            throw Failure(message: String(localized: "Aucune clé API : ajoutez une clé Claude ou Gemini dans Réglages › IA."))
        }
        let request = provider == .claude ? try claudeRequest(system: system, prompt: prompt, maxTokens: maxTokens)
            : try geminiRequest(system: system, prompt: prompt, maxTokens: maxTokens)
        let data: Data, response: URLResponse
        do { (data, response) = try await URLSession.shared.data(for: request) } catch {
            throw Failure(message: (error as? URLError)?.code == .notConnectedToInternet
                          ? String(localized: "Pas de connexion à Internet.") : String(localized: "L'IA n'a pas répondu (\(error.localizedDescription))."))
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        let body = String(decoding: data, as: UTF8.self)
        guard status == 200 else {
            throw Failure(message: provider == .claude ? ClaudeAnswer.errorMessage(status: status, body: body)
                          : GeminiClient.Failure.http(status, ClaudeAnswer.geminiDetail(body)).localizedDescription)
        }
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        let text: String
        if provider == .claude {
            if json["stop_reason"] as? String == "refusal" { throw Failure(message: String(localized: "Claude a refusé de répondre à cette demande.")) }
            text = (json["content"] as? [[String: Any]] ?? []).filter { $0["type"] as? String == "text" }
                .compactMap { $0["text"] as? String }.joined()
        } else {
            let candidate = (json["candidates"] as? [[String: Any]])?.first
            let parts = (candidate?["content"] as? [String: Any])?["parts"] as? [[String: Any]] ?? []
            text = parts.filter { $0["thought"] as? Bool != true }.compactMap { $0["text"] as? String }.joined()
        }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw Failure(message: String(localized: "L'IA a renvoyé une réponse vide.")) }
        return trimmed
    }

    private static func claudeRequest(system: String, prompt: String, maxTokens: Int) throws -> URLRequest {
        guard let key = KeyVault.read(.claude) else { throw Failure(message: String(localized: "Clé Claude illisible dans le trousseau.")) }
        let body: [String: Any] = [
            "model": ClaudeConfig.model,
            "max_tokens": maxTokens,
            "fallbacks": "default",
            "output_config": ["effort": "low"],
            "system": system,
            "messages": [["role": "user", "content": prompt]],
        ]
        var request = URLRequest(url: URL(string: "https://api.anthropic.com/v1/messages")!)
        request.httpMethod = "POST"
        request.timeoutInterval = 180
        request.setValue(key, forHTTPHeaderField: "x-api-key")
        request.setValue("2026-10-21", forHTTPHeaderField: "anthropic-version")
        request.setValue("server-side-fallback-2026-07-01", forHTTPHeaderField: "anthropic-beta")
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        return request
    }

    private static func geminiRequest(system: String, prompt: String, maxTokens: Int) throws -> URLRequest {
        guard let key = KeyVault.read(.google) else { throw Failure(message: String(localized: "Clé Google AI Studio illisible dans le trousseau.")) }
        let body: [String: Any] = [
            "system_instruction": ["parts": [["text": system]]],
            "contents": [["role": "user", "parts": [["text": prompt]]]],
            "generationConfig": ["maxOutputTokens": maxTokens],
        ]
        var request = URLRequest(url: URL(string:
            "https://generativelanguage.googleapis.com/v1beta/models/\(ClaudeConfig.geminiModel):generateContent")!)
        request.httpMethod = "POST"
        request.timeoutInterval = 180
        request.setValue(key, forHTTPHeaderField: "x-goog-api-key")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        return request
    }
}
