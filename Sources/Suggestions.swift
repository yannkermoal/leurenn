import Foundation

/// Prépare la réponse à dire quand une question est entendue, au Mac ou sur l'iPhone : d'abord les réponses déjà
/// préparées dans le prompteur, sinon vos bibliothèques et l'IA, avec ce qui vient de se dire comme contexte.
@MainActor
final class SuggestionDesk {
    static let shared = SuggestionDesk()

    private var entries: [(id: UUID, value: Suggestion)] = []
    private static let kept = 40
    /// Ce qui a déjà été répondu : « Et pour les autres ? » se comprend mieux avec.
    private var answered: [(date: Date, question: String, answer: String)] = []
    /// Les réponses données, d'une écoute à l'autre (Réglages › Présentation › Écoute).
    let memory = AnswerMemory(file: LibraryStore.folder.appendingPathComponent("reponses-ecoute.json"))

    /// Où en est la réponse à une question de l'iPhone. La première demande la lance, les suivantes (même numéro) suivent
    /// son avancée : un iPhone qui perd le Wi-Fi redemande sans payer deux fois la même réponse.
    func reply(_ request: SuggestionRequest) -> Suggestion {
        if let known = entries.first(where: { $0.id == request.id }) { return known.value }
        var start = Suggestion(id: request.id, question: request.question)
        start.state = .searching
        entries.append((request.id, start))
        if entries.count > Self.kept { entries.removeFirst() }
        Task {
            await prepare(request) { [weak self] value in
                guard let self, let index = self.entries.firstIndex(where: { $0.id == request.id }) else { return }
                self.entries[index].value = value
            }
        }
        return start
    }

    /// Prépare une réponse et prévient à chaque étape.
    func prepare(_ request: SuggestionRequest, _ update: @escaping (Suggestion) -> Void) async {
        var value = Suggestion(id: request.id, question: request.question)
        if !request.fresh, let card = PrompterMatch.best(for: request.question, in: PrompterModel.shared.cards, atLeast: 0.75) {
            value.question = card.question
            value.answer = card.answer
            value.prepared = true
            if !card.source.isEmpty { value.sources = [VaultAnswer.Source(id: 1, title: "", place: card.source, text: "")] }
            value.state = .done
            return update(value)
        }
        value.state = .searching
        update(value)
        let thrift = AnswerThrift.current
        // Les deux cherchent en même temps : une question nouvelle n'attend pas la mémoire pour rien.
        async let found = Self.passages(for: request)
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
        let hits = await found
        if thrift == .extracts, !request.fresh {
            let telling = hits.filter { DocumentExtract.fits(request.question, $0.fullTitle + "\n" + LibraryStore.shared.body(of: $0)) }.prefix(2)
            if !telling.isEmpty {
                value.sources = PhoneQuestions.sources(Array(telling)).map { source in
                    var source = source
                    source.text = DocumentExtract.window(source.text, for: request.question)
                    return source
                }
                value.saved = .extract
                value.message = DocumentExtract.told
                value.state = .done
                memory.note(request, nil)
                return update(value)
            }
        }
        value.sources = PhoneQuestions.sources(Array(hits.prefix(3)))
        guard Self.canWrite else {
            value.message = hits.isEmpty ? String(localized: "Rien dans vos bibliothèques sur ce sujet.")
                : String(localized: "Les passages les plus proches. Pour une réponse à dire, activez une IA dans Réglages › IA sur le Mac.")
            value.state = .done
            return update(value)
        }
        value.state = .writing
        update(value)
        do {
            let raw = try await Self.write(system: SuggestionPrompt.instructions(hits.isEmpty ? .ai : PrompterSource.current), prompt: prompt(request, hits))
            guard let card = SuggestionPrompt.card(in: raw, question: request.question, labels: hits.indices.map { "\($0 + 1)" }) else {
                // Demandée à la main, la question mérite un mot ; repérée toute seule, elle disparaît.
                value.state = request.question.isEmpty || request.fresh ? .failed : .dismissed
                value.message = String(localized: "Aucune question à laquelle répondre dans ce qui vient d'être dit.")
                return update(value)
            }
            value.question = card.question
            value.answer = card.answer
            value.sources = Int(card.source).map { PhoneQuestions.sources([hits[$0 - 1]]) } ?? []
            value.state = .done
            keep(card.question, card.answer)
            if thrift != .off, let number = Int(card.source) { remember(card, request, hits[number - 1], value.sources[0]) }
        } catch {
            value.state = .failed
            value.message = error.localizedDescription
        }
        update(value)
    }

    /// La même question reposée remplace sa réponse, sans prendre la place des autres.
    private func keep(_ question: String, _ answer: String) {
        answered = (answered.filter { SpeechText.fold($0.question) != SpeechText.fold(question) } + [(Date(), question, answer)]).suffix(3)
    }

    // MARK: La mémoire

    private func recall(_ request: SuggestionRequest) async -> RememberedAnswer? {
        guard !memory.answers.isEmpty else { return nil }
        let sense = await Self.sense(of: request.question)
        return await memory.recall(request, sense: sense) { system, prompt in
            guard Self.canWrite else { return nil }
            return await within(4) { try? await Self.write(system: system, prompt: prompt, maxTokens: 600, model: ListeningModel.judge) }
        } now: { await Self.prints(for: $0.question, in: $0.library) }
    }

    /// Seule une réponse appuyée sur un de vos documents est gardée : lui peut dire plus tard si elle est toujours vraie.
    private func remember(_ card: PrompterCard, _ request: SuggestionRequest, _ hit: PassageHit, _ source: VaultAnswer.Source) {
        let proof = AnswerMemory.print(of: LibraryStore.shared.body(of: hit))
        Task {
            async let around = Self.prints(for: card.question, in: request.library)
            async let sense = Self.sense(of: card.question)
            memory.remember(RememberedAnswer(question: card.question, heard: QuestionShape(request.question).isWhole ? [request.question] : [],
                                             answer: card.answer, source: source, library: request.library, proof: proof,
                                             around: await around + [proof], sense: await sense))
        }
    }

    /// Ce que vos documents disent aujourd'hui sur cette question.
    private static func prints(for question: String, in library: UUID?) async -> [String] {
        await PrompterKnowledge.passages(for: question, count: 6, in: library ?? PrompterKnowledge.library)
            .map { AnswerMemory.print(of: LibraryStore.shared.body(of: $0)) }
    }

    /// Le vecteur de la question, celui qui sert déjà à chercher dans vos documents ; sans lui, la mémoire compare les mots.
    private static func sense(of text: String) async -> TextSense? {
        guard EmbeddingConfig.ready, let vector = try? await VectorStore.shared.queryVector(text), !vector.isEmpty else { return nil }
        return TextSense(model: EmbeddingConfig.modelKey, vector: vector)
    }

    // MARK: Chercher

    /// Les passages de la question, puis ceux de ce qui la précède : « Et pour les autres ? » ne dit rien seule.
    private static func passages(for request: SuggestionRequest) async -> [PassageHit] {
        let enabled = LibraryStore.shared.enabled
        guard PrompterSource.current != .ai, !enabled.isEmpty, request.library.map({ id in enabled.contains { $0.id == id } }) ?? true
        else { return [] }
        let library = request.library ?? PrompterKnowledge.library, around = String(request.context.suffix(300))
        async let own = request.question.isEmpty ? [] : PrompterKnowledge.passages(for: request.question, count: 4, in: library)
        async let near = around.isEmpty ? [] : PrompterKnowledge.passages(for: around, count: 3, in: library)
        var seen = Set<Int64>()
        return (await own + near).filter { seen.insert($0.id).inserted }
    }

    // MARK: Demander

    static var canWrite: Bool { ClaudeConfig.ready || OnlineAI.available }

    /// L'IA choisie pour les réponses, modèle local compris ; à défaut, celle qui prépare les questions du prompteur.
    private static func write(system: String, prompt: String, maxTokens: Int = 1200, model: String? = ListeningModel.chosen) async throws -> String {
        if OnlineAI.override == nil, ClaudeConfig.ready {
            return try await AnswerAI.complete(system: system, prompt: prompt, maxTokens: maxTokens, model: model)
        }
        return try await OnlineAI.complete(system: system, prompt: prompt, maxTokens: maxTokens, model: model)
    }

    /// Claude rédige : le choix du modèle a un sens.
    static var usesClaude: Bool { ClaudeConfig.ready ? ClaudeConfig.provider == .claude : ClaudeConfig.visionProvider == .claude }

    private func prompt(_ request: SuggestionRequest, _ hits: [PassageHit]) -> String {
        var shown: String?
        if SlideShow.shared.isOn, let slide = SlideShow.shared.current {
            shown = ([slide.title ?? ""] + slide.lines + slide.notes).filter { !$0.isEmpty }.joined(separator: "\n")
        }
        return SuggestionPrompt.message(request, slide: shown,
                                        answered: answered.filter { Date().timeIntervalSince($0.date) < 900 }.map { ($0.question, $0.answer) },
                                        passages: hits.map { hit in
            (hit.title.isEmpty ? hit.fileName : hit.fullTitle + " — " + hit.fileName, LibraryStore.shared.body(of: hit))
        })
    }
}
