import Foundation

/// L'iPhone répond lui-même : il cherche dans sa copie des bibliothèques et fait rédiger la réponse par Claude.
@MainActor
final class PhoneDesk {
    static let shared = PhoneDesk(ai: .shared, shelf: .shared, memory: .shared) { PairingStore.load() != nil }

    private let ai: PhoneAI
    private let shelf: Shelf
    /// Les réponses déjà données pendant une écoute.
    private let memory: AnswerMemory
    private let settings: UserDefaults
    private let isPaired: () -> Bool
    /// Ce qui a déjà été répondu : « Et pour les autres ? » se comprend mieux avec.
    private var answered: [(date: Date, question: String, answer: String)] = []
    static let passageCount = 8

    init(ai: PhoneAI, shelf: Shelf, memory: AnswerMemory, settings: UserDefaults = .standard, isPaired: @escaping () -> Bool) {
        self.ai = ai
        self.shelf = shelf
        self.memory = memory
        self.settings = settings
        self.isPaired = isPaired
    }

    /// L'iPhone a de quoi répondre : une clé, et la copie des bibliothèques. Relié à un Mac dont la copie n'est pas
    /// encore arrivée, il le laisse répondre : lui a les documents.
    var canAnswer: Bool { ai.hasKey && (!shelf.isEmpty || !isPaired()) }
    /// Quelqu'un peut répondre : cet iPhone ou le Mac relié.
    var hasSomeone: Bool { isPaired() || canAnswer }
    /// Il répond sans demander au Mac.
    var leads: Bool { ai.answersHere && canAnswer }

    // MARK: Une question aux bibliothèques

    /// Prévient à chaque étape ; la dernière est toujours une réponse finie ou un échec.
    func answer(_ request: VaultRequest, _ update: (VaultAnswer) -> Void) async {
        update(VaultAnswer(state: .searching))
        guard let client = ai.client else { return update(VaultAnswer(state: .failed, message: Self.noKey)) }
        let found = await material(for: request), hits = found.map(\.hit)
        guard !hits.isEmpty || !request.history.isEmpty else {
            return update(VaultAnswer(state: .done, message: shelf.isEmpty ? String(localized: "Aucune bibliothèque sur cet iPhone. Reliez votre Mac une fois pour les copier.") : nil))
        }
        var turns = request.history.map { ClaudeClient.Turn(question: $0.question, answer: $0.answer.trimmingCharacters(in: .whitespacesAndNewlines)) }
        turns.append(ClaudeClient.Turn(question: request.text, passages: found.map(\.passage)))
        var last = ClaudeDraft()
        do {
            for try await draft in client.stream(system: LibraryPrompt.instructions.inAppLanguage, turns: turns) {
                last = draft
                update(Self.answer(draft, hits, .writing))
            }
            update(Self.answer(last, hits, .done))
        } catch {
            var failed = Self.answer(last, hits, .failed)
            failed.message = error.localizedDescription
            update(failed)
        }
    }

    private static func answer(_ draft: ClaudeDraft, _ hits: [ShelfHit], _ state: VaultAnswer.State) -> VaultAnswer {
        let cited = draft.cited.filter(hits.indices.contains).map { hits[$0] }, over = state == .done
        let shown = cited.isEmpty ? (over ? Array(hits.prefix(3)) : []) : cited
        return VaultAnswer(state: state, text: draft.marked, sources: shown.enumerated().map { $1.source($0 + 1) },
                           cited: !cited.isEmpty, message: draft.note, author: draft.author)
    }

    /// Un passage retrouvé, et ce que Claude en lit.
    struct Material {
        var hit: ShelfHit
        var passage: ClaudeClient.Passage
    }

    /// Les passages de la question ; les trois meilleurs partent avec leurs voisins.
    func material(for request: VaultRequest) async -> [Material] {
        var found: [Material] = []
        for (rank, hit) in await passages(for: request).enumerated() {
            found.append(Material(hit: hit, passage: .init(title: hit.fullTitle, text: rank < 3 ? await shelf.index.widened(hit) : hit.body)))
        }
        return found
    }

    /// Les passages de la question. « Et pour les écoles ? » ne dit pas de quoi elle parle : la suite d'une conversation
    /// cherche aussi avec la question d'avant.
    private func passages(for request: VaultRequest) async -> [ShelfHit] {
        let count = Self.passageCount, own = await shelf.index.search(request.text, in: request.library, limit: count)
        guard let last = request.history.last else { return own }
        let near = await shelf.index.search(last.question + " " + request.text, in: request.library, limit: count)
        var seen = Set<Int64>()
        return Array((own.prefix(count / 2 + 1) + near + own).filter { seen.insert($0.id).inserted }.prefix(count + 2))
    }

    // MARK: Une question entendue

    /// `slide` : ce que montre la diapo affichée.
    func suggest(_ request: SuggestionRequest, slide: String?, _ update: (Suggestion) -> Void) async {
        var value = Suggestion(id: request.id, question: request.question)
        if !request.fresh, let card = PrompterMatch.best(for: request.question, in: shelf.cards, atLeast: 0.75) {
            value.question = card.question
            value.answer = card.answer
            value.prepared = true
            if !card.source.isEmpty { value.sources = [VaultAnswer.Source(id: 1, title: "", place: card.source, text: "")] }
            value.state = .done
            return update(value)
        }
        value.state = .searching
        update(value)
        guard let client = ai.listener else {
            value.state = .failed
            value.message = Self.noKey
            return update(value)
        }
        let thrift = settings.string(forKey: AnswerThrift.key).flatMap(AnswerThrift.init) ?? .off
        if request.fresh { memory.retract(request) } else if thrift != .off, let known = await recall(request) {
            value.question = known.question
            value.answer = known.answer
            value.sources = [known.source]
            value.saved = .memory
            value.message = known.told
            value.state = .done
            keep(known.question, known.answer)
            return update(value)
        }
        let around = String(request.context.suffix(300))
        var hits = request.question.isEmpty ? [] : await shelf.index.search(request.question, in: request.library, limit: 4)
        if !around.isEmpty {
            let near = await shelf.index.search(around, in: request.library, limit: 3), known = Set(hits.map(\.id))
            hits += near.filter { !known.contains($0.id) }
        }
        if thrift == .extracts, !request.fresh {
            let telling = hits.filter { DocumentExtract.fits(request.question, $0.fullTitle + "\n" + $0.body) }.prefix(2)
            if !telling.isEmpty {
                value.sources = telling.enumerated().map { rank, hit in
                    var source = hit.source(rank + 1)
                    source.text = DocumentExtract.window(hit.body, for: request.question)
                    return source
                }
                value.saved = .extract
                value.message = DocumentExtract.told
                value.state = .done
                memory.note(request, nil)
                return update(value)
            }
        }
        value.sources = hits.prefix(3).enumerated().map { $1.source($0 + 1) }
        value.state = .writing
        update(value)
        do {
            let recent = answered.filter { Date.now.timeIntervalSince($0.date) < 900 }.map { ($0.question, $0.answer) }
            let message = SuggestionPrompt.message(request, slide: slide, answered: recent, passages: hits.map { ($0.fullTitle, $0.body) })
            let raw = try await client.complete(system: SuggestionPrompt.instructions(hits.isEmpty ? .ai : .both), prompt: message)
            guard let card = SuggestionPrompt.card(in: raw, question: request.question, labels: hits.indices.map { "\($0 + 1)" }) else {
                // Demandée à la main, la question mérite un mot ; repérée toute seule, elle disparaît.
                value.state = request.question.isEmpty || request.fresh ? .failed : .dismissed
                value.message = String(localized: "Aucune question à laquelle répondre dans ce qui vient d'être dit.")
                return update(value)
            }
            value.question = card.question
            value.answer = card.answer
            value.sources = Int(card.source).map { [hits[$0 - 1].source(1)] } ?? []
            value.state = .done
            keep(card.question, card.answer)
            if thrift != .off, let number = Int(card.source) { await remember(card, request, hits[number - 1]) }
        } catch {
            value.state = .failed
            value.message = error.localizedDescription
        }
        update(value)
    }

    private func keep(_ question: String, _ answer: String) {
        answered = (answered.filter { SpeechText.fold($0.question) != SpeechText.fold(question) } + [(.now, question, answer)]).suffix(3)
    }

    // MARK: La mémoire

    private func recall(_ request: SuggestionRequest) async -> RememberedAnswer? {
        guard !memory.answers.isEmpty else { return nil }
        let judge = ai.client(ListeningModel.judge)
        return await memory.recall(request, sense: await shelf.index.sense(of: request.question)) { system, prompt in
            guard let judge else { return nil }
            return await within(4) { try? await judge.complete(system: system, prompt: prompt, maxTokens: 600) }
        } now: { await self.prints(for: $0.question, in: $0.library) }
    }

    /// Seule une réponse appuyée sur un de vos documents est gardée : lui peut dire plus tard si elle est toujours vraie.
    private func remember(_ card: PrompterCard, _ request: SuggestionRequest, _ hit: ShelfHit) async {
        let proof = AnswerMemory.print(of: hit.body)
        memory.remember(RememberedAnswer(question: card.question, heard: QuestionShape(request.question).isWhole ? [request.question] : [],
                                         answer: card.answer, source: hit.source(1), library: request.library, proof: proof,
                                         around: await prints(for: card.question, in: request.library) + [proof],
                                         sense: await shelf.index.sense(of: card.question)))
    }

    /// Ce que les documents disent aujourd'hui sur cette question.
    private func prints(for question: String, in library: UUID?) async -> [String] {
        await shelf.index.search(question, in: library, limit: 6).map { AnswerMemory.print(of: $0.body) }
    }

    private static var noKey: String { String(localized: "Ajoutez votre clé API Claude dans Réglages › IA.") }
}

extension AnswerMemory {
    static let shared = AnswerMemory(file: .applicationSupportDirectory.appending(path: "Bibliotheques/reponses-ecoute.json"))
}
