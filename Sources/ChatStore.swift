import AppKit
import Combine
import PDFKit

// Discussions avec l'IA : leur contenu, leur enregistrement sur ce Mac et l'arrivée des réponses.

/// Pièce jointe d'un message, rangée dans le dossier de sa discussion.
struct ChatAttachment: Codable, Equatable, Identifiable {
    enum Kind: String, Codable { case image, document }
    var id = UUID()
    var kind: Kind
    /// Le nom d'origine, tel qu'il s'affiche.
    var name: String
    /// Le fichier dans le dossier : l'image prête à l'envoi, ou le texte lu dans le document.
    var file: String
    var letters: Int?
}

/// Source citée par une réponse, numérotée dans l'ordre : un passage d'un document, ou une page Web.
struct ChatSource: Codable, Equatable {
    var title: String
    var place: String
    var path: String?
    var page: Int?
    var url: URL?
}

struct ChatMessage: Codable, Equatable, Identifiable {
    enum Role: String, Codable { case user, assistant }
    var id = UUID()
    var role: Role
    /// Pour une réponse : le texte reçu, avec les numéros de ses sources (`ClaudeRender.marker`).
    var text: String
    var date = Date()
    var attachments: [ChatAttachment] = []
    var sources: [ChatSource] = []
    /// Modèle qui a répondu.
    var author: String?
    var note: String?
}

struct ChatTalk: Codable, Equatable, Identifiable {
    var id = UUID()
    var title = ""
    /// Titre donné par la personne ou par l'IA : il ne change plus tout seul.
    var titled = false
    var created = Date()
    var updated = Date()
    var pinned = false
    var options = ChatOptions()
    var messages: [ChatMessage] = []

    var shownTitle: String { title.isEmpty ? String(localized: "Nouvelle discussion") : title }

    /// La discussion en Markdown, à copier ou à enregistrer.
    var markdown: String {
        "# \(shownTitle)\n\n" + messages.map { message in
            let who = message.role == .user ? String(localized: "Vous") : message.author ?? "IA"
            let files = message.attachments.map { "*[\($0.name)]*\n\n" }.joined()
            return "**\(who)**\n\n\(files)\(message.plain)\(message.sourceList)"
        }.joined(separator: "\n\n---\n\n") + "\n"
    }
}

extension ChatMessage {
    /// Le texte sans les numéros de sources ; la météo y devient une phrase.
    var plain: String { role == .user ? text : ClaudeRender.copyText(ClaudeRender.unmarked(text)) }
    fileprivate var sourceList: String {
        sources.isEmpty ? "" : "\n\n" + sources.enumerated().map { "\($0.offset + 1). \($0.element.title) — \($0.element.url?.absoluteString ?? $0.element.place)" }.joined(separator: "\n")
    }
}

/// Réglages d'une discussion ; ceux de la dernière servent à la suivante.
struct ChatOptions: Codable, Equatable {
    /// Voir `ChatEngine.id`.
    var engine: String?
    /// Recherche sur le Web (Claude).
    var web = true
    /// Réponse plus réfléchie, plus lente (Claude).
    var deep = false
    /// Documents : nil (aucun), « all » ou l'identifiant d'une bibliothèque.
    var library: String?

    private static let key = "chatOptions"
    static var last: ChatOptions {
        get {
            var options = UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode(ChatOptions.self, from: $0) }
                ?? ChatOptions(web: ClaudeConfig.searchesWeb)
            options.engine = ChatEngine.preferred?.id
            // Consulter ses documents se décide discussion par discussion.
            options.library = nil
            return options
        }
        set {
            if let data = try? JSONEncoder().encode(newValue) { UserDefaults.standard.set(data, forKey: key) }
            if let engine = newValue.engine { UserDefaults.standard.set(engine, forKey: ChatEngine.lastKey) }
        }
    }

    /// Le modèle choisi, ou celui par défaut si sa clé a été retirée.
    var usable: ChatEngine? { ChatEngine.available(engine) ?? ChatEngine.preferred }
}

/// Pièce jointe pas encore envoyée.
struct ChatUpload: Identifiable, Equatable {
    let id = UUID()
    let kind: ChatAttachment.Kind
    let name: String
    let data: Data
    let fileExtension: String
    var preview: NSImage?

    static func == (a: ChatUpload, b: ChatUpload) -> Bool { a.id == b.id }

    static let documentLimit = 60_000

    static func image(_ image: CGImage, name: String) -> ChatUpload? {
        guard let encoded = ClaudeAnswer.encode(image), let data = Data(base64Encoded: encoded.data) else { return nil }
        return ChatUpload(kind: .image, name: name, data: data, fileExtension: encoded.mediaType == "image/jpeg" ? "jpg" : "png",
                          preview: NSImage(data: data))
    }

    /// Une image, un PDF ou un fichier texte du disque ; l'erreur dit pourquoi il ne peut pas être joint.
    static func file(_ url: URL) -> Result<ChatUpload, OnlineAI.Failure> {
        let name = url.lastPathComponent, ext = url.pathExtension.lowercased()
        func refuse(_ why: String) -> Result<ChatUpload, OnlineAI.Failure> { .failure(.init(message: why)) }
        if DocLibrary.imageExtensions.contains(ext) || ext == "heif" {
            guard let image = ImageText.load(url, side: 1568), let upload = Self.image(image, name: name) else {
                return refuse(String(localized: "« \(name) » n'est pas une image lisible."))
            }
            return .success(upload)
        }
        var text: String?
        if ext == "pdf" {
            text = PDFDocument(url: url)?.string
            if text != nil, text!.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return refuse(String(localized: "« \(name) » ne contient pas de texte : c'est un PDF scanné. Joignez-en une capture."))
            }
        } else if ["docx", "doc", "rtf", "odt"].contains(ext) {
            text = (try? NSAttributedString(url: url, options: [:], documentAttributes: nil))?.string
        } else if let data = try? Data(contentsOf: url, options: .mappedIfSafe), data.count < 20_000_000, !data.prefix(4000).contains(0) {
            text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1)
        }
        guard var text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return refuse(String(localized: "« \(name) » ne peut pas être joint : images, PDF, Word et fichiers texte seulement."))
        }
        if text.count > documentLimit { text = String(text.prefix(documentLimit)) + "\n[… la suite du document n'est pas jointe]" }
        return .success(ChatUpload(kind: .document, name: name, data: Data(text.utf8), fileExtension: "txt"))
    }

}

/// Toutes les discussions. Une par dossier : « discussion.json » et ses pièces jointes. Tout reste sur ce Mac.
final class ChatStore: ObservableObject {
    static let shared = ChatStore()

    @Published private(set) var talks: [ChatTalk] = []
    /// Faux tant que l'historique n'est pas lu.
    @Published private(set) var loaded = false
    /// Réponses en cours d'arrivée, par discussion.
    @Published private(set) var live: [UUID: ClaudeAnswer] = [:]
    /// Pourquoi la dernière question d'une discussion n'a pas eu de réponse.
    @Published private(set) var failures: [UUID: String] = [:]

    /// Appelé quand une réponse est complète (notification si la fenêtre n'est pas devant).
    var onFinished: ((ChatTalk) -> Void)?

    private var watchers: [UUID: AnyCancellable] = [:]
    private var jobs: [UUID: Task<Void, Never>] = [:]
    private var titling: [UUID: (answer: ClaudeAnswer, watcher: AnyCancellable)] = [:]
    /// Réponse remplacée par « Refaire » : elle revient si la nouvelle n'arrive pas.
    private var replaced: [UUID: ChatMessage] = [:]
    private let disk = DispatchQueue(label: "TouchPresent.chat", qos: .utility)
    private var folded: [UUID: (date: Date, text: String)] = [:]

    static var folder: URL {
        AppName.support.appendingPathComponent("Discussions", isDirectory: true)
    }
    /// Met un dossier à la corbeille et dit où il est ; remplacé dans les essais.
    static var trash: (URL) throws -> URL? = { folder in
        var place: NSURL?
        try FileManager.default.trashItem(at: folder, resultingItemURL: &place)
        return place as URL?
    }
    static func folder(of id: UUID) -> URL { folder.appendingPathComponent(id.uuidString, isDirectory: true) }
    static func url(_ item: ChatAttachment, in id: UUID) -> URL { folder(of: id).appendingPathComponent(item.file) }

    // MARK: Lecture et enregistrement

    /// Lit l'historique, une fois, sans bloquer la fenêtre.
    func load() {
        guard !loaded else { return }
        disk.async { [weak self] in
            let folders = (try? FileManager.default.contentsOfDirectory(at: Self.folder, includingPropertiesForKeys: nil)) ?? []
            let read = folders.compactMap { folder -> ChatTalk? in
                guard let data = try? Data(contentsOf: folder.appendingPathComponent("discussion.json")) else { return nil }
                return try? Self.decoder.decode(ChatTalk.self, from: data)
            }
            DispatchQueue.main.async {
                guard let self, !self.loaded else { return }
                let known = Set(self.talks.map(\.id))
                self.talks = (self.talks + read.filter { !known.contains($0.id) }).sorted { $0.updated > $1.updated }
                self.loaded = true
            }
        }
    }

    private static let decoder: JSONDecoder = { let d = JSONDecoder(); d.dateDecodingStrategy = .iso8601; return d }()
    private static let encoder: JSONEncoder = {
        let e = JSONEncoder(); e.dateEncodingStrategy = .iso8601; e.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]; return e
    }()

    private func save(_ id: UUID) {
        guard let talk = talk(id) else { return }
        disk.async {
            let folder = Self.folder(of: id)
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            guard let data = try? Self.encoder.encode(talk) else { return }
            do { try data.write(to: folder.appendingPathComponent("discussion.json"), options: .atomic) } catch {
                DispatchQueue.main.async {
                    Toast.show(icon: "exclamationmark.triangle.fill", title: String(localized: "Discussion non enregistrée"), message: error.localizedDescription)
                }
            }
        }
    }

    private func flush() { disk.sync {} }

    /// L'app quitte : ce qui est déjà écrit des réponses en cours est gardé.
    func close() {
        live.keys.forEach(stop)
        flush()
    }

    func talk(_ id: UUID?) -> ChatTalk? { id.flatMap { id in talks.first { $0.id == id } } }

    private func change(_ id: UUID, touch: Bool = false, _ edit: (inout ChatTalk) -> Void) {
        guard let i = talks.firstIndex(where: { $0.id == id }) else { return }
        var talk = talks[i]
        edit(&talk)
        guard talk != talks[i] else { return }
        if touch { talk.updated = Date() }
        talks[i] = talk
        if touch { talks.sort { $0.updated > $1.updated } }
        save(id)
    }

    // MARK: Gestion

    func rename(_ id: UUID, _ title: String) {
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return }
        change(id) { $0.title = title; $0.titled = true }
    }

    func togglePin(_ id: UUID) { change(id) { $0.pinned.toggle() } }

    func setOptions(_ id: UUID, _ options: ChatOptions) { change(id) { $0.options = options } }

    /// À la corbeille du Mac ; rend de quoi annuler.
    @discardableResult
    func delete(_ id: UUID) -> (() -> Void)? {
        guard let talk = talk(id) else { return nil }
        stop(id)
        titling[id] = nil
        failures[id] = nil
        talks.removeAll { $0.id == id }
        flush()
        let trashed: URL?
        let folder = Self.folder(of: id)
        guard FileManager.default.fileExists(atPath: folder.path) else { return nil }
        do { trashed = try Self.trash(folder) } catch {
            talks = (talks + [talk]).sorted { $0.updated > $1.updated }
            Toast.show(icon: "exclamationmark.triangle.fill", title: String(localized: "Discussion non supprimée"), message: error.localizedDescription)
            return nil
        }
        return { [weak self] in
            guard let self, let trashed, self.talk(id) == nil else { return }
            do { try FileManager.default.moveItem(at: trashed, to: folder) } catch {
                Toast.show(icon: "exclamationmark.triangle.fill", title: String(localized: "Discussion restée dans la corbeille"), message: error.localizedDescription)
                return
            }
            self.talks = (self.talks + [talk]).sorted { $0.updated > $1.updated }
        }
    }

    /// Une nouvelle discussion qui reprend celle-ci jusqu'à ce message compris : l'originale ne change pas.
    func fork(_ id: UUID, through message: UUID) -> UUID? {
        guard let talk = talk(id), let end = talk.messages.firstIndex(where: { $0.id == message }) else { return nil }
        var copy = ChatTalk(title: talk.title, titled: talk.titled, options: talk.options, messages: Array(talk.messages[...end]))
        for i in copy.messages.indices { copy.messages[i].id = UUID() }
        let files = copy.messages.flatMap(\.attachments).map(\.file), target = copy.id
        disk.sync {
            try? FileManager.default.createDirectory(at: Self.folder(of: target), withIntermediateDirectories: true)
            for file in files {
                try? FileManager.default.copyItem(at: Self.folder(of: id).appendingPathComponent(file), to: Self.folder(of: target).appendingPathComponent(file))
            }
        }
        talks.insert(copy, at: 0)
        save(target)
        return target
    }

    /// Discussions dont le titre ou un message contient tous les mots cherchés.
    func found(_ query: String) -> [ChatTalk] {
        let words = Fuzzy.fold(query).split(separator: " ").map(String.init)
        guard !words.isEmpty else { return talks }
        return talks.filter { talk in
            let text: String
            if let known = folded[talk.id], known.date == talk.updated, known.text.hasPrefix(Fuzzy.fold(talk.title)) { text = known.text } else {
                text = Fuzzy.fold(([talk.title] + talk.messages.flatMap { [$0.text] + $0.attachments.map(\.name) }).joined(separator: "\n"))
                folded[talk.id] = (talk.updated, text)
            }
            return words.allSatisfy { text.contains($0) }
        }
    }

    /// Pour le lanceur : les discussions dont le titre contient tous les mots (`query` déjà sans accents ni majuscules).
    func titled(_ query: String) -> [ChatTalk] {
        let words = query.split(separator: " ")
        return talks.filter { talk in let title = Fuzzy.fold(talk.title); return words.allSatisfy { title.contains($0) } }
    }

    // MARK: Messages

    /// Envoie un message ; crée la discussion si `id` est nil. Rend son identifiant.
    @discardableResult
    func send(_ text: String, uploads: [ChatUpload] = [], options: ChatOptions, in id: UUID? = nil) -> UUID? {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty || !uploads.isEmpty else { return nil }
        if let id, live[id] != nil { return nil }
        var talk = talk(id) ?? ChatTalk()
        let folder = Self.folder(of: talk.id)
        var attachments: [ChatAttachment] = []
        do {
            if !uploads.isEmpty { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
            for upload in uploads {
                let item = ChatAttachment(kind: upload.kind, name: upload.name, file: upload.id.uuidString + "." + upload.fileExtension,
                                          letters: upload.kind == .document ? String(decoding: upload.data, as: UTF8.self).count : nil)
                try upload.data.write(to: folder.appendingPathComponent(item.file), options: .atomic)
                attachments.append(item)
            }
        } catch {
            Toast.show(icon: "exclamationmark.triangle.fill", title: String(localized: "Pièce jointe non enregistrée"), message: error.localizedDescription)
            return nil
        }
        if talk.title.isEmpty { talk.title = Self.firstTitle(text.isEmpty ? uploads[0].name : text) }
        talk.options = options
        talk.messages.append(ChatMessage(role: .user, text: text, attachments: attachments))
        talk.updated = Date()
        talks.removeAll { $0.id == talk.id }
        talks.insert(talk, at: 0)
        ChatOptions.last = options
        save(talk.id)
        answer(talk.id)
        return talk.id
    }

    /// Les premiers mots de la question, en attendant mieux.
    static func firstTitle(_ text: String) -> String {
        let line = text.components(separatedBy: .newlines).first { !$0.trimmingCharacters(in: .whitespaces).isEmpty } ?? text
        guard line.count > 48 else { return line.trimmingCharacters(in: .whitespaces) }
        let cut = line.prefix(48)
        return (cut.lastIndex(of: " ").map { String(cut[..<$0]) } ?? String(cut)) + "…"
    }

    /// Remplace la dernière question (corrigée) : sa réponse est refaite.
    func resend(_ id: UUID, text: String, options: ChatOptions) {
        guard live[id] == nil, let last = talk(id)?.messages.lastIndex(where: { $0.role == .user }) else { return }
        change(id, touch: true) { talk in
            talk.messages[last].text = text.trimmingCharacters(in: .whitespacesAndNewlines)
            talk.messages[last].date = Date()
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
        guard let answer = live[id] else { return }
        jobs[id]?.cancel()
        finish(id, answer, stopped: true)
    }

    /// Fait répondre l'IA au dernier message de la discussion.
    private func answer(_ id: UUID) {
        guard let talk = talk(id), let question = talk.messages.last, question.role == .user else { return }
        failures[id] = nil
        guard let engine = talk.options.usable else {
            failures[id] = String(localized: "Aucune IA n'est réglée : ajoutez une clé Claude ou Gemini, ou un modèle local, dans Réglages › IA.")
            return
        }
        let answer = ClaudeAnswer()
        answer.beginChat(engine, stage: talk.options.library != nil ? String(localized: "Recherche dans vos documents…") : nil)
        live[id] = answer
        watchers[id] = answer.$state.removeDuplicates().receive(on: DispatchQueue.main).sink { [weak self, weak answer] state in
            guard let self, let answer, self.live[id] === answer else { return }
            switch state {
            case .done, .failed: self.finish(id, answer)
            default: break
            }
        }
        let folder = Self.folder(of: id), web = engine.maker == .claude && talk.options.web, deep = engine.maker == .claude && talk.options.deep
        jobs[id] = Task { @MainActor [weak self, weak answer] in
            let passages = await Self.passages(for: talk)
            let messages = talk.messages
            let parts = await Task.detached(priority: .userInitiated) { ChatWire.parts(messages, folder: folder, maker: engine.maker) }.value
            guard !Task.isCancelled, let self, let answer, self.live[id] === answer else { return }
            do {
                let request = try ChatWire.request(engine, parts: parts, passages: passages, web: web, deep: deep)
                let withoutWeb = web ? try ChatWire.request(engine, parts: parts, passages: passages, deep: deep) : nil
                answer.streamChat(request, passages: passages, web: web, withoutWeb: withoutWeb)
            } catch { answer.failChat(error.localizedDescription) }
        }
    }

    /// Les passages des documents qui concernent le dernier message. « Et pour les écoles ? » ne dit pas de quoi il
    /// parle : la suite d'une discussion cherche aussi avec la question d'avant.
    @MainActor private static func passages(for talk: ChatTalk) async -> [PassageHit] {
        guard let chosen = talk.options.library else { return [] }
        let enabled = LibraryStore.shared.enabled.map(\.id)
        let library = UUID(uuidString: chosen)
        // Bibliothèque retirée ou en pause depuis : rien, plutôt que chercher ailleurs sans le dire.
        guard !enabled.isEmpty, library.map(enabled.contains) ?? true else { return [] }
        let questions = talk.messages.filter { $0.role == .user }.map(\.text)
        guard let text = questions.last, !text.isEmpty else { return [] }
        let count = ClaudeConfig.passageCount
        let own = await PrompterKnowledge.passages(for: String(text.prefix(400)), count: count, in: library)
        guard questions.count > 1 else { return own }
        let near = await PrompterKnowledge.passages(for: String((questions[questions.count - 2].prefix(200) + " " + text).prefix(400)), count: count, in: library)
        var seen = Set<Int64>()
        return Array((own.prefix(count / 2 + 1) + near + own).filter { seen.insert($0.id).inserted }.prefix(count + 2))
    }

    /// La réponse est complète, arrêtée ou interrompue : ce qui est écrit rejoint la discussion.
    private func finish(_ id: UUID, _ answer: ClaudeAnswer, stopped: Bool = false) {
        guard live[id] === answer else { return }
        let message = Self.message(from: answer), old = replaced.removeValue(forKey: id)
        var problem: String?
        if case .failed(let why) = answer.state { problem = why }
        live[id] = nil
        watchers[id] = nil
        jobs[id] = nil
        answer.cancel()
        if var message {
            if stopped { message.note = String(localized: "Réponse arrêtée.") }
            if let problem { message.note = problem }
            change(id, touch: true) { $0.messages.append(message) }
        } else {
            // Rien n'est arrivé : la réponse d'avant, que l'on refaisait, reprend sa place.
            if let old { change(id) { $0.messages.append(old) } }
            if !stopped { failures[id] = problem ?? String(localized: "L'IA a renvoyé une réponse vide.") }
        }
        guard !stopped, problem == nil, let talk = talk(id) else { return }
        if !talk.titled, talk.messages.count == 2 { makeTitle(talk) }
        if message != nil { onFinished?(talk) }
    }

    /// Ce que l'IA a écrit, avec ses sources numérotées ; nil si rien n'est arrivé.
    static func message(from answer: ClaudeAnswer) -> ChatMessage? {
        let text = ClaudeRender.raw(answer).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        let documents = answer.cited.map { index -> ChatSource in
            let hit = answer.passages[index]
            return ChatSource(title: hit.title.isEmpty ? hit.fileName : hit.title, place: hit.shortPlace, path: hit.path, page: hit.page > 0 ? hit.page : nil)
        }
        let pages = answer.webSources.map { ChatSource(title: $0.title, place: $0.host, url: $0.url) }
        return ChatMessage(role: .assistant, text: text, sources: documents + pages, author: answer.modelName, note: answer.note)
    }

    private func makeTitle(_ talk: ChatTalk) {
        guard let engine = talk.options.usable, talk.messages.count > 1,
              let request = try? ChatWire.titleRequest(engine, question: talk.messages[0].text, answer: talk.messages[1].text) else { return }
        let id = talk.id, answer = ClaudeAnswer()
        answer.beginChat(engine, stage: nil)
        titling[id] = (answer, answer.$state.removeDuplicates().receive(on: DispatchQueue.main).sink { [weak self, weak answer] state in
            guard let self, let answer, self.titling[id]?.answer === answer else { return }
            switch state {
            case .done:
                // Renommée entre-temps par la personne : son titre reste.
                if let title = ChatWire.cleanTitle(answer.plainText), self.talk(id)?.titled == false {
                    self.change(id) { $0.title = title; $0.titled = true }
                }
                self.titling[id] = nil
            case .failed: self.titling[id] = nil
            default: break
            }
        })
        answer.streamChat(request)
    }

    // MARK: Depuis le lanceur

    /// La réponse affichée dans le lanceur devient une discussion, avec ses questions d'avant, son image et ses sources.
    func adopt(_ answer: ClaudeAnswer) -> UUID? {
        guard answer.state == .done, let last = Self.message(from: answer) else { return nil }
        var talk = ChatTalk(options: ChatOptions.last)
        if !answer.passages.isEmpty, answer.project == nil { talk.options.library = "all" }
        for turn in answer.turns {
            talk.messages.append(ChatMessage(role: .user, text: turn.question))
            // Ses numéros renvoient aux sources de toute la conversation, qui ne suivent pas : ils sont retirés.
            talk.messages.append(ChatMessage(role: .assistant, text: ClaudeRender.unmarked(turn.text), author: answer.modelName))
        }
        talk.messages.append(ChatMessage(role: .user, text: answer.question))
        talk.messages.append(last)
        if let image = answer.image, let upload = ChatUpload.image(image, name: String(localized: "Capture")) {
            let file = upload.id.uuidString + "." + upload.fileExtension
            do {
                try FileManager.default.createDirectory(at: Self.folder(of: talk.id), withIntermediateDirectories: true)
                try upload.data.write(to: Self.folder(of: talk.id).appendingPathComponent(file), options: .atomic)
                talk.messages[0].attachments = [ChatAttachment(kind: .image, name: upload.name, file: file)]
            } catch { return nil }
        }
        talk.title = Self.firstTitle(talk.messages[0].text)
        talks.insert(talk, at: 0)
        save(talk.id)
        return talk.id
    }
}
