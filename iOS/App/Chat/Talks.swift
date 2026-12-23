import Foundation
import Observation
#if os(iOS)
import UIKit
#endif

/// Les discussions avec l'IA. Une par dossier, comme sur le Mac : « discussion.json » et ses pièces jointes. Elles
/// restent sur cet iPhone ; seul ce qui sert à répondre part chez Anthropic, avec la clé de la personne.
@MainActor
@Observable
final class Talks {
    static let shared = Talks(folder: .applicationSupportDirectory.appending(path: "Discussions", directoryHint: .isDirectory), settings: .standard) { model in
        PhoneAI.shared.client.map { ClaudeClient(key: $0.key, model: model ?? $0.model, server: $0.server, session: $0.session) }
    } search: { await PhoneDesk.shared.material(for: $0) }

    static let enabledKey = "chatEnabled", instructionsKey = "chatInstructions"

    /// De la plus récente à la plus ancienne.
    private(set) var talks: [ChatTalk] = []
    private(set) var isLoaded = false
    /// Réponses en train d'arriver.
    private(set) var live: [UUID: ClaudeDraft] = [:]
    /// Pourquoi la dernière question d'une discussion n'a pas eu de réponse.
    private(set) var failures: [UUID: String] = [:]
    /// Supprimée à l'instant : elle peut encore revenir.
    private(set) var deleted: ChatTalk?
    /// Un problème d'enregistrement, à montrer.
    var problem: String?

    let folder: URL
    private let settings: UserDefaults
    private let client: (String?) -> ClaudeClient?
    private let search: (VaultRequest) async -> [PhoneDesk.Material]
    @ObservationIgnored private var jobs: [UUID: Task<Void, Never>] = [:]
    /// Le dernier état reçu ; `live` le suit quelques fois par seconde, le temps de dessiner.
    @ObservationIgnored private var latest: [UUID: (draft: ClaudeDraft, hits: [ShelfHit])] = [:]
    @ObservationIgnored private var drawing: Set<UUID> = []
    /// Réponse remplacée par « Refaire » : elle revient si la nouvelle n'arrive pas.
    @ObservationIgnored private var replaced: [UUID: ChatMessage] = [:]
    @ObservationIgnored private var folded: [UUID: (date: Date, title: String, text: String)] = [:]
    @ObservationIgnored private var forgetting: Task<Void, Never>?
    @ObservationIgnored private var drafts: [UUID?: ChatDraft] = [:]
    private let disk = DispatchQueue(label: "TouchPresent.chat", qos: .utility)

    init(folder: URL, settings: UserDefaults, client: @escaping (String?) -> ClaudeClient?, search: @escaping (VaultRequest) async -> [PhoneDesk.Material]) {
        self.folder = folder
        self.settings = settings
        self.client = client
        self.search = search
    }

    // MARK: Lecture et enregistrement

    func folder(of id: UUID) -> URL { folder.appending(path: id.uuidString, directoryHint: .isDirectory) }
    func url(_ item: ChatAttachment, in id: UUID) -> URL { folder(of: id).appending(path: item.file) }
    /// Une discussion supprimée attend là que l'annulation ne soit plus proposée.
    private var bin: URL { folder.appending(path: ".supprimees", directoryHint: .isDirectory) }

    /// Lit l'historique, une fois.
    func load() async {
        guard !isLoaded else { return }
        let folder = folder, bin = bin
        let read: [ChatTalk] = await withCheckedContinuation { done in
            disk.async {
                // Restes d'une suppression, app fermée avant la fin du délai.
                try? FileManager.default.removeItem(at: bin)
                let folders = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
                done.resume(returning: folders.compactMap { place in
                    (try? Data(contentsOf: place.appending(path: "discussion.json"))).flatMap { try? Self.decoder.decode(ChatTalk.self, from: $0) }
                })
            }
        }
        guard !isLoaded else { return }
        let known = Set(talks.map(\.id))
        talks = (talks + read.filter { !known.contains($0.id) }).sorted { $0.updated > $1.updated }
        isLoaded = true
    }

    private nonisolated static let decoder: JSONDecoder = { let d = JSONDecoder(); d.dateDecodingStrategy = .iso8601; return d }()
    private nonisolated static let encoder: JSONEncoder = {
        let e = JSONEncoder(); e.dateEncodingStrategy = .iso8601; e.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]; return e
    }()

    #if os(iOS)
    private nonisolated static let writing: Data.WritingOptions = [.atomic, .completeFileProtectionUntilFirstUserAuthentication]
    #else
    private nonisolated static let writing: Data.WritingOptions = .atomic
    #endif

    private func save(_ id: UUID) {
        guard let talk = talk(id) else { return }
        let folder = folder(of: id)
        disk.async { [weak self] in
            do {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                try Self.encoder.encode(talk).write(to: folder.appending(path: "discussion.json"), options: Self.writing)
            } catch {
                let why = error.localizedDescription
                Task { @MainActor in self?.problem = String(localized: "Discussion non enregistrée : \(why)") }
            }
        }
    }

    /// Attend que tout soit écrit.
    func flush() { disk.sync {} }

    func talk(_ id: UUID?) -> ChatTalk? { id.flatMap { id in talks.first { $0.id == id } } }

    private func change(_ id: UUID, touch: Bool = false, _ edit: (inout ChatTalk) -> Void) {
        guard let place = talks.firstIndex(where: { $0.id == id }) else { return }
        var talk = talks[place]
        edit(&talk)
        guard talk != talks[place] else { return }
        if touch { talk.updated = .now }
        talks[place] = talk
        if touch { talks.sort { $0.updated > $1.updated } }
        save(id)
    }

    // MARK: Réglages

    /// Ceux de la dernière discussion servent à la suivante. Consulter ses documents se décide à chaque fois.
    var lastOptions: ChatOptions {
        get {
            var options = settings.data(forKey: "chatOptions").flatMap { try? JSONDecoder().decode(ChatOptions.self, from: $0) } ?? ChatOptions()
            options.engine = options.engine.map { ClaudeWire.offered($0) }
            options.library = nil
            return options
        }
        set { settings.set(try? JSONEncoder().encode(newValue), forKey: "chatOptions") }
    }

    var instructions: String { (settings.string(forKey: Self.instructionsKey) ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }

    /// Ce qui est en train d'être écrit, discussion par discussion ; nil : la prochaine.
    func draft(for id: UUID?) -> ChatDraft {
        if let known = drafts[id] { return known }
        let draft = ChatDraft(options: talk(id)?.options ?? lastOptions)
        drafts[id] = draft
        return draft
    }

    // MARK: Gestion

    func rename(_ id: UUID, _ title: String) {
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return }
        change(id) { $0.title = title; $0.titled = true }
    }

    func togglePin(_ id: UUID) { change(id) { $0.pinned.toggle() } }

    /// L'annulation reste proposée quelques secondes.
    func delete(_ id: UUID, for delay: Duration = .seconds(7)) {
        // Une réponse en cours s'arrête, et ce qu'elle a déjà écrit reste avec la discussion.
        stop(id)
        guard let talk = talk(id) else { return }
        forgetDeleted()
        talks.removeAll { $0.id == id }
        failures[id] = nil
        drafts[id] = nil
        let place = folder(of: id), bin = bin
        disk.sync {
            try? FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
            try? FileManager.default.moveItem(at: place, to: bin.appending(path: id.uuidString))
        }
        deleted = talk
        forgetting = Task {
            try? await Task.sleep(for: delay)
            if !Task.isCancelled { forgetDeleted() }
        }
    }

    func undoDelete() {
        guard let talk = deleted else { return }
        forgetting?.cancel()
        deleted = nil
        let place = folder(of: talk.id), kept = bin.appending(path: talk.id.uuidString)
        disk.sync { try? FileManager.default.moveItem(at: kept, to: place) }
        talks = (talks + [talk]).sorted { $0.updated > $1.updated }
        save(talk.id)
    }

    private func forgetDeleted() {
        forgetting?.cancel()
        guard let talk = deleted else { return }
        deleted = nil
        let kept = bin.appending(path: talk.id.uuidString)
        disk.async { try? FileManager.default.removeItem(at: kept) }
    }

    func deleteAll() {
        live.keys.forEach(stop)
        forgetDeleted()
        talks = []
        failures = [:]
        drafts = [:]
        folded = [:]
        let folder = folder
        disk.sync { try? FileManager.default.removeItem(at: folder) }
    }

    /// Une nouvelle discussion qui reprend celle-ci jusqu'à ce message compris : l'originale ne change pas.
    func fork(_ id: UUID, through message: UUID) -> UUID? {
        guard let talk = talk(id), let end = talk.messages.firstIndex(where: { $0.id == message }) else { return nil }
        var copy = ChatTalk(title: talk.title, titled: talk.titled, options: talk.options, messages: Array(talk.messages[...end]))
        for place in copy.messages.indices { copy.messages[place].id = UUID() }
        let from = folder(of: id), to = folder(of: copy.id), files = copy.messages.flatMap(\.attachments).map(\.file)
        disk.sync {
            try? FileManager.default.createDirectory(at: to, withIntermediateDirectories: true)
            for file in files { try? FileManager.default.copyItem(at: from.appending(path: file), to: to.appending(path: file)) }
        }
        talks.insert(copy, at: 0)
        save(copy.id)
        return copy.id
    }

    /// Discussions dont le titre, un message ou une pièce jointe contient tous les mots cherchés.
    func found(_ query: String) -> [ChatTalk] {
        let words = Self.fold(query).split(separator: " ")
        guard !words.isEmpty else { return talks }
        return talks.filter { talk in
            let text: String
            if let known = folded[talk.id], known.date == talk.updated, known.title == talk.title { text = known.text } else {
                text = Self.fold(([talk.title] + talk.messages.flatMap { [$0.text] + $0.attachments.map(\.name) }).joined(separator: "\n"))
                folded[talk.id] = (talk.updated, talk.title, text)
            }
            return words.allSatisfy { text.contains($0) }
        }
    }

    private static func fold(_ text: String) -> String { text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "fr_FR")) }

    // MARK: Messages

    /// Envoie un message ; crée la discussion si `id` est nil. Rend son identifiant.
    @discardableResult
    func send(_ text: String, uploads: [ChatUpload] = [], options: ChatOptions, in id: UUID? = nil) -> UUID? {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty || !uploads.isEmpty else { return nil }
        if let id, live[id] != nil { return nil }
        var talk = talk(id) ?? ChatTalk()
        let place = folder(of: talk.id)
        var attachments: [ChatAttachment] = []
        do {
            if !uploads.isEmpty { try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true) }
            for upload in uploads {
                let item = ChatAttachment(kind: upload.kind, name: upload.name, file: upload.id.uuidString + "." + upload.fileExtension,
                                          letters: upload.kind == .document ? String(decoding: upload.data, as: UTF8.self).count : nil)
                try upload.data.write(to: place.appending(path: item.file), options: Self.writing)
                attachments.append(item)
            }
        } catch {
            problem = String(localized: "Pièce jointe non enregistrée : \(error.localizedDescription)")
            return nil
        }
        if talk.title.isEmpty { talk.title = ChatPrompt.firstTitle(text.isEmpty ? uploads[0].name : text) }
        talk.options = options
        talk.messages.append(ChatMessage(role: .user, text: text, attachments: attachments))
        talk.updated = .now
        talks.removeAll { $0.id == talk.id }
        talks.insert(talk, at: 0)
        lastOptions = options
        save(talk.id)
        answer(talk.id)
        return talk.id
    }

    /// Remplace la dernière question (corrigée) : sa réponse est refaite.
    func resend(_ id: UUID, text: String, options: ChatOptions) {
        guard live[id] == nil, let last = talk(id)?.messages.lastIndex(where: { $0.role == .user }) else { return }
        change(id, touch: true) { talk in
            talk.messages[last].text = text.trimmingCharacters(in: .whitespacesAndNewlines)
            talk.messages[last].date = .now
            talk.messages.removeSubrange((last + 1)...)
            talk.options = options
        }
        answer(id)
    }

    /// Refait la dernière réponse, ou répond à une question restée sans réponse.
    func retry(_ id: UUID, options: ChatOptions? = nil) {
        guard live[id] == nil, let talk = talk(id) else { return }
        if let last = talk.messages.last, last.role == .assistant { replaced[id] = last }
        change(id) { talk in
            if talk.messages.last?.role == .assistant { talk.messages.removeLast() }
            if let options { talk.options = options }
        }
        answer(id)
    }

    /// Arrête la réponse en cours ; ce qui est déjà écrit reste.
    func stop(_ id: UUID) {
        guard live[id] != nil else { return }
        finish(id, stopped: true)
    }

    /// Fait répondre l'IA au dernier message de la discussion.
    private func answer(_ id: UUID) {
        guard let talk = talk(id), talk.messages.last?.role == .user else { return }
        failures[id] = nil
        guard let client = client(talk.options.engine) else {
            restore(id)
            failures[id] = String(localized: "Ajoutez votre clé API Claude dans Réglages › IA.")
            return
        }
        live[id] = ClaudeDraft()
        latest[id] = (ClaudeDraft(), [])
        let place = folder(of: id), instructions = instructions
        jobs[id] = Task { [weak self] in
            let release = Self.stayAwake { self?.stop(id) }
            defer { release() }
            let found = await self?.passages(for: talk) ?? [], hits = found.map(\.hit)
            let parts = await Task.detached(priority: .userInitiated) { ChatPart.read(talk.messages, folder: place) }.value
            guard !Task.isCancelled else { return }
            var order = ChatOrder(parts: parts, passages: found.map(\.passage), web: talk.options.web, deep: talk.options.deep, instructions: instructions)
            var why: String?
            do {
                do { try await self?.receive(client.chat(order), id, hits) } catch let error as ClaudeClient.Failure where error.refusesWeb && order.web {
                    // Recherche coupée pour cette clé : la réponse vient quand même, sans elle.
                    order.web = false
                    why = String(localized: "La recherche sur le Web est désactivée pour cette clé, dans la Console Claude.")
                    try await self?.receive(client.chat(order), id, hits)
                }
                if !Task.isCancelled { self?.finish(id, note: why) }
            } catch {
                if !Task.isCancelled { self?.finish(id, problem: error.localizedDescription) }
            }
        }
    }

    private func receive(_ stream: AsyncThrowingStream<ClaudeDraft, any Error>, _ id: UUID, _ hits: [ShelfHit]) async throws {
        for try await draft in stream {
            guard !Task.isCancelled else { return }
            latest[id] = (draft, hits)
            guard drawing.insert(id).inserted else { continue }
            Task {
                try? await Task.sleep(for: .milliseconds(70))
                drawing.remove(id)
                if live[id] != nil, let latest = latest[id] { live[id] = latest.draft }
            }
        }
    }

    /// Les passages des documents qui concernent le dernier message.
    private func passages(for talk: ChatTalk) async -> [PhoneDesk.Material] {
        guard let chosen = talk.options.library else { return [] }
        let questions = talk.messages.filter { $0.role == .user }.map(\.text)
        guard let text = questions.last, !text.isEmpty else { return [] }
        let before = questions.dropLast().last.map { [VaultRequest.Turn(question: String($0.prefix(200)), answer: "")] } ?? []
        return await search(VaultRequest(id: UUID(), text: String(text.prefix(400)), library: UUID(uuidString: chosen), history: before))
    }

    /// La réponse est complète, arrêtée ou interrompue : ce qui est écrit rejoint la discussion.
    private func finish(_ id: UUID, stopped: Bool = false, note: String? = nil, problem: String? = nil) {
        guard live[id] != nil, let latest = latest.removeValue(forKey: id) else { return }
        jobs.removeValue(forKey: id)?.cancel()
        live[id] = nil
        let end = problem ?? (stopped ? String(localized: "Réponse arrêtée.") : latest.draft.note ?? note)
        guard let message = Self.message(latest.draft, latest.hits, note: end) else {
            // Rien n'est arrivé : la réponse d'avant, que l'on refaisait, reprend sa place.
            restore(id)
            if !stopped { failures[id] = problem ?? String(localized: "L'IA a renvoyé une réponse vide.") }
            return
        }
        replaced[id] = nil
        change(id, touch: true) { $0.messages.append(message) }
        guard !stopped, problem == nil, let talk = talk(id), !talk.titled, talk.messages.count == 2, let client = client(talk.options.engine) else { return }
        Task {
            guard let title = await client.title(question: talk.messages[0].text, answer: message.text),
                  // Renommée entre-temps par la personne : son titre reste.
                  self.talk(id)?.titled == false else { return }
            change(id) { $0.title = title; $0.titled = true }
        }
    }

    private func restore(_ id: UUID) {
        guard let old = replaced.removeValue(forKey: id) else { return }
        change(id) { $0.messages.append(old) }
    }

    /// Ce que l'IA a écrit, avec ses sources numérotées ; nil si rien n'est arrivé.
    static func message(_ draft: ClaudeDraft, _ hits: [ShelfHit], note: String?) -> ChatMessage? {
        let text = draft.marked.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        let documents = draft.cited.filter(hits.indices.contains).map { rank in
            let hit = hits[rank]
            return ChatSource(title: hit.title.isEmpty ? hit.file.name : hit.title, place: hit.place, page: hit.page > 0 ? hit.page : nil,
                              file: hit.file, excerpt: String(hit.body.prefix(1500)))
        }
        let pages = draft.pages.map { ChatSource(title: $0.title, place: $0.host, url: $0.url) }
        return ChatMessage(role: .assistant, text: text, sources: documents + pages, author: draft.author, note: note)
    }

    /// iOS suspend une app quittée : une réponse en cours a encore une trentaine de secondes pour finir.
    private static func stayAwake(_ end: @escaping @MainActor () -> Void) -> () -> Void {
        #if os(iOS)
        var ticket = UIBackgroundTaskIdentifier.invalid
        let release = {
            guard ticket != .invalid else { return }
            UIApplication.shared.endBackgroundTask(ticket)
            ticket = .invalid
        }
        ticket = UIApplication.shared.beginBackgroundTask(withName: "Discussion") {
            end()
            release()
        }
        return release
        #else
        return {}
        #endif
    }
}

/// Un message pas encore envoyé.
@MainActor
@Observable
final class ChatDraft {
    var text = ""
    var uploads: [ChatUpload] = []
    var options: ChatOptions
    /// La dernière question est en train d'être corrigée.
    var isEditing = false
    /// Pourquoi un fichier n'a pas été joint.
    var problem: String?

    static let most = 10

    init(options: ChatOptions) { self.options = options }

    var isEmpty: Bool { uploads.isEmpty && text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    func add(_ results: [Result<ChatUpload, ChatUpload.Refusal>]) {
        problem = nil
        for result in results {
            switch result {
            case .success(let upload):
                guard uploads.count < Self.most else { problem = String(localized: "Dix pièces jointes au plus par message."); return }
                uploads.append(upload)
            case .failure(let refusal): problem = refusal.message
            }
        }
    }

    func clear() {
        text = ""
        uploads = []
        isEditing = false
        problem = nil
    }
}
