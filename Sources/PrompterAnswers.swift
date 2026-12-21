import AppKit
import Combine
import SwiftUI

// MARK: - Réponses anticipées du prompteur

/// Une réponse anticipée : la question probable, ce que l'orateur peut dire, et le document qui l'appuie.
struct PrompterCard: Equatable {
    var question: String
    var answer: String
    /// « Tarifs.pdf, p. 3 » quand la réponse s'appuie sur une bibliothèque ; vide quand elle vient de l'IA seule.
    var source = ""
}

/// D'où viennent les réponses : vos bibliothèques (la base de connaissances), l'IA, ou les deux.
enum PrompterSource: String, CaseIterable {
    case both, libraries, ai

    static var current: PrompterSource {
        let defaults = UserDefaults.standard
        if let raw = defaults.string(forKey: "prompterAnswerSource"), let value = PrompterSource(rawValue: raw) { return value }
        // Ancien réglage « S'appuyer sur mes bibliothèques ».
        return defaults.object(forKey: "prompterUseLibraries") as? Bool == false ? .ai : .both
    }

    var title: String {
        switch self {
        case .both: return String(localized: "Bibliothèques, puis IA")
        case .libraries: return String(localized: "Bibliothèques seulement")
        case .ai: return String(localized: "IA seule")
        }
    }
}

/// Une ligne du panneau des réponses : une question préparée, une question du public, ou celle que l'on tape.
struct PrompterEntry: Equatable {
    var question: String
    /// nil : pas encore de réponse, ↩ la demande.
    var card: PrompterCard?
    /// Votes d'une question du public (nil : question préparée ou tapée).
    var votes: Int?
    /// La réponse est celle d'une question préparée proche, pas exactement celle-ci.
    var near = false
    /// Question du public à marquer « répondu ».
    var audienceID: Int?
    /// Question entendue dans le son de l'ordinateur, à retirer de la liste une fois traitée.
    var heardID: Int?
}

/// Retrouver la bonne réponse préparée à partir de quelques mots, sans réseau.
enum PrompterMatch {
    /// Mots d'une question qui ne disent rien de son sujet.
    static let questionWords: Set<String> = [
        "quoi", "quel", "quelle", "quels", "quelles", "comment", "pourquoi", "quand", "est", "sera", "serait", "peut",
        "peuvent", "faut", "faire", "avez", "etes", "votre", "vos", "notre", "nos", "cela", "ceci", "what", "how", "why",
        "when", "which", "does", "did", "can", "could", "would", "should", "are", "was", "will", "your", "our", "there",
        "about", "from", "have", "has",
    ]

    static func keywords(_ text: String) -> [String] {
        SpeechText.words(text).filter { $0.count >= 3 && !SpeechText.stopWords.contains($0) && !questionWords.contains($0) }
    }

    /// « tarif » retrouve « tarifs » et « tarification » ; un début de mot tapé retrouve le mot entier.
    static func same(_ wanted: String, _ word: String) -> Bool {
        wanted == word || word.hasPrefix(wanted) || (wanted.count >= 5 && word.count >= 5 && wanted.prefix(5) == word.prefix(5))
    }

    static func fold(_ text: String) -> String { SpeechText.words(text).joined(separator: " ") }

    /// Part des mots de la demande retrouvés dans la question (1 : tous) ; ceux de la réponse comptent pour moitié.
    static func score(_ query: String, _ card: PrompterCard) -> Double {
        let wanted = keywords(query)
        guard !wanted.isEmpty else { return 0 }
        let inQuestion = keywords(card.question), inAnswer = keywords(card.answer)
        var total = 0.0
        for word in wanted {
            if inQuestion.contains(where: { same(word, $0) }) { total += 1 }
            else if inAnswer.contains(where: { same(word, $0) }) { total += 0.5 }
        }
        return total / Double(wanted.count)
    }

    /// La question préparée la plus proche, si elle l'est assez.
    static func best(for query: String, in cards: [PrompterCard], atLeast threshold: Double) -> PrompterCard? {
        let exact = fold(query)
        if let same = cards.first(where: { fold($0.question) == exact }) { return same }
        let ranked = cards.map { ($0, score(query, $0)) }.max { $0.1 < $1.1 }
        return ranked.flatMap { $0.1 >= threshold ? $0.0 : nil }
    }

    /// Ce que montre le panneau. Sans rien de tapé : les questions entendues (la dernière d'abord), les
    /// questions du public en attente (les plus votées d'abord), puis les questions préparées. Avec une
    /// demande : les réponses préparées les plus proches ; si aucune n'est assez proche, la demande passe en
    /// tête pour être posée à la base de connaissances.
    static func entries(query: String, cards: [PrompterCard], audience: [RemoteControl.Question],
                        heard: [HeardQuestion] = []) -> [PrompterEntry] {
        let typed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if typed.isEmpty {
            var list: [PrompterEntry] = heard.reversed().map { asked in
                let card = best(for: asked.text, in: cards, atLeast: 0.6)
                return PrompterEntry(question: asked.text, card: card,
                                     near: card.map { fold($0.question) != fold(asked.text) } ?? false, heardID: asked.id)
            }
            list += audience.filter { !$0.answered }.map { asked in
                guard let card = best(for: asked.text, in: cards, atLeast: 0.6) else {
                    return PrompterEntry(question: asked.text, card: nil, votes: asked.votes, audienceID: asked.id)
                }
                return PrompterEntry(question: asked.text, card: card, votes: asked.votes,
                                     near: fold(card.question) != fold(asked.text), audienceID: asked.id)
            }
            let shown = Set(list.map { fold($0.question) })
            list += cards.filter { !shown.contains(fold($0.question)) }.map { PrompterEntry(question: $0.question, card: $0) }
            return list
        }
        let exact = fold(typed)
        var scored: [(index: Int, card: PrompterCard, score: Double)] = []
        for (index, card) in cards.enumerated() {
            // La question exacte (celle que l'on vient de demander) passe devant tout.
            let value: Double = fold(card.question) == exact ? 2 : score(typed, card)
            if value > 0 { scored.append((index, card, value)) }
        }
        scored.sort { $0.score != $1.score ? $0.score > $1.score : $0.index < $1.index }
        var list = scored.map { PrompterEntry(question: $0.card.question, card: $0.card) }
        let ask = PrompterEntry(question: typed, card: nil)
        if (scored.first?.score ?? 0) < 0.5 { list.insert(ask, at: 0) } else if scored.first?.score != 2 { list.append(ask) }
        return list
    }
}

/// La base de connaissances du prompteur : les passages de vos bibliothèques les plus proches de chaque
/// question, envoyés à l'IA avec vos notes pour qu'elle écrive des réponses appuyées sur vos documents.
enum PrompterKnowledge {
    /// Bibliothèque qui sert de base de connaissances (nil : toutes celles qui sont activées).
    static var library: UUID? {
        guard let raw = UserDefaults.standard.string(forKey: "prompterLibrary"), let id = UUID(uuidString: raw),
              LibraryStore.shared.enabled.contains(where: { $0.id == id }) else { return nil }
        return id
    }

    /// Passages numérotés pour l'IA ; `labels[n - 1]` est la source du passage n (« Tarifs.pdf, p. 3 »).
    struct Evidence {
        var labels: [String] = []
        var blocks: [String] = []
    }

    /// Les meilleurs passages pour une question, cherchés comme dans le lanceur : par mots, puis mêlés à la
    /// recherche par le sens et reclassés par le reranker quand ils sont réglés (Réglages › IA). Si l'un des
    /// deux ne répond pas, le classement précédent reste.
    static func passages(for question: String, count: Int) async -> [PassageHit] {
        let store = LibraryStore.shared
        let bySense = EmbeddingConfig.ready && VectorStore.shared.hasVectors
        guard bySense || RerankConfig.ready else { return store.search(question, in: library, limit: count) }
        var hits = store.search(question, in: library, limit: RerankConfig.candidates)
        if bySense, let vector = try? await VectorStore.shared.queryVector(question) {
            let libraries = Set(library.map { [$0] } ?? store.enabled.map(\.id))
            hits = VectorStore.fuse(words: hits, semantic: VectorStore.shared.nearest(vector, in: libraries))
        }
        if RerankConfig.ready, let better = try? await Reranker.rerank(question, hits) { hits = better }
        return Array(hits.prefix(count))
    }

    static func evidence(for questions: [String], perQuestion: Int = 3, limit: Int = 18) async -> Evidence {
        let store = LibraryStore.shared
        var seen = Set<Int64>()
        var evidence = Evidence()
        for question in questions {
            for hit in await passages(for: question, count: perQuestion)
            where evidence.labels.count < limit && seen.insert(hit.id).inserted {
                let page = hit.page > 0 ? ", p. \(hit.page)" : ""
                evidence.labels.append(hit.fileName + page)
                evidence.blocks.append("[\(evidence.labels.count)] \(hit.title.isEmpty ? hit.fileName : hit.fullTitle) — \(hit.fileName)\(page)\n"
                                       + String(store.body(of: hit).prefix(1000)))
            }
        }
        return evidence
    }

    /// Phrase écrite par l'IA quand elle répond sans document à l'appui.
    static var unsure: String { String(localized: "(à vérifier)") }
    /// Réponse en mode « Bibliothèques seulement » quand aucun passage ne répond.
    static var missing: String { String(localized: "Ce point n'est pas dans vos documents.") }

    static let questionInstructions = """
    Tu prépares un orateur juste avant sa présentation. À partir de ses notes, tu anticipes les questions que \
    le public posera le plus probablement : points flous, « pourquoi », « et si », comparaisons, limites, coûts, \
    exemples concrets. Écris chaque question comme le public la poserait : courte, en français. Pas de \
    réponse, pas de titres, pas de Markdown. Réponds uniquement dans ce format, une question par ligne :
    Q : la question
    """.inAppLanguage

    static func answerInstructions(_ source: PrompterSource) -> String {
        let rule: String
        switch source {
        case .both:
            rule = "Appuie-toi d'abord sur les extraits numérotés de ses documents, puis sur ses notes. Si la réponse "
                + "n'y figure pas, donne la plus sûre possible d'après tes connaissances et termine-la par « \(unsure) »."
        case .libraries:
            rule = "N'utilise que les extraits numérotés de ses documents et ses notes, rien d'autre. Si la réponse "
                + "n'y figure pas, écris exactement « \(missing) »."
        case .ai:
            rule = "Appuie-toi d'abord sur ses notes. Si la réponse n'y figure pas, donne la plus sûre possible "
                + "d'après tes connaissances et termine-la par « \(unsure) »."
        }
        let cite = source == .ai ? "" : " Après chaque réponse, une ligne « S : » donne le numéro de l'extrait qui "
            + "l'appuie le mieux, par exemple « S : [2] », ou « S : aucune » si aucun extrait ne l'appuie."
        let format = source == .ai ? "" : "\nS : [numéro] ou aucune"
        return """
        Tu aides un orateur à répondre aux questions de son public. Pour chaque question, écris la réponse qu'il \
        peut dire à voix haute : deux ou trois phrases courtes, simples, en français. \(rule) Ne mets pas de \
        numéro d'extrait dans la réponse elle-même.\(cite) Pas de titres, pas de listes, pas de Markdown. Reprends \
        chaque question telle quelle et réponds uniquement dans ce format, une ligne vide entre deux questions :
        Q : la question
        R : la réponse\(format)
        """.inAppLanguage
    }

    static func answerPrompt(questions: [String], notes: String, evidence: Evidence) -> String {
        var prompt = "QUESTIONS :\n" + questions.map { "Q : \($0)" }.joined(separator: "\n")
        if !notes.isEmpty { prompt += "\n\nNOTES DE LA PRÉSENTATION :\n\(notes)" }
        if !evidence.blocks.isEmpty {
            prompt += "\n\nEXTRAITS DE SES DOCUMENTS :\n\n" + evidence.blocks.joined(separator: "\n\n")
        }
        return prompt
    }

    /// Les questions d'une réponse de l'IA (« Q : … », ou à défaut les lignes qui finissent par « ? »).
    static func questions(from raw: String) -> [String] {
        let lines = raw.components(separatedBy: .newlines)
            .map { $0.replacingOccurrences(of: "*", with: "").trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        let marked = lines.compactMap { line -> String? in
            guard let range = line.range(of: PrompterModel.questionPattern, options: [.regularExpression, .caseInsensitive]) else { return nil }
            return String(line[range.upperBound...])
        }
        let found = marked.isEmpty
            ? lines.filter { $0.hasSuffix("?") }.map { $0.replacingOccurrences(of: "^[\\-•\\d.)\\s]+", with: "", options: .regularExpression) }
            : marked
        return found.filter { !$0.isEmpty }
    }

    /// Les questions probables et leurs réponses. Avec les bibliothèques : un appel pour les questions, une
    /// recherche par question, puis un appel pour les réponses. Avec l'IA seule : un seul appel.
    static func prepare(notes: String, count: Int, source: PrompterSource) async throws -> [PrompterCard] {
        if source == .ai {
            let raw = try await OnlineAI.complete(system: PrompterModel.instructions,
                                                  prompt: PrompterModel.prompt(notes: notes, passages: [], count: count))
            return PrompterModel.cards(from: raw)
        }
        let ask = "Prépare les \(count) questions les plus probables, de la plus probable à la moins probable.\n\n"
            + "NOTES DE LA PRÉSENTATION :\n\(notes)"
        let raw = try await OnlineAI.complete(system: questionInstructions, prompt: ask, maxTokens: 1500)
        let questions = Array(self.questions(from: raw).prefix(count))
        guard !questions.isEmpty else { return [] }
        return try await answer(questions, notes: notes, source: source)
    }

    static func answer(_ questions: [String], notes: String, source: PrompterSource, perQuestion: Int = 3) async throws -> [PrompterCard] {
        let evidence = source == .ai ? Evidence() : await self.evidence(for: questions, perQuestion: perQuestion)
        let raw = try await OnlineAI.complete(system: answerInstructions(source),
                                              prompt: answerPrompt(questions: questions, notes: notes, evidence: evidence))
        let cards = PrompterModel.cards(from: raw, sources: evidence.labels)
        // Une seule question : l'IA oublie parfois de la reprendre avant sa réponse.
        if cards.isEmpty, questions.count == 1 {
            return PrompterModel.cards(from: "Q : \(questions[0])\n" + raw, sources: evidence.labels)
        }
        return cards
    }

    /// La réponse à une question que l'on n'avait pas prévue, pendant la présentation.
    static func answerLive(_ question: String, notes: String, source: PrompterSource) async throws -> PrompterCard {
        guard var card = try await answer([question], notes: notes, source: source, perQuestion: 5).first else {
            throw OnlineAI.Failure(message: String(localized: "L'IA n'a pas renvoyé de réponse exploitable. Réessayez."))
        }
        card.question = question
        return card
    }
}

// MARK: - Le panneau des réponses

extension PrompterModel {
    /// La source réellement utilisée : sans bibliothèque activée, « Bibliothèques, puis IA » revient à l'IA seule.
    static var effectiveSource: PrompterSource {
        let source = PrompterSource.current
        return source == .both && LibraryStore.shared.enabled.isEmpty ? .ai : source
    }

    /// Faux (avec un message) quand il manque une clé d'IA ou, en « Bibliothèques seulement », une bibliothèque.
    func readyForAI() -> Bool {
        guard OnlineAI.available else {
            show(String(localized: "Ajoutez une clé API Claude ou Gemini dans Réglages › IA."), error: true)
            return false
        }
        if PrompterSource.current == .libraries, LibraryStore.shared.enabled.isEmpty {
            show(String(localized: "Ajoutez d'abord une bibliothèque dans Réglages › Bibliothèques."), error: true)
            return false
        }
        return true
    }

    /// Les réponses préparées, relues dans le texte (tout ce qui suit la ligne « Questions probables »).
    var cards: [PrompterCard] {
        let parts = text.components(separatedBy: Self.questionsMarker)
        return parts.count > 1 ? Self.cards(from: parts.dropFirst().joined(separator: "\n")) : []
    }

    var entries: [PrompterEntry] {
        PrompterMatch.entries(query: answerQuery, cards: cards, audience: RemoteControl.shared.ranked,
                              heard: PrompterListener.shared.questions)
    }

    var currentEntry: PrompterEntry? {
        let list = entries
        return list.indices.contains(entryIndex) ? list[entryIndex] : list.first
    }

    func toggleAnswers() { answersShown ? closeAnswers() : openAnswers() }

    func openAnswers() {
        pause()
        editing = false
        message = nil
        answerQuery = ""
        entryIndex = 0
        answersShown = true
    }

    func closeAnswers() {
        answersShown = false
        answerQuery = ""
    }

    func moveEntry(_ step: Int) {
        let count = entries.count
        guard count > 0 else { return }
        entryIndex = (min(entryIndex, count - 1) + step + count) % count
    }

    /// ↩ : sans réponse prête, la demande à la base de connaissances et à l'IA ; avec une réponse,
    /// marque la question du public comme traitée et passe à la suivante.
    func confirmEntry() {
        guard let entry = currentEntry else { return }
        if entry.card == nil {
            answerLive(entry.question)
        } else if let id = entry.audienceID {
            RemoteControl.shared.toggleAnswered(id)
            entryIndex = min(entryIndex, max(0, entries.count - 1))
        } else if let id = entry.heardID {
            PrompterListener.shared.dismiss(id)
            entryIndex = min(entryIndex, max(0, entries.count - 1))
        }
    }

    /// ⌘↩ : une réponse à cette question précise, même quand une réponse préparée proche est proposée.
    func refineEntry() {
        guard let entry = currentEntry else { return }
        if entry.card == nil || entry.near { answerLive(entry.question) }
    }

    func answerLive(_ question: String) {
        guard !answering else { queuedQuestion = question; return }
        guard readyForAI() else { return }
        answering = true
        answeringQuestion = question
        let notes = self.notes
        let source = Self.effectiveSource
        Task { @MainActor [weak self] in
            do {
                let card = try await PrompterKnowledge.answerLive(question, notes: notes, source: source)
                guard let self else { return }
                self.finishAnswering()
                self.append(card)
                if !self.answerQuery.isEmpty { self.entryIndex = 0 }
            } catch {
                self?.finishAnswering()
                self?.show(error.localizedDescription, error: true)
            }
            self?.answerNext()
        }
    }

    private func finishAnswering() {
        answering = false
        answeringQuestion = nil
    }

    /// Après une réponse : la question demandée entre-temps, sinon la prochaine question du public à préparer.
    private func answerNext() {
        if let queued = queuedQuestion {
            queuedQuestion = nil
            if PrompterMatch.best(for: queued, in: cards, atLeast: 2) == nil { answerLive(queued) }
            return
        }
        prepareAudienceAnswers()
    }

    /// Ajoute une réponse à la suite des questions préparées : elle est gardée avec vos notes.
    func append(_ card: PrompterCard) {
        let block = Self.block([card])
        text = hasQuestions ? text.trimmingCharacters(in: .whitespacesAndNewlines) + "\n\n" + block
            : notes + "\n\n" + Self.questionsMarker + "\n\n" + block
    }

    // MARK: Questions du public

    /// Réglage « Préparer d'avance les réponses aux questions du public » (désactivé par défaut : chaque
    /// réponse est un appel à l'IA).
    static var answersAudience: Bool { UserDefaults.standard.bool(forKey: "prompterAutoAnswer") }
    /// Réponses préparées d'avance par ouverture du prompteur, au plus.
    static let audienceBudget = 12

    /// Tant que le prompteur est ouvert, chaque nouvelle question du public reçoit sa réponse d'avance.
    func watchAudience() {
        audienceWatch = RemoteControl.shared.$questions.receive(on: RunLoop.main).sink { [weak self] _ in
            self?.objectWillChange.send()
            self?.prepareAudienceAnswers()
        }
    }

    func stopWatchingAudience() {
        audienceWatch = nil
        audienceTried = []
    }

    /// La prochaine question du public sans réponse proche, la plus votée d'abord.
    static func nextAudienceQuestion(_ audience: [RemoteControl.Question], cards: [PrompterCard], tried: Set<Int>) -> RemoteControl.Question? {
        audience.first { !$0.answered && !tried.contains($0.id) && PrompterMatch.best(for: $0.text, in: cards, atLeast: 0.6) == nil }
    }

    // MARK: Questions entendues

    /// Réglage « Demander la réponse à l'IA dès qu'une question est entendue » (désactivé par défaut :
    /// chaque réponse est un appel à l'IA).
    static var answersHeard: Bool { UserDefaults.standard.bool(forKey: "prompterListenAnswer") }

    /// ⌘L : écoute ou non le son de l'ordinateur.
    func toggleListening() { PrompterListener.shared.toggle() }

    /// Tant que le prompteur est ouvert, chaque question entendue affiche la réponse préparée la plus proche.
    func watchHeard() {
        heardWatch = PrompterListener.shared.heard.receive(on: RunLoop.main).sink { [weak self] in self?.heard($0) }
    }

    func stopWatchingHeard() {
        heardWatch = nil
        heardAsked = 0
    }

    /// Une question vient d'être entendue. Notes à l'arrêt : le panneau s'ouvre sur sa réponse. Pendant le
    /// défilement, la modification du texte ou une recherche tapée : un simple message, pour ne rien interrompre.
    func heard(_ question: HeardQuestion) {
        objectWillChange.send()
        let prepared = PrompterMatch.best(for: question.text, in: cards, atLeast: 0.6) != nil
        if answersShown, answerQuery.isEmpty {
            entryIndex = 0
        } else if !answersShown, !editing, !playing, !preparing {
            openAnswers()
        } else {
            show(answersShown ? String(localized: "Question entendue : « \(question.text) »")
                 : String(localized: "Question entendue : « \(question.text) » · ⇥ pour la réponse"), error: false)
        }
        if !prepared, Self.answersHeard, OnlineAI.available, heardAsked < Self.audienceBudget {
            heardAsked += 1
            answerLive(question.text)
        }
    }

    func prepareAudienceAnswers() {
        guard Self.answersAudience, !answering, !preparing, OnlineAI.available, audienceTried.count < Self.audienceBudget,
              let next = Self.nextAudienceQuestion(RemoteControl.shared.ranked, cards: cards, tried: audienceTried) else { return }
        audienceTried.insert(next.id)
        answerLive(next.text)
    }
}

/// ⇥ dans le prompteur : tapez quelques mots de la question posée, la réponse préparée la plus proche
/// s'affiche ; ↑ ↓ passent aux autres, ↩ demande une réponse nouvelle à vos bibliothèques et à l'IA.
struct PrompterAnswersView: View {
    @ObservedObject var model: PrompterModel
    @ObservedObject private var listener = PrompterListener.shared
    @FocusState private var focused: Bool

    var body: some View {
        let entries = model.entries
        let index = entries.isEmpty ? 0 : min(model.entryIndex, entries.count - 1)
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
                TextField("Question posée : quelques mots suffisent", text: $model.answerQuery)
                    .textFieldStyle(.plain)
                    .font(.system(size: 14, weight: .medium, design: .rounded))
                    .focused($focused)
                if entries.count > 1 {
                    Text("\(index + 1)/\(entries.count)")
                        .font(.system(size: 11, weight: .semibold).monospacedDigit()).foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.white.opacity(0.09)))
            if listener.isOn {
                Label(listener.lastWords.isEmpty ? String(localized: "À l'écoute du son de l'ordinateur…") : "… " + listener.lastWords,
                      systemImage: "waveform")
                    .font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.head)
            }
            if entries.indices.contains(index) {
                ScrollView { entryView(entries[index]).frame(maxWidth: .infinity, alignment: .leading) }
            } else {
                hint(String(localized: "Aucune réponse préparée pour l'instant. ✦ anticipe les questions du public ; ou tapez une question, puis ↩."))
                Spacer(minLength: 0)
            }
        }
        .padding(.horizontal, 18).padding(.top, 46).padding(.bottom, 12)
        .onAppear { focused = true }
    }

    @ViewBuilder private func entryView(_ entry: PrompterEntry) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(entry.question)
                    .font(.system(size: max(13, model.fontSize * 0.62), weight: .semibold, design: .rounded))
                    .foregroundStyle(Color(red: 0.78, green: 0.72, blue: 1.0))
                    .fixedSize(horizontal: false, vertical: true)
                if let votes = entry.votes {
                    Label("\(votes)", systemImage: "hand.thumbsup.fill")
                        .font(.system(size: 10.5, weight: .semibold)).foregroundStyle(.secondary)
                        .help("Question du public")
                }
                if entry.heardID != nil {
                    Label("Entendue", systemImage: "ear")
                        .font(.system(size: 10.5, weight: .semibold)).foregroundStyle(.secondary)
                        .help("Question entendue dans le son de l'ordinateur")
                }
            }
            if let card = entry.card {
                if entry.near {
                    Text("Réponse préparée pour : « \(card.question) »")
                        .font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Text(card.answer)
                    .font(.system(size: max(15, model.fontSize * 0.82), weight: .semibold, design: .rounded))
                    .lineSpacing(model.fontSize * 0.2)
                    .foregroundStyle(.white)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                if !card.source.isEmpty {
                    Label(card.source, systemImage: "doc.text")
                        .font(.system(size: 11, weight: .medium)).foregroundStyle(Color.green.opacity(0.85))
                } else {
                    Label("Réponse de l'IA, sans document à l'appui", systemImage: "sparkles")
                        .font(.system(size: 11, weight: .medium)).foregroundStyle(Color.orange.opacity(0.9))
                }
                if model.answeringQuestion == entry.question {
                    searching
                } else if entry.near {
                    hint(String(localized: "⌘↩ : chercher la réponse à cette question précise"))
                }
                if entry.audienceID != nil { hint(String(localized: "↩ : marquer comme répondue")) }
                if entry.heardID != nil { hint(String(localized: "↩ : retirer de la liste")) }
            } else if model.answeringQuestion == entry.question {
                searching
            } else {
                hint(PrompterModel.effectiveSource == .ai
                     ? String(localized: "Pas de réponse préparée. ↩ : la demander à \(OnlineAI.title ?? String(localized: "l'IA")).")
                     : String(localized: "Pas de réponse préparée. ↩ : la chercher dans vos bibliothèques avec \(OnlineAI.title ?? String(localized: "l'IA"))."))
            }
        }
    }

    private var searching: some View {
        HStack(spacing: 8) {
            ProgressView().controlSize(.small)
            Text("\(OnlineAI.title ?? String(localized: "L'IA")) cherche la réponse…")
                .font(.system(size: 12)).foregroundStyle(.secondary)
        }
    }

    private func hint(_ text: String) -> some View {
        Text(text).font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }
}
