import Foundation
import Network

/// Ce que le Mac annonce chaque seconde.
struct MacState: Decodable, Equatable {
    var slideshow = false
    var elapsed = 0
    var remaining: Int?
    var timerRunning = false
    var drawing = false
    var captions = false
    var audienceQR: Bool?
    var questions: Int?
    var index: Int?
    var count: Int?
    var title: String?
    var notes: String?
    var next: String?
    var mac: String?
    /// Le Mac reste relié à l'iPhone quand la télécommande est fermée.
    var linked: Bool?
    /// Où retrouver le Mac la prochaine fois : son adresse, et son nom sur le réseau.
    var host: String?
    var name: String?
    /// Toutes ses adresses : réseau local, Tailscale.
    var routes: [String]?
    /// Change avec les post-it et les tâches du Mac.
    var notebook: Int?
    /// Change avec les bibliothèques du Mac et ses réponses préparées.
    var shelf: Int?
    /// Le Mac est en mode écoute.
    var listening: Bool?
}

struct AudienceQuestion: Decodable, Identifiable, Equatable {
    let id: Int
    var text: String
    var votes: Int
    var answered: Bool
}

enum MacCommand: String {
    case next, prev, first, draw, clear, timer, captions, spotlight, qr
}

/// Demandes courtes au Mac, par la liaison chiffrée du QR code.
struct MacClient: Sendable {
    enum Failure: Error, Equatable {
        /// Pas de réponse : autre réseau, Mac en veille, télécommande arrêtée.
        case unreachable
        /// Le Mac répond, mais refuse la clé : la télécommande a été relancée, son QR code a changé.
        case expired
        /// Il répond, mais n'a pas ce document, ou le trouve trop lourd.
        case missing, tooLarge
    }

    let link: RemoteLink

    func state() async throws -> MacState { try await decode("/state") }

    func send(_ command: MacCommand) async throws -> MacState { try await decode("/cmd?c=\(command.rawValue)") }

    func questions() async throws -> [AudienceQuestion] {
        let list: Questions = try await decode("/questions")
        return list.questions
    }

    func toggleAnswered(_ id: Int) async throws -> [AudienceQuestion] {
        let list: Questions = try await decode("/answer?id=\(id)")
        return list.questions
    }

    func libraries() async throws -> [VaultLibrary] { try await decode("/libraries") }

    /// Ce que contiennent les bibliothèques, puis le texte des documents qui ont changé.
    func catalog() async throws -> ShelfCatalog { try await decode("/shelf", patience: 20) }
    func passages(_ order: ShelfOrder) async throws -> [ShelfPassage] { try await decode("/shelf", body: order, patience: 30) }

    /// Pose la question, ou demande où en est la réponse : le Mac reconnaît son numéro et ne la rédige qu'une fois.
    func ask(_ question: VaultRequest) async throws -> VaultAnswer { try await decode("/question", body: question) }

    // MARK: Écoute

    func suggest(_ request: SuggestionRequest) async throws -> Suggestion { try await decode("/suggest", body: request) }

    enum ListeningOrder: Equatable {
        case start, stop, now, answer(UUID, fresh: Bool), dismiss(UUID)

        var query: [String: String] {
            switch self {
            case .start: ["do": "start"]
            case .stop: ["do": "stop"]
            case .now: ["do": "now"]
            case .answer(let id, let fresh): ["do": "answer", "id": id.uuidString, "fresh": fresh ? "1" : "0"]
            case .dismiss(let id): ["do": "dismiss", "id": id.uuidString]
            }
        }
    }

    /// Donne un ordre à l'écoute du Mac (nil : aucun) et rend ce qu'elle a trouvé.
    func listening(_ order: ListeningOrder?) async throws -> MacListening { try await decode(Self.path("/listening", order?.query ?? [:])) }

    // MARK: Documents

    func folder(_ path: String, in library: UUID) async throws -> VaultFolder {
        try await decode(Self.path("/documents", ["in": library.uuidString, "path": path]), patience: 15)
    }

    func search(_ text: String, in library: UUID?) async throws -> [VaultFile] {
        try await decode(Self.path("/documents", ["q": text, "in": library?.uuidString]), patience: 15)
    }

    /// Le contenu d'un document, ou d'une image qu'il cite. Un fichier resté dans le nuage peut mettre du temps à arriver.
    func document(_ file: VaultFile, image: String? = nil) async throws -> Data {
        try await get(Self.path("/document", ["in": file.library.uuidString, "path": file.path, "image": image]), patience: 40)
    }

    /// Le document désigné par un lien de `file`.
    func linked(_ target: String, from file: VaultFile) async throws -> VaultFile {
        try await decode(Self.path("/link", ["in": file.library.uuidString, "path": file.path, "to": target]), patience: 15)
    }

    // MARK: Carnet

    func notebook() async throws -> NotebookPage { try await decode("/notes") }

    func change(_ change: NotebookChange) async throws -> NotebookPage { try await decode("/notes", body: change) }

    // MARK: Demandes

    private static func path(_ route: String, _ query: [String: String?]) -> String {
        var url = URLComponents()
        url.path = route
        url.queryItems = query.compactMap { name, value in value.map { URLQueryItem(name: name, value: $0) } }
        return url.string ?? route
    }

    private struct Questions: Decodable { var questions: [AudienceQuestion] }

    private func decode<T: Decodable>(_ path: String, body: (any Encodable)? = nil, patience: Double = 5) async throws -> T {
        let data = try await get(path, body: body.map { try JSONEncoder().encode($0) }, patience: patience)
        guard let value = try? JSONDecoder().decode(T.self, from: data) else { throw Failure.unreachable }
        return value
    }

    /// `patience` : secondes sans rien recevoir avant d'abandonner.
    private func get(_ path: String, body: Data? = nil, patience: Double = 5) async throws -> Data {
        let request = Request(link: link, path: path, body: body, patience: patience)
        return try await withTaskCancellationHandler {
            try await withCheckedContinuation { request.start($0) }.get()
        } onCancel: {
            request.finish(.failure(.unreachable))
        }
    }

    /// Une demande et sa réponse, sur sa propre connexion. Le Mac a plusieurs adresses (Wi-Fi, Tailscale, son nom) :
    /// l'iPhone essaie la dernière qui a marché, puis les autres presque aussitôt, et garde la première qui s'ouvre.
    /// La demande ne part qu'une fois, sur celle-là : un ordre n'est jamais envoyé deux fois.
    private final class Request: @unchecked Sendable {
        private var waiting: [NWConnection]
        private var tried: [NWConnection] = []
        private var connection: NWConnection?
        private var refused = false
        private let message: Data
        private let patience: Double
        private var lastNews = Date()
        private let queue = DispatchQueue(label: "TouchPresent.link")
        private var continuation: CheckedContinuation<Result<Data, Failure>, Never>?
        private var finished = false
        /// Avance laissée à une adresse avant d'essayer la suivante en même temps.
        private static let head = 0.35

        init(link: RemoteLink, path: String, body: Data?, patience: Double) {
            let head = "\(body == nil ? "GET" : "POST") \(path) HTTP/1.1\r\nHost: mac\r\nContent-Length: \(body?.count ?? 0)\r\n\r\n"
            message = Data(head.utf8) + (body ?? Data())
            self.patience = patience
            waiting = link.routes.map {
                NWConnection(host: NWEndpoint.Host($0), port: NWEndpoint.Port(rawValue: link.port) ?? .any,
                             using: RemoteLink.parameters(secret: link.secret))
            }
        }

        func start(_ continuation: CheckedContinuation<Result<Data, Failure>, Never>) {
            queue.async { [self] in
                guard !finished else { return continuation.resume(returning: .failure(.unreachable)) }
                self.continuation = continuation
                tryNext()
                watch(after: 5)
            }
        }

        private func tryNext() {
            guard !finished, connection == nil, !waiting.isEmpty else { return }
            let next = waiting.removeFirst()
            tried.append(next)
            next.stateUpdateHandler = { [weak self, weak next] state in
                guard let self, let next, connection == nil || connection === next else { return }
                switch state {
                case .ready: open(next)
                // En attente : le Mac refuse la connexion ou n'est pas sur ce réseau. Inutile d'insister, on redemandera.
                case .waiting(let error), .failed(let error):
                    if case .tls = error { refused = true }
                    drop(next)
                default: break
                }
            }
            next.start(queue: queue)
            queue.asyncAfter(deadline: .now() + Self.head) { [weak self] in self?.tryNext() }
        }

        /// La première adresse qui répond : les autres essais s'arrêtent, la demande part.
        private func open(_ winner: NWConnection) {
            guard !finished, connection == nil else { return }
            connection = winner
            tried.filter { $0 !== winner }.forEach(Self.close)
            tried = [winner]
            waiting = []
            lastNews = Date()
            winner.send(content: message, completion: .contentProcessed { _ in })
            receive(Data())
        }

        private func drop(_ lost: NWConnection) {
            Self.close(lost)
            tried.removeAll { $0 === lost }
            if !waiting.isEmpty { tryNext() } else if tried.isEmpty { finish(.failure(refused ? .expired : .unreachable)) }
        }

        private static func close(_ connection: NWConnection) {
            connection.stateUpdateHandler = nil
            connection.cancel()
        }

        /// Cinq secondes pour se connecter, puis la patience demandée entre deux nouvelles : un gros document a le temps
        /// d'arriver, un Mac muet est vite oublié.
        private func watch(after delay: Double) {
            queue.asyncAfter(deadline: .now() + delay) { [weak self] in
                guard let self, !finished else { return }
                let left = connection == nil ? 0 : patience - Date().timeIntervalSince(lastNews)
                if left <= 0.05 { finish(.failure(connection == nil && refused ? .expired : .unreachable)) } else { watch(after: left) }
            }
        }

        private func receive(_ data: Data) {
            connection?.receive(minimumIncompleteLength: 1, maximumLength: 262_144) { [weak self] chunk, _, complete, error in
                guard let self else { return }
                lastNews = Date()
                var data = data
                if let chunk { data.append(chunk) }
                if complete || error != nil {
                    finish(Self.body(of: data))
                } else if data.count > 45_000_000 {
                    finish(.failure(.unreachable))
                } else {
                    receive(data)
                }
            }
        }

        /// Corps d'une réponse reçue en entier.
        private static func body(of response: Data) -> Result<Data, Failure> {
            guard let end = response.range(of: Data("\r\n\r\n".utf8)) else { return .failure(.unreachable) }
            let head = String(decoding: response[..<end.lowerBound], as: UTF8.self)
            if head.hasPrefix("HTTP/1.1 404") { return .failure(.missing) }
            if head.hasPrefix("HTTP/1.1 413") { return .failure(.tooLarge) }
            guard head.hasPrefix("HTTP/1.1 200") else { return .failure(.unreachable) }
            let body = Data(response[end.upperBound...])
            let length = head.components(separatedBy: "\r\n").first { $0.lowercased().hasPrefix("content-length:") }
                .flatMap { Int($0.dropFirst(15).trimmingCharacters(in: .whitespaces)) }
            return length == body.count ? .success(body) : .failure(.unreachable)
        }

        func finish(_ result: Result<Data, Failure>) {
            queue.async { [self] in
                guard !finished else { return }
                finished = true
                tried.forEach(Self.close)
                tried = []
                waiting = []
                continuation?.resume(returning: result)
                continuation = nil
            }
        }
    }
}
