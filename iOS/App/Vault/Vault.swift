import Foundation
import Observation

/// Une question posée à vos bibliothèques, et sa réponse.
struct VaultQuestion: Codable, Identifiable, Equatable {
    var id = UUID()
    /// Numéro de la demande : le Mac ne rédige qu'une réponse par numéro. Un nouvel essai en prend un autre.
    var request = UUID()
    var text: String
    /// nil : toutes les bibliothèques.
    var library: VaultLibrary?
    var date = Date.now
    /// nil : pas encore partie.
    var answer: VaultAnswer?
    /// La question qui a ouvert la conversation ; nil si c'est elle.
    var thread: UUID?

    var isOver: Bool { answer?.isOver == true }
}

/// Les questions à vos bibliothèques. L'iPhone y répond avec sa copie et votre clé Claude ; sinon le Mac s'en charge, et
/// hors de sa portée elles attendent ici et partent au retour.
@MainActor
@Observable
final class Vault {
    static let shared = Vault(file: .applicationSupportDirectory.appending(path: "Questions.json"),
                              client: { PairingStore.load().map(MacClient.init(link:)) }, desk: .shared)

    /// La plus récente en tête.
    private(set) var questions: [VaultQuestion] = []
    private(set) var libraries: [VaultLibrary] = []
    /// Une question est en route vers le Mac, ou sa réponse arrive.
    private(set) var isWorking = false

    private let file: URL
    private let client: () -> MacClient?
    /// L'iPhone, quand il sait répondre.
    private let desk: PhoneDesk?
    static let maxLength = 1000
    private static let kept = 100

    private struct Archive: Codable {
        var questions: [VaultQuestion]
        var libraries: [VaultLibrary]
    }

    init(file: URL, client: @escaping () -> MacClient?, desk: PhoneDesk? = nil) {
        self.file = file
        self.client = client
        self.desk = desk
        guard let data = try? Data(contentsOf: file), let saved = try? JSONDecoder().decode(Archive.self, from: data) else { return }
        questions = saved.questions
        libraries = saved.libraries
    }

    func question(_ id: UUID) -> VaultQuestion? { questions.first { $0.id == id } }

    /// Les conversations, la plus récente en tête : chacune se présente par sa première question.
    var threads: [VaultQuestion] {
        var seen = Set<UUID>()
        return questions.compactMap { seen.insert($0.thread ?? $0.id).inserted ? question($0.thread ?? $0.id) : nil }
    }

    /// Une conversation, dans l'ordre où elle s'est tenue.
    func thread(_ id: UUID) -> [VaultQuestion] { questions.filter { $0.id == id || $0.thread == id }.reversed() }

    /// Au-delà, chaque question renverrait trop de texte au Mac et à l'IA.
    static let maxTurns = 8

    /// La dernière réponse est là : la suite peut partir.
    func canFollow(_ id: UUID) -> Bool {
        let turns = thread(id)
        return turns.count < Self.maxTurns && turns.last?.isOver == true && turns.last?.answer?.text.isEmpty == false
    }

    /// `thread` : la conversation à poursuivre.
    @discardableResult
    func ask(_ raw: String, in library: VaultLibrary? = nil, thread: UUID? = nil) -> UUID? {
        let text = String(raw.trimmingCharacters(in: .whitespacesAndNewlines).prefix(Self.maxLength))
        guard !text.isEmpty else { return nil }
        let question = VaultQuestion(text: text, library: thread.flatMap(self.question)?.library ?? library, thread: thread)
        questions.insert(question, at: 0)
        // Les conversations les plus anciennes partent en entier.
        while questions.count > Self.kept, let old = threads.last, old.id != (thread ?? question.id) { questions.removeAll { $0.id == old.id || $0.thread == old.id } }
        save()
        deliver()
        return question.id
    }

    func retry(_ id: UUID) {
        guard let index = questions.firstIndex(where: { $0.id == id }) else { return }
        questions[index].request = UUID()
        questions[index].answer = nil
        save()
        deliver()
    }

    /// Efface une question, et la conversation qu'elle a ouverte.
    func delete(_ id: UUID) {
        questions.removeAll { $0.id == id || $0.thread == id }
        save()
    }

    /// Ce que le Mac doit savoir pour répondre : la question, et ce qui s'est dit avant elle.
    func request(for question: VaultQuestion) -> VaultRequest {
        let before = question.thread.map { thread($0).prefix { $0.id != question.id } } ?? []
        let history = before.compactMap { turn in
            turn.answer.flatMap { $0.spoken.isEmpty ? nil : VaultRequest.Turn(question: turn.text, answer: String($0.spoken.prefix(4000))) }
        }
        return VaultRequest(id: question.request, text: question.text, library: question.library?.id, history: history)
    }

    func loadLibraries() async {
        guard let list = try? await client()?.libraries(), list != libraries else { return }
        libraries = list
        save()
    }

    /// La copie gardée ici connaît la liste même si cet écran n'a jamais été ouvert près du Mac. L'ordre du Mac est conservé.
    func adopt(_ copied: [VaultLibrary]) {
        guard !copied.isEmpty, Set(copied.map(\.id)) != Set(libraries.map(\.id)) else { return }
        libraries = copied
        save()
    }

    /// Répond à ce qui attend, la plus ancienne question d'abord, et suit chaque réponse jusqu'au bout. S'arrête au premier
    /// silence du Mac, si l'iPhone ne sait pas répondre seul : l'app relance à son retour.
    func deliver() {
        guard !isWorking, client() != nil || desk?.canAnswer == true, questions.contains(where: { !$0.isOver }) else { return }
        isWorking = true
        Task {
            defer { isWorking = false }
            while let question = questions.last(where: { !$0.isOver }) {
                if let desk, desk.leads {
                    await desk.answer(request(for: question)) { receive($0, for: question) }
                } else if let answer = try? await client()?.ask(request(for: question)) {
                    receive(answer, for: question)
                    if !answer.isOver { try? await Task.sleep(for: .milliseconds(350)) }
                } else if let desk, desk.canAnswer {
                    await desk.answer(request(for: question)) { receive($0, for: question) }
                } else { return }
            }
        }
    }

    /// Entre-temps, la question a pu être effacée ou relancée.
    private func receive(_ answer: VaultAnswer, for question: VaultQuestion) {
        guard let index = questions.firstIndex(where: { $0.request == question.request }) else { return }
        questions[index].answer = answer
        if answer.isOver { save() }
    }

    /// Attend la réponse, pour Siri. Rend la question telle qu'elle est au bout du délai, ou dès que le Mac se tait.
    func wait(for id: UUID, atMost seconds: Double) async -> VaultQuestion? {
        let end = Date.now.addingTimeInterval(seconds)
        while isWorking, question(id)?.isOver == false, Date.now < end { try? await Task.sleep(for: .milliseconds(150)) }
        return question(id)
    }

    private func save() {
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard let data = try? JSONEncoder().encode(Archive(questions: questions, libraries: libraries)) else { return }
        #if os(iOS)
        try? data.write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        #else
        try? data.write(to: file, options: .atomic)
        #endif
    }
}

extension VaultAnswer {
    /// Le texte seul, à lire à voix haute : sans code, sans mise en forme, sans numéros de sources.
    var spoken: String {
        ClaudeRender.blocks(text: text.replacingOccurrences(of: "\u{E000}[0-9]+\u{E001}", with: "", options: .regularExpression))
            .compactMap { if case .prose(let text) = $0 { String(text.characters) } else { nil } }
            .joined(separator: "\n")
    }

    /// Le texte et ses sources, à garder dans un post-it.
    func note(question: String) -> String {
        let body = text.replacingOccurrences(of: "\u{E000}([0-9]+)\u{E001}", with: " [$1]", options: .regularExpression)
        let list = sources.map { "- [\($0.id)] \($0.place)" }.joined(separator: "\n")
        return ["# \(question)", body, list].filter { !$0.isEmpty }.joined(separator: "\n\n")
    }
}
