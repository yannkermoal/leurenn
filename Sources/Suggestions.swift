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
        let hits = await Self.passages(for: request)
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
            // La même question reposée remplace sa réponse, sans prendre la place des autres.
            answered = (answered.filter { SpeechText.fold($0.question) != SpeechText.fold(card.question) } + [(Date(), card.question, card.answer)]).suffix(3)
        } catch {
            value.state = .failed
            value.message = error.localizedDescription
        }
        update(value)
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
    private static func write(system: String, prompt: String) async throws -> String {
        if OnlineAI.override == nil, ClaudeConfig.ready { return try await AnswerAI.complete(system: system, prompt: prompt, maxTokens: 1200) }
        return try await OnlineAI.complete(system: system, prompt: prompt, maxTokens: 1200)
    }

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
