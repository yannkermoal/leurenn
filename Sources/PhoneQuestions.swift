import Foundation

/// Questions posées à vos bibliothèques depuis l'app iPhone. Le Mac cherche et fait rédiger la réponse avec vos
/// réglages (Bibliothèques, IA) ; sans IA, il renvoie les passages trouvés.
final class PhoneQuestions {
    static let shared = PhoneQuestions()

    private final class Entry {
        /// nil : recherche en cours.
        var hits: [PassageHit]?
        let answer = ClaudeAnswer()
    }

    private var entries: [(id: UUID, entry: Entry)] = []
    private static let kept = 20

    /// Où en est la réponse. La première demande lance la recherche, les suivantes (même `id`) suivent son avancée :
    /// un iPhone qui perd le Wi-Fi redemande sans payer deux fois la même réponse.
    func reply(_ request: VaultRequest) -> VaultAnswer {
        if let known = entries.first(where: { $0.id == request.id }) { return Self.state(of: known.entry) }
        let entry = Entry()
        entries.append((request.id, entry))
        if entries.count > Self.kept { entries.removeFirst() }
        Task { @MainActor in
            let enabled = LibraryStore.shared.enabled.map(\.id)
            let libraries = request.library.map { id in enabled.filter { $0 == id } } ?? enabled
            // Bibliothèque retirée ou en pause depuis : rien, plutôt que chercher ailleurs sans le dire.
            let hits = libraries.isEmpty ? [] : await Self.passages(request)
            entry.hits = hits
            guard !hits.isEmpty || !request.history.isEmpty, ClaudeConfig.ready else { return }
            let filter = DateFilter.parse(request.text)
            entry.answer.ask(filter.text, passages: PassageLinks.extended(hits, in: Set(libraries), filter: filter), after: request.history)
        }
        return Self.state(of: entry)
    }

    /// Les passages de la question. « Et pour les écoles ? » ne dit pas de quoi elle parle : la suite d'une conversation
    /// cherche aussi avec la question d'avant.
    private static func passages(_ request: VaultRequest) async -> [PassageHit] {
        let count = ClaudeConfig.passageCount
        let own = await PrompterKnowledge.passages(for: request.text, count: count, in: request.library)
        guard let last = request.history.last else { return own }
        let near = await PrompterKnowledge.passages(for: last.question + " " + request.text, count: count, in: request.library)
        var seen = Set<Int64>()
        return Array((own.prefix(count / 2 + 1) + near + own).filter { seen.insert($0.id).inserted }.prefix(count + 2))
    }

    private static func state(of entry: Entry) -> VaultAnswer {
        guard let hits = entry.hits else { return VaultAnswer(state: .searching) }
        let answer = entry.answer
        switch answer.state {
        case .idle: return VaultAnswer(state: .done, sources: sources(hits))
        case .failed(let message): return VaultAnswer(state: .failed, sources: sources(hits), message: message)
        case .waiting, .streaming, .done:
            let cited = answer.cited.map { answer.passages[$0] }, over = answer.state == .done
            return VaultAnswer(state: over ? .done : .writing, text: ClaudeRender.raw(answer),
                               sources: cited.isEmpty ? (over ? sources(Array(hits.prefix(3))) : []) : sources(cited),
                               cited: !cited.isEmpty, message: answer.note, author: answer.modelName)
        }
    }

    static func sources(_ hits: [PassageHit]) -> [VaultAnswer.Source] {
        hits.enumerated().map { index, hit in
            let file = LibraryStore.shared.library(hit.libraryID).flatMap { PhoneFiles.relative(hit.path, to: $0.path) }
                .map { VaultFile(library: hit.libraryID, path: $0, page: hit.page > 0 ? hit.page : nil) }
            return VaultAnswer.Source(id: index + 1, title: hit.title, place: hit.shortPlace,
                                      text: String(LibraryStore.shared.body(of: hit).prefix(1500)), file: file)
        }
    }
}
