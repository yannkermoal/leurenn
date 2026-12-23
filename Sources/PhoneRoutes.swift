import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Une demande de l'app iPhone, arrivée par la liaison chiffrée : la clé du QR code l'a déjà authentifiée.
struct PhoneRequest {
    let path: String
    let query: [String: String]
    let body: Data

    func decode<T: Decodable>(_ type: T.Type) -> T? { try? JSONDecoder().decode(type, from: body) }
}

/// Réponse à l'app iPhone.
enum PhoneReply {
    case json(any Encodable)
    case file(Data, type: String)
    case invalid, missing, tooLarge
}

/// Ce qui n'est ouvert qu'à l'app iPhone reliée, jamais à la page du navigateur : documents, réponses, écoute, carnet.
@MainActor
enum PhoneRoutes {
    /// Lecture des documents : un fichier resté dans le nuage peut se faire attendre, sans bloquer le Mac.
    private static let files = DispatchQueue(label: "TouchPresent.phone.files", qos: .userInitiated, attributes: .concurrent)

    /// Faux si cette adresse n'est pas pour elle.
    static func handle(_ request: PhoneRequest, _ reply: @escaping (PhoneReply) -> Void) -> Bool {
        let query = request.query, library = query["in"].flatMap(UUID.init)
        /// La réponse se prépare hors du fil principal.
        func later(_ work: @escaping () -> PhoneReply) { files.async { reply(work()) } }
        switch request.path {
        case "/libraries":
            reply(.json(LibraryStore.shared.enabled.map { VaultLibrary(id: $0.id, name: $0.name) }))
        case "/shelf":
            let shelf = PhoneFiles(LibraryStore.shared.enabled, only: nil)
            if request.body.isEmpty {
                let cards = PrompterModel.shared.cards
                later { .json(shelf.catalog(cards: cards)) }
            } else {
                guard let order = request.decode(ShelfOrder.self), order.paths.count <= ShelfOrder.most else { reply(.invalid); break }
                later { shelf.passages(order).map { .json($0) } ?? .missing }
            }
        case "/question":
            guard let question = request.decode(VaultRequest.self),
                  !question.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { reply(.invalid); break }
            reply(.json(PhoneQuestions.shared.reply(question)))
        case "/suggest":
            guard let question = request.decode(SuggestionRequest.self), !(question.question + question.context).isEmpty else { reply(.invalid); break }
            reply(.json(SuggestionDesk.shared.reply(question)))
        case "/listening":
            listen(query)
            reply(.json(ListeningMode.shared.forPhone))
        case "/notes":
            if !request.body.isEmpty {
                guard let change = request.decode(NotebookChange.self) else { reply(.invalid); break }
                PhoneNotebook.apply(change)
            }
            reply(PhoneNotebook.page.map { .json($0) } ?? .missing)
        case "/documents":
            let shelf = PhoneFiles(LibraryStore.shared.enabled, only: library)
            if let text = query["q"] { later { .json(shelf.search(text)) } } else {
                later { shelf.folder(query["path"] ?? "").map { .json($0) } ?? .missing }
            }
        case "/document":
            let shelf = PhoneFiles(LibraryStore.shared.enabled, only: library)
            later { shelf.read(query["path"] ?? "", image: query["image"]) }
        case "/link":
            let shelf = PhoneFiles(LibraryStore.shared.enabled, only: library)
            later { shelf.linked(query["to"] ?? "", from: query["path"] ?? "").map { .json($0) } ?? .missing }
        default: return false
        }
        return true
    }

    /// Ordres du mode écoute donnés depuis l'iPhone.
    private static func listen(_ query: [String: String]) {
        let mode = ListeningMode.shared
        if let hearing = query["source"].flatMap(ListeningMode.Hearing.init) { mode.hearing = hearing }
        switch query["do"] {
        case "start":
            // Pendant une présentation, l'écran appartient au public : le Mac écoute sans rien montrer.
            if SlideShow.shared.isOn { mode.start() } else { ListeningPanelController.shared.show(listening: true) }
        case "stop": mode.stop()
        case "now": mode.answerNow()
        case "answer": query["id"].flatMap(UUID.init).map { mode.answer($0, fresh: query["fresh"] == "1") }
        case "dismiss": query["id"].flatMap(UUID.init).map(mode.dismiss)
        default: break
        }
    }
}

// MARK: - Documents

/// Les documents de vos bibliothèques, en lecture seule. Seuls les fichiers indexés d'une bibliothèque active se
/// lisent ; les images d'une note, si elles sont dans la même bibliothèque.
struct PhoneFiles {
    private struct Shelf {
        let id: UUID
        let name: String
        let root: String
    }

    private let shelves: [Shelf]
    /// Au-delà, le document ne part pas sur l'iPhone.
    static let maxSize = 40_000_000
    static let maxText = 1_500_000

    init(_ libraries: [DocLibrary], only id: UUID?) {
        shelves = libraries.filter { id == nil || $0.id == id }.map {
            Shelf(id: $0.id, name: $0.name, root: $0.path)
        }
    }

    /// Chemins relatifs des documents indexés → fichiers.
    private func index(_ shelf: Shelf) -> [String: String] {
        var files: [String: String] = [:]
        for path in LibraryStore.shared.indexedFiles(shelf.id) {
            if let short = Self.relative(path, to: shelf.root) { files[short] = path }
        }
        return files
    }

    /// Chemin depuis `root`. nil si le fichier n'y est pas.
    static func relative(_ path: String, to root: String) -> String? {
        func cut(_ path: String, _ root: String) -> String? {
            let base = root.hasSuffix("/") ? root : root + "/"
            return path.hasPrefix(base) ? String(path.dropFirst(base.count)) : nil
        }
        // Le même dossier s'écrit de plusieurs façons (« /private/tmp » et « /tmp »).
        return cut(path, root) ?? cut((path as NSString).standardizingPath, (root as NSString).standardizingPath)
    }

    /// Avance quand une bibliothèque ou une réponse préparée change. Annoncée à l'iPhone, qui met alors sa copie à jour.
    @MainActor static var revision: Int {
        var hasher = Hasher()
        for library in LibraryStore.shared.enabled {
            hasher.combine(library.id)
            hasher.combine(library.name)
            hasher.combine(library.indexedAt)
        }
        for card in PrompterModel.shared.cards { hasher.combine(card.question + card.answer) }
        return hasher.finalize()
    }

    /// Ce que l'iPhone peut garder. Les chemins complets restent sur le Mac.
    func catalog(cards: [PrompterCard]) -> ShelfCatalog {
        ShelfCatalog(libraries: shelves.map { shelf in
            ShelfCatalog.Library(id: shelf.id, name: shelf.name, documents: LibraryStore.shared.contents(shelf.id).compactMap { file in
                Self.relative(file.path, to: shelf.root).map { .init(path: $0, stamp: file.stamp, passages: file.passages) }
            })
        }, cards: cards)
    }

    /// Le texte des documents demandés, découpé en passages. nil : bibliothèque retirée ou en pause.
    func passages(_ order: ShelfOrder) -> [ShelfPassage]? {
        guard let shelf = shelves.first(where: { $0.id == order.library }) else { return nil }
        let files = index(shelf), wanted = order.paths.compactMap { files[$0] }
        return LibraryStore.shared.passages(in: shelf.id, of: wanted).compactMap { path, passage in
            Self.relative(path, to: shelf.root).map {
                ShelfPassage(path: $0, title: passage.title, body: passage.body, page: passage.page, context: passage.context)
            }
        }
    }

    /// Contenu d'un dossier. nil : bibliothèque retirée ou en pause.
    func folder(_ path: String) -> VaultFolder? {
        guard let shelf = shelves.first, shelves.count == 1 else { return nil }
        let files = index(shelf)
        var folder = VaultFolder.at(path, of: Array(files.keys), in: shelf.id)
        for i in folder.files.indices { describe(&folder.files[i], files[folder.files[i].path]) }
        return folder
    }

    private func describe(_ file: inout VaultFile, _ path: String?) {
        guard let path, let facts = try? FileManager.default.attributesOfItem(atPath: path) else { return }
        file.size = facts[.size] as? Int ?? 0
        file.date = facts[.modificationDate] as? Date
    }

    /// L'extrait d'une recherche, sur une ligne : il s'ouvre un peu avant le mot trouvé, pour qu'il se lise à l'écran.
    static func excerpt(_ snippet: String) -> String {
        let text = MarkdownText.plain(snippet).split(whereSeparator: \.isWhitespace).joined(separator: " ")
        var start = text.startIndex
        if let match = text.firstIndex(of: "\u{2}"), text.distance(from: start, to: match) > 60 {
            let near = text.index(match, offsetBy: -45)
            start = text[near..<match].firstIndex(of: " ").map { text.index(after: $0) } ?? near
        }
        return (start > text.startIndex ? "… " : "") + text[start...].filter { $0 != "\u{2}" && $0 != "\u{3}" }
    }

    /// Documents qui parlent de ce texte, ou qui le portent dans leur nom ; ces derniers en tête.
    func search(_ text: String) -> [VaultFile] {
        let words = SpeechText.words(text)
        guard !words.isEmpty else { return [] }
        var found: [VaultFile] = [], seen = Set<String>()
        for shelf in shelves {
            for (path, full) in index(shelf).sorted(by: { $0.key.localizedStandardCompare($1.key) == .orderedAscending }) {
                let name = SpeechText.fold((path as NSString).lastPathComponent)
                guard words.allSatisfy(name.contains), found.count < 12 else { continue }
                var file = VaultFile(library: shelf.id, path: path)
                describe(&file, full)
                seen.insert(file.id)
                found.append(file)
            }
        }
        for hit in LibraryStore.shared.search(text, in: shelves.count == 1 ? shelves[0].id : nil, limit: 40) {
            guard let shelf = shelves.first(where: { $0.id == hit.libraryID }), let path = Self.relative(hit.path, to: shelf.root) else { continue }
            var file = VaultFile(library: shelf.id, path: path)
            guard seen.insert(file.id).inserted else { continue }
            describe(&file, hit.path)
            file.excerpt = Self.excerpt(hit.snippet)
            file.page = hit.page > 0 ? hit.page : nil
            found.append(file)
        }
        return Array(found.prefix(40))
    }

    /// Le document, ou l'image `image` citée par cette note.
    func read(_ path: String, image: String?) -> PhoneReply {
        guard let shelf = shelves.first, shelves.count == 1 else { return .missing }
        let files = index(shelf)
        guard let full = files[path] else { return .missing }
        var url = URL(fileURLWithPath: full)
        if let image {
            guard let found = NoteImages.resolve(image, note: url, root: URL(fileURLWithPath: shelf.root), byName: { Self.named($0, in: files) }),
                  DocLibrary.imageExtensions.contains(found.pathExtension.lowercased()),
                  // « ../../ », un chemin complet ou un raccourci ne font pas sortir de la bibliothèque.
                  Self.relative(found.resolvingSymlinksInPath().path, to: URL(fileURLWithPath: shelf.root).resolvingSymlinksInPath().path) != nil
            else { return .missing }
            url = found
        }
        let size = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? Int ?? 0
        guard size <= Self.maxSize else { return .tooLarge }
        switch VaultFile(library: shelf.id, path: url.path).kind {
        case .image: return Self.picture(url, size: size)
        case .pdf: return (try? Data(contentsOf: url)).map { .file($0, type: "application/pdf") } ?? .missing
        case .text:
            guard let data = try? Data(contentsOf: url) else { return .missing }
            var text = String(data: data, encoding: .utf8) ?? String(decoding: data, as: UTF8.self)
            if ["html", "htm"].contains(url.pathExtension.lowercased()) { text = LibraryStore.stripHTML(text) }
            guard text.utf8.count <= Self.maxText else { return .tooLarge }
            return .file(Data(text.utf8), type: "text/plain; charset=utf-8")
        }
    }

    /// Une image à la taille d'un iPhone : une photo de 12 Mo n'a pas à traverser le Wi-Fi.
    private static func picture(_ url: URL, size: Int) -> PhoneReply {
        if size <= 1_500_000 { return (try? Data(contentsOf: url)).map { .file($0, type: "image/\(url.pathExtension.lowercased())") } ?? .missing }
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                        kCGImageSourceThumbnailMaxPixelSize: 2400]
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return .missing }
        // Un schéma sur fond transparent deviendrait noir en JPEG.
        let clear = ![.none, .noneSkipFirst, .noneSkipLast].contains(image.alphaInfo), type = clear ? UTType.png : .jpeg
        let data = NSMutableData()
        guard let output = CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil) else { return .missing }
        CGImageDestinationAddImage(output, image, [kCGImageDestinationLossyCompressionQuality: 0.8] as CFDictionary)
        return CGImageDestinationFinalize(output) ? .file(data as Data, type: clear ? "image/png" : "image/jpeg") : .missing
    }

    /// Le document désigné par un lien de note : « [[Contrat]] » ou « [voir](../Clients/Contrat.md) ».
    func linked(_ target: String, from path: String) -> VaultFile? {
        guard let shelf = shelves.first, shelves.count == 1 else { return nil }
        let files = index(shelf)
        guard let note = files[path] else { return nil }
        let bare = (target.removingPercentEncoding ?? target).components(separatedBy: "#")[0].trimmingCharacters(in: .whitespaces)
        guard !bare.isEmpty else { return nil }
        let near = URL(fileURLWithPath: note).deletingLastPathComponent().appendingPathComponent(bare).standardizedFileURL.path
        let candidates = [Self.relative(near, to: shelf.root), bare].compactMap { $0 }
        for candidate in candidates.flatMap({ [$0, $0 + ".md"] }) where files[candidate] != nil {
            return VaultFile(library: shelf.id, path: candidate)
        }
        return (Self.named(bare, in: files) ?? Self.named(bare + ".md", in: files))
            .flatMap { Self.relative($0, to: shelf.root) }.map { VaultFile(library: shelf.id, path: $0) }
    }

    /// Un fichier retrouvé par son nom ou la fin de son chemin ; le plus proche de la racine s'il y en a plusieurs.
    private static func named(_ name: String, in files: [String: String]) -> String? {
        let end = "/" + name.lowercased()
        return files.filter { ("/" + $0.key.lowercased()).hasSuffix(end) }.min { ($0.key.count, $0.key) < ($1.key.count, $1.key) }?.value
    }
}
