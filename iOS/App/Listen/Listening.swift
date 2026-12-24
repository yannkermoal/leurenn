import Foundation
import Observation

/// D'où vient la parole : le micro de l'iPhone, ou celui de la montre. Transcrite sur l'iPhone.
@MainActor
protocol SpeechSource: AnyObject {
    /// `onEnd` : l'écoute s'est arrêtée seule, avec la raison à montrer.
    func start(onDownload: @escaping @MainActor () -> Void, onText: @escaping @MainActor (EarText) -> Void,
               onEnd: @escaping (String?) -> Void) async throws
    func stop()
}

extension Microphone: SpeechSource {}

/// Le mode écoute : l'iPhone (ou le Mac) entend la conversation et repère les questions. Une réponse à dire est préparée
/// pour chacune, d'après vos bibliothèques : par l'iPhone s'il a votre clé Claude, sinon par le Mac.
@MainActor
@Observable
final class Listening {
    static let shared = Listening(client: { PairingStore.load().map(MacClient.init(link:)) }, desk: .shared,
                                  slide: { Stage.shared.page.map { $0.title + "\n" + $0.notes } })

    /// Qui écoute.
    enum Place: String { case phone, mac, watch }

    enum State: Equatable { case off, starting, on }

    private(set) var state = State.off
    private(set) var place = Listening.usual
    /// L'appareil choisi à l'écran. La montre, elle, ne prend la main que le temps d'une écoute.
    private static var usual: Place { Place(rawValue: UserDefaults.standard.string(forKey: "listenPlace") ?? "") ?? .phone }
    /// Les derniers mots entendus.
    private(set) var words = ""
    /// De la plus ancienne à la plus récente.
    private(set) var suggestions: [Suggestion] = []
    /// Le modèle de transcription se télécharge.
    private(set) var isDownloading = false
    var problem: String?
    /// Demander la réponse dès qu'une question est entendue ; sinon, un appui la demande.
    var automatic = UserDefaults.standard.object(forKey: "listenAutomatic") as? Bool ?? true {
        didSet { UserDefaults.standard.set(automatic, forKey: "listenAutomatic") }
    }
    var library: VaultLibrary?

    var isOn: Bool { state != .off }
    var latest: Suggestion? { suggestions.last { $0.state != .dismissed } }
    /// La question à montrer sur scène : la dernière de cette écoute, tant qu'elle n'a pas été masquée.
    var current: Suggestion? { latest.flatMap { hidden.contains($0.id) ? nil : $0 } }
    private var hidden: Set<UUID> = []

    func hide() { hidden = Set(suggestions.map(\.id)) }

    /// Réponses demandées toutes seules pendant une écoute : au-delà, un appui. Une écoute oubliée ne vide pas un crédit.
    static let budget = 60
    private static let kept = 40

    private let client: () -> MacClient?
    private let microphone = Microphone()
    /// Le micro ouvert en ce moment.
    private var source: any SpeechSource
    private var spotter = QuestionSpotter()
    private var requests: [UUID: SuggestionRequest] = [:]
    /// Questions posées exprès : elles gardent toujours une réponse, même « rien à répondre ».
    private var proposed: Set<UUID> = []
    private var lastText = Date.now
    private var spent = 0
    /// Demandées toutes seules, et comptées tant que l'IA est susceptible de les rédiger.
    private var charged: Set<UUID> = []
    private var work: Task<Void, Never>?

    /// L'iPhone, quand il sait répondre.
    private let desk: PhoneDesk?
    /// Ce que montre la diapo affichée.
    private let slide: () -> String?

    init(client: @escaping () -> MacClient?, desk: PhoneDesk? = nil, slide: @escaping () -> String? = { nil }) {
        self.client = client
        self.desk = desk
        self.slide = slide
        source = microphone
    }

    // MARK: Écouter

    /// `source` : le micro de la montre, quand c'est elle qui écoute.
    func start(_ place: Place? = nil, from source: (any SpeechSource)? = nil) {
        guard state == .off else { return }
        if self.place == .watch { self.place = Self.usual }
        if place == .watch {
            if self.place == .mac { clear() }
            self.place = .watch
        } else if let place { choose(place) }
        self.source = source ?? microphone
        problem = nil
        state = .starting
        spent = 0
        hide()
        work = Task { self.place == .mac ? await hearMac() : await hearHere() }
    }

    func choose(_ place: Place) {
        guard state == .off, place != self.place else { return }
        self.place = place
        UserDefaults.standard.set(place.rawValue, forKey: "listenPlace")
        // Les deux listes n'ont pas la même origine : on ne les mélange pas.
        clear()
    }

    /// Arrête d'écouter. Les réponses restent à l'écran.
    func stop() {
        guard isOn else { return }
        work?.cancel()
        work = nil
        if place != .mac { source.stop() } else {
            let client = client()
            Task { _ = try? await client?.listening(.stop) }
        }
        finish()
    }

    private func finish(_ message: String? = nil) {
        state = .off
        isDownloading = false
        words = ""
        if let message { problem = message }
    }

    /// L'app quitte l'écran : iOS coupe le micro, on le dit plutôt que de faire semblant d'écouter.
    func suspend() {
        guard isOn, place == .phone else { return }
        stop()
        problem = String(localized: "L'écoute s'arrête quand vous quittez l'app.")
    }

    func clear() {
        suggestions = []
        requests = [:]
    }

    private func hearHere() async {
        spotter = QuestionSpotter()
        spotter.french = Microphone.locale.language.languageCode?.identifier == "fr"
        do {
            try await source.start(onDownload: { [weak self] in self?.isDownloading = true },
                                   onText: { [weak self] in self?.hear($0.text, final: $0.isFinal) },
                                   onEnd: { [weak self] in self?.finish($0) })
        } catch is CancellationError { return } catch {
            return finish(error.localizedDescription)
        }
        guard !Task.isCancelled else { return source.stop() }
        isDownloading = false
        state = .on
        while !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(500))
            if Date.now.timeIntervalSince(lastText) >= 1 { spotter.pause().forEach(found) }
        }
    }

    /// Une transcription, ou un texte d'essai.
    func hear(_ text: String, final: Bool) {
        lastText = .now
        if !text.isEmpty { words = String(text.suffix(120)) }
        spotter.hear(text, final: final).forEach(found)
    }

    private func found(_ question: String) {
        let suggestion = Suggestion(question: question)
        add(suggestion, SuggestionRequest(id: suggestion.id, question: question, context: spotter.context, library: library?.id))
        guard automatic, spent < Self.budget else { return }
        spent += 1
        charged.insert(suggestion.id)
        ask(suggestion.id)
    }

    private func add(_ suggestion: Suggestion, _ request: SuggestionRequest) {
        suggestions = (suggestions + [suggestion]).suffix(Self.kept)
        requests[suggestion.id] = request
        if isOn { Haptics.play(.question) }
    }

    // MARK: Répondre

    /// Demande la réponse. `fresh` : une autre que celle préparée d'avance.
    func answer(_ id: UUID, fresh: Bool = false) {
        if place == .mac, requests[id] == nil {
            tell(.answer(id, fresh: fresh))
        } else if var request = requests[id] {
            // Un nouvel essai prend un nouveau numéro : le Mac garde la réponse de l'ancien.
            request.id = suggestion(id)?.isOver == true ? UUID() : request.id
            request.fresh = fresh || request.fresh
            requests[id] = request
            ask(id)
        }
    }

    /// « Répondre à ce qui vient d'être dit » : quand aucune question n'a été repérée.
    func answerNow() {
        guard place != .mac else { return tell(.now) }
        guard !spotter.context.isEmpty else { return }
        let suggestion = Suggestion(question: "")
        add(suggestion, SuggestionRequest(id: suggestion.id, question: "", context: spotter.context, library: library?.id))
        ask(suggestion.id)
    }

    /// Une question posée exprès, dictée à la montre : une réponse courte, à lire d'un coup d'œil.
    func propose(_ question: String) {
        let question = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !question.isEmpty else { return }
        let suggestion = Suggestion(question: question)
        proposed.insert(suggestion.id)
        add(suggestion, SuggestionRequest(id: suggestion.id, question: question, context: place == .mac ? "" : spotter.context, library: library?.id))
        ask(suggestion.id)
    }

    func dismiss(_ id: UUID) {
        suggestions.removeAll { $0.id == id }
        guard requests.removeValue(forKey: id) == nil, place == .mac else { return }
        tell(.dismiss(id))
    }

    private func suggestion(_ id: UUID) -> Suggestion? { suggestions.first { $0.id == id } }

    private func ask(_ id: UUID) {
        guard let request = requests[id] else { return }
        update(id) { $0.state = .searching; $0.message = nil }
        Task {
            if let desk, desk.leads { return await answerHere(id, request, desk) }
            var misses = 0
            while let known = requests[id], known.id == request.id {
                do {
                    guard let client = client() else { throw MacClient.Failure.unreachable }
                    let value = try await client.suggest(request)
                    misses = 0
                    receive(value, for: id, request)
                    if value.isOver { return }
                    try? await Task.sleep(for: .milliseconds(300))
                } catch {
                    // Le Mac ne répond pas : l'iPhone prend le relais s'il le peut.
                    if let desk, desk.canAnswer { return await answerHere(id, request, desk) }
                    // Un Wi-Fi qui hésite : le Mac continue de son côté, on redemande.
                    misses += 1
                    guard misses < 4 else {
                        return update(id) {
                            $0.state = .failed
                            $0.message = String(localized: "Votre Mac ne répond pas. Il prépare les réponses : gardez Leurenn ouvert dessus, sur le même Wi-Fi ou sur Tailscale. Avec votre clé Claude (Réglages › IA), l'iPhone répond sans lui.")
                        }
                    }
                    try? await Task.sleep(for: .seconds(1))
                }
            }
        }
    }

    private func answerHere(_ id: UUID, _ request: SuggestionRequest, _ desk: PhoneDesk) async {
        await desk.suggest(request, slide: slide()) { receive($0, for: id, request) }
    }

    /// Entre-temps, la question a pu être retirée ou reposée.
    private func receive(_ new: Suggestion, for id: UUID, _ request: SuggestionRequest) {
        guard requests[id]?.id == request.id else { return }
        if new.isOver, charged.remove(id) != nil, new.saved != nil { spent -= 1 }
        if new.state == .dismissed, !proposed.contains(id) { return dismiss(id) }
        update(id) { old in
            let date = old.date
            old = new
            old.id = id
            old.date = date
            if new.state == .dismissed {
                old.state = .failed
                old.message = new.message ?? String(localized: "Aucune question à laquelle répondre dans ce qui vient d'être dit.")
            }
        }
    }

    private func update(_ id: UUID, _ change: (inout Suggestion) -> Void) {
        if let index = suggestions.firstIndex(where: { $0.id == id }) { change(&suggestions[index]) }
    }

    // MARK: Le Mac écoute

    private func hearMac() async {
        var order: MacClient.ListeningOrder? = .start, misses = 0
        while !Task.isCancelled {
            do {
                guard let client = client() else { throw MacClient.Failure.unreachable }
                let now = try await client.listening(order)
                guard !Task.isCancelled else { return }
                receive(now)
                misses = 0
                // Arrêtée depuis le Mac, ou refusée par lui (micro non autorisé).
                if !now.isOn { return finish(order == .start ? String(localized: "Le Mac n'a pas pu écouter : regardez son écran.") : nil) }
                order = nil
                state = .on
            } catch {
                misses += 1
                if misses >= 4 { return finish(String(localized: "Votre Mac ne répond plus.")) }
            }
            try? await Task.sleep(for: .milliseconds(700))
        }
    }

    private func receive(_ mac: MacListening) {
        let own = suggestions.filter { requests[$0.id] != nil }
        if mac.suggestions.count + own.count > suggestions.count, state == .on { Haptics.play(.question) }
        words = mac.words
        suggestions = (mac.suggestions + own).sorted { $0.date < $1.date }
    }

    private func tell(_ order: MacClient.ListeningOrder) {
        Task {
            guard let now = try? await client()?.listening(order) else { return }
            receive(now)
            // La réponse se rédige pendant que l'écoute est arrêtée : on la suit quand même.
            while state == .off, suggestions.contains(where: { $0.state == .searching || $0.state == .writing }) {
                try? await Task.sleep(for: .milliseconds(500))
                guard let next = try? await client()?.listening(nil) else { return }
                receive(next)
            }
        }
    }
}
