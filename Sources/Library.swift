import AppKit
import PDFKit
import SQLite3
import SwiftUI

/// Bibliothèques : des dossiers que l'utilisateur ajoute lui-même (cours, documentation, notes),
/// indexés sur ce Mac pour les retrouver depuis le lanceur (« ? » ou le mot-clé de la bibliothèque).
/// Les fichiers restent où ils sont : seul un index (texte découpé en passages) est gardé,
/// dans le dossier de données de Leurenn. Rien n'est importé sans action de l'utilisateur.
struct DocLibrary: Codable, Identifiable, Equatable {
    var id = UUID()
    var name: String
    var keyword: String
    var path: String
    var types: [String]
    var enabled = true
    var fileCount = 0
    var passageCount = 0
    var indexedAt: Date?

    /// Types de fichiers proposés, et les extensions de chacun.
    static let kinds: [(id: String, title: String, extensions: [String])] = [
        ("pdf", "PDF", ["pdf"]),
        ("md", "Markdown", ["md", "markdown", "mdx"]),
        ("txt", String(localized: "Texte"), ["txt", "text"]),
        ("html", "HTML", ["html", "htm"]),
        ("code", "Code", ["swift", "js", "mjs", "ts", "tsx", "jsx", "py", "rb", "java", "kt", "go", "rs", "c", "h",
                          "cpp", "hpp", "m", "cs", "php", "css", "scss", "sql", "sh", "zsh", "yml", "yaml", "toml", "json"]),
        ("img", String(localized: "Images"), ["png", "jpg", "jpeg", "heic", "webp", "gif", "tiff", "tif", "bmp"]),
    ]
    static let defaultTypes = ["pdf", "md", "txt", "html", "img"]
    static let imageExtensions = Set(kinds.first { $0.id == "img" }?.extensions ?? [])

    var extensions: Set<String> {
        Set(Self.kinds.filter { types.contains($0.id) }.flatMap(\.extensions))
    }

    /// Mot-clé tiré du nom : minuscules, sans accents ni espaces (« Mes cours » → « mescours »).
    static func keyword(from name: String) -> String {
        let folded = name.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current).lowercased()
        let kept = folded.filter { $0.isLetter || $0.isNumber }
        return String(kept.prefix(16))
    }
}

/// Un passage retrouvé par la recherche.
struct PassageHit: Identifiable, Equatable {
    let id: Int64
    let libraryID: UUID
    let path: String
    /// Page du PDF, comptée à partir de 1 (0 : pas de page).
    let page: Int
    let title: String
    /// Extrait avec les mots trouvés entre \u{2} et \u{3}.
    let snippet: String
    /// D'où vient le passage : dossiers, document et titres au-dessus (« CRM › Contrats clients › Tarifs »).
    var context = ""
    /// Ajouté parce qu'il est lié par le sens à un passage trouvé, pas par la recherche elle-même.
    var linked = false
    /// Texte porté par le passage lui-même (fiche d'un projet, compte rendu) : il n'est pas dans l'index.
    var own: Own?
    struct Own: Equatable { let text: String, place: String }

    /// Le titre précédé de son contexte : ce que lisent l'IA et le reranker.
    var fullTitle: String { context.isEmpty ? title : context + " › " + title }
    /// Document et page, en court (« Contrats clients, p. 3 »).
    var shortPlace: String {
        ImageText.prettyName(((path as NSString).lastPathComponent as NSString).deletingPathExtension) + (page > 0 ? ", p. \(page)" : "")
    }
    var fileName: String { own?.place ?? (path as NSString).lastPathComponent }
    var isPDF: Bool { path.lowercased().hasSuffix(".pdf") }
    var isImage: Bool { DocLibrary.imageExtensions.contains((path as NSString).pathExtension.lowercased()) }
    /// Markdown ou HTML : le passage peut afficher une image.
    var isNote: Bool { ["md", "markdown", "mdx", "html", "htm"].contains((path as NSString).pathExtension.lowercased()) }
}

extension Notification.Name {
    static let librariesChanged = Notification.Name("TouchPresentLibrariesChanged")
}

final class LibraryStore: ObservableObject {
    static let shared = LibraryStore()

    @Published private(set) var libraries: [DocLibrary] = []
    /// Indexation en cours : fichiers traités / fichiers à traiter.
    @Published private(set) var progress: [UUID: (done: Int, total: Int)] = [:]

    /// Écritures (indexation) sur une file en arrière-plan ; lectures (recherche) sur une seconde
    /// connexion, pour que le lanceur réponde même pendant une longue indexation (mode WAL).
    private let queue = DispatchQueue(label: "io.github.touchpresent.library", qos: .utility)
    private let readQueue = DispatchQueue(label: "io.github.touchpresent.library.read", qos: .userInitiated)
    private var db: OpaquePointer?
    private var readDB: OpaquePointer?
    private var pending: [UUID] = []
    /// Demandées pendant leur propre indexation : elles repassent ensuite (vrai : sans l'afficher).
    private var again: [UUID: Bool] = [:]
    /// Surveillance des dossiers : nil tant que l'app ne l'a pas demandée.
    private var watcher: FolderWatcher?
    private var changed: Set<UUID> = []
    private var changedSince: Date?
    private var changeWork: DispatchWorkItem?
    private var mountObserver: Any?
    private let lock = NSLock()
    private var cancelledIDs: Set<UUID> = []
    /// Image affichée par un passage de note (clé : passage et fichier) ; vidé après chaque indexation.
    private var noteImages: [String: URL?] = [:]

    private func cancel(_ id: UUID, _ on: Bool) {
        lock.lock(); defer { lock.unlock() }
        if on { cancelledIDs.insert(id) } else { cancelledIDs.remove(id) }
    }

    private func isCancelled(_ id: UUID) -> Bool {
        lock.lock(); defer { lock.unlock() }
        return cancelledIDs.contains(id)
    }

    static var folder: URL {
        AppName.support.appendingPathComponent("Bibliothèques", isDirectory: true)
    }
    private var listURL: URL { Self.folder.appendingPathComponent("bibliotheques.json") }

    init() {
        try? FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
        if let data = try? Data(contentsOf: listURL),
           let saved = try? JSONDecoder().decode([DocLibrary].self, from: data) {
            libraries = saved
        }
        // Index d'une ancienne version, sans le contexte des passages : tout est relu une fois.
        if openDatabase() { DispatchQueue.main.async { self.refreshAll() } }
    }

    func isIndexing(_ id: UUID) -> Bool { progress[id] != nil }
    var enabled: [DocLibrary] { libraries.filter(\.enabled) }

    // MARK: Gestion

    /// Ajoute un dossier choisi par l'utilisateur et lance son indexation.
    func add(path: String, name: String, keyword: String, types: [String]) {
        var key = DocLibrary.keyword(from: keyword.isEmpty ? name : keyword)
        if key.isEmpty { key = "biblio" }
        var unique = key, n = 2
        while libraries.contains(where: { $0.keyword == unique }) { unique = key + "\(n)"; n += 1 }
        let library = DocLibrary(name: name.isEmpty ? (path as NSString).lastPathComponent : name,
                                 keyword: unique, path: path, types: types.isEmpty ? DocLibrary.defaultTypes : types)
        libraries.append(library)
        save()
        index(library.id)
    }

    /// Retire une bibliothèque : son index est effacé, ses fichiers ne sont pas touchés.
    func remove(_ id: UUID) {
        cancel(id, true)
        again[id] = nil
        changed.remove(id)
        libraries.removeAll { $0.id == id }
        save()
        queue.async { [weak self] in
            self?.exec("DELETE FROM passages WHERE library = ?", [id.uuidString])
            self?.exec("DELETE FROM files WHERE library = ?", [id.uuidString])
        }
    }

    func update(_ id: UUID, _ change: (inout DocLibrary) -> Void) {
        guard let i = libraries.firstIndex(where: { $0.id == id }) else { return }
        change(&libraries[i])
        save()
    }

    /// Change les types de fichiers d'une bibliothèque déjà ajoutée, puis la réindexe (il en faut au moins un).
    func setTypes(_ id: UUID, _ types: [String]) {
        guard !types.isEmpty else { return }
        update(id) { $0.types = DocLibrary.kinds.map(\.id).filter(types.contains) }
        index(id)
    }

    func setKeyword(_ id: UUID, _ keyword: String) {
        let key = DocLibrary.keyword(from: keyword)
        guard !key.isEmpty, !libraries.contains(where: { $0.keyword == key && $0.id != id }) else { return }
        update(id) { $0.keyword = key }
    }

    /// Au lancement de l'app : remet à jour les bibliothèques déjà ajoutées (seuls les fichiers modifiés sont relus).
    func refreshAll() {
        libraries.filter(\.enabled).forEach { index($0.id, automatic: true) }
    }

    // MARK: Mise à jour automatique

    /// Calme attendu après un changement avant de relire (une copie ou une série d'enregistrements ne compte qu'une
    /// fois), et attente au plus quand les changements ne s'arrêtent pas.
    static var quietDelay: TimeInterval = 3
    static var longestDelay: TimeInterval = 30

    /// Surveille les dossiers des bibliothèques activées ; seuls les fichiers modifiés sont relus.
    func startWatching() {
        guard watcher == nil else { return }
        watcher = FolderWatcher { [weak self] in self?.foldersChanged($0) }
        updateWatchedFolders()
        // Disque externe rebranché : sa surveillance repart, et ce qui a changé ailleurs est relu.
        mountObserver = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didMountNotification, object: nil, queue: .main) { [weak self] note in
            guard let self, let volume = (note.userInfo?[NSWorkspace.volumeURLUserInfoKey] as? URL)?.path else { return }
            let back = self.enabled.filter { $0.path == volume || $0.path.hasPrefix(volume + "/") }
            guard !back.isEmpty else { return }
            self.updateWatchedFolders(restart: true)
            back.forEach { self.index($0.id, automatic: true, quiet: true) }
        }
    }

    func stopWatching() {
        watcher?.stop()
        watcher = nil
        changeWork?.cancel()
        changed = []
        changedSince = nil
        if let mountObserver { NSWorkspace.shared.notificationCenter.removeObserver(mountObserver) }
        mountObserver = nil
    }

    private func updateWatchedFolders(restart: Bool = false) {
        watcher?.watch(enabled.map(\.path), restart: restart)
    }

    private func foldersChanged(_ changes: [FolderWatcher.Change]) {
        let hit = enabled.filter { library in
            let extensions = Set(library.extensions)
            return changes.contains { FolderWatcher.concerns($0, root: library.path, extensions: extensions, skipped: Self.skippedFolders) }
        }
        guard !hit.isEmpty else { return }
        changed.formUnion(hit.map(\.id))
        let since = changedSince ?? Date()
        changedSince = since
        changeWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            let ids = self.changed
            self.changed = []
            self.changedSince = nil
            self.enabled.filter { ids.contains($0.id) }.forEach { self.index($0.id, automatic: true, quiet: true) }
        }
        changeWork = work
        let wait = min(Self.quietDelay, max(0, Self.longestDelay - Date().timeIntervalSince(since)))
        DispatchQueue.main.asyncAfter(deadline: .now() + wait, execute: work)
    }

    private func save() {
        if let data = try? JSONEncoder().encode(libraries) { try? data.write(to: listURL, options: .atomic) }
        updateWatchedFolders()
        NotificationCenter.default.post(name: .librariesChanged, object: nil)
    }

    // MARK: Indexation

    /// `automatic` : au lancement ou après un changement dans le dossier, sans que l'utilisateur l'ait demandé.
    /// `quiet` : l'avancement ne s'affiche que s'il y a beaucoup à relire.
    func index(_ id: UUID, automatic: Bool = false, quiet: Bool = false) {
        guard let library = libraries.first(where: { $0.id == id }) else { return }
        guard !pending.contains(id) else {
            again[id] = quiet && again[id] ?? true
            return
        }
        pending.append(id)
        cancel(id, false)
        if !quiet { progress[id] = (0, 0) }
        queue.async { [weak self] in self?.runIndex(library, automatic: automatic, quiet: quiet) }
    }

    private func finished(_ id: UUID) {
        pending.removeAll { $0 == id }
        progress[id] = nil
        lock.lock(); noteImages = [:]; lock.unlock()
        if let quiet = again.removeValue(forKey: id) { index(id, automatic: true, quiet: quiet) }
    }

    private static func modified(_ file: URL) -> Double {
        (try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate)?.timeIntervalSince1970 ?? 0
    }

    /// Un fichier en cours d'écriture ou pas encore téléchargé ne s'ouvre pas : ses anciens passages restent.
    private static func opens(_ file: URL) -> Bool {
        file.pathExtension.lowercased() == "pdf" ? PDFDocument(url: file) != nil : (try? FileHandle(forReadingFrom: file)) != nil
    }

    private func runIndex(_ library: DocLibrary, automatic: Bool, quiet: Bool) {
        let files = Self.files(in: library)
        let key = library.id.uuidString
        var known: [String: Double] = [:]
        query(db, "SELECT path, mtime FROM files WHERE library = ?", [key]) { row in
            known[Self.text(row, 0)] = sqlite3_column_double(row, 1)
        }
        // Dossier introuvable (disque débranché, Drive arrêté) : l'index reste, au lieu de tout effacer.
        var isFolder: ObjCBool = false
        let reachable = FileManager.default.fileExists(atPath: library.path, isDirectory: &isFolder) && isFolder.boolValue
        if !known.isEmpty, !reachable || automatic && files.isEmpty {
            DispatchQueue.main.async { self.finished(library.id) }
            return
        }
        // Fichiers disparus ou décochés : retirés de l'index.
        let present = Set(files.map(\.path))
        let removed = known.keys.filter { !present.contains($0) }
        let stale = files.filter { known[$0.path] != Self.modified($0) }.count
        if quiet, removed.isEmpty, stale == 0 {
            DispatchQueue.main.async { self.finished(library.id) }
            return
        }
        let shown = !quiet || stale > 5
        for gone in removed {
            exec("DELETE FROM passages WHERE path = ? AND library = ?", [gone, key])
            exec("DELETE FROM files WHERE path = ? AND library = ?", [gone, key])
        }
        for (i, file) in files.enumerated() {
            if isCancelled(library.id) { break }
            let mtime = Self.modified(file)
            if known[file.path] != mtime {
                let passages = Self.passages(of: file, root: URL(fileURLWithPath: library.path, isDirectory: true))
                if passages.isEmpty, known[file.path] != nil, !Self.opens(file) { continue }
                exec("BEGIN")
                exec("DELETE FROM passages WHERE path = ? AND library = ?", [file.path, key])
                for p in passages {
                    exec("INSERT INTO passages(title, body, library, path, page, context) VALUES (?, ?, ?, ?, ?, ?)",
                         [p.title, p.body, key, file.path, String(p.page), p.context])
                }
                exec("INSERT OR REPLACE INTO files(path, library, mtime, passages) VALUES (?, ?, ?, ?)",
                     [file.path, key, String(mtime), String(passages.count)])
                exec("COMMIT")
            }
            if shown, i % 2 == 0 || i == files.count - 1 {
                DispatchQueue.main.async { self.progress[library.id] = (i + 1, files.count) }
            }
        }
        var count = 0
        query(db, "SELECT count(*) FROM passages WHERE library = ?", [key]) { count = Int(sqlite3_column_int64($0, 0)) }
        DispatchQueue.main.async {
            self.finished(library.id)
            guard !self.isCancelled(library.id) else { return }
            self.update(library.id) {
                $0.fileCount = files.count
                $0.passageCount = count
                $0.indexedAt = Date()
            }
        }
    }

    static let skippedFolders: Set<String> = ["node_modules", ".git", "build", "dist", ".build", "DerivedData", "Pods", ".next", "vendor"]

    /// Fichiers du dossier aux types choisis (dossiers cachés, paquets, node_modules, .git et build ignorés).
    static func files(in library: DocLibrary) -> [URL] {
        let root = URL(fileURLWithPath: library.path, isDirectory: true)
        let exts = library.extensions
        guard let walker = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.isDirectoryKey, .fileSizeKey],
                                                          options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { return [] }
        var found: [URL] = []
        for case let url as URL in walker {
            if skippedFolders.contains(url.lastPathComponent) { walker.skipDescendants(); continue }
            guard exts.contains(url.pathExtension.lowercased()) else { continue }
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            if size > 0, size < 200_000_000 { found.append(url) }
            if found.count >= 5000 { break }
        }
        return found.sorted { $0.path < $1.path }
    }

    /// Nombre de fichiers qui seraient indexés (affiché avant d'importer).
    static func count(path: String, types: [String]) -> Int {
        files(in: DocLibrary(name: "", keyword: "", path: path, types: types)).count
    }

    // MARK: Découpage

    struct Passage {
        let title: String, body: String, page: Int
        /// Dossiers, document et titres au-dessus du passage.
        var context = ""
    }

    /// Contexte d'un passage : dossiers sous la racine de la bibliothèque, nom lisible du document, titres au-dessus.
    /// Un passage sans titre à lui porte le nom du fichier (`title`) : le document n'est alors pas répété.
    static func context(of url: URL, root: URL?, title: String, headings: [String] = []) -> String {
        let folder = url.deletingLastPathComponent().standardizedFileURL.pathComponents
        let base = root?.standardizedFileURL.pathComponents ?? folder
        let folders = folder.count > base.count && Array(folder.prefix(base.count)) == base ? Array(folder.dropFirst(base.count)) : []
        let name = url.deletingPathExtension().lastPathComponent
        return (folders + [title == name ? "" : ImageText.prettyName(name)] + headings).filter { !$0.isEmpty }.joined(separator: " › ")
    }

    /// `root` : dossier de la bibliothèque, pour noter le dossier d'un document ou d'une image.
    static func passages(of url: URL, root: URL? = nil) -> [Passage] {
        let ext = url.pathExtension.lowercased()
        let name = url.deletingPathExtension().lastPathComponent
        if DocLibrary.imageExtensions.contains(ext) { return imagePassages(of: url, root: root) }
        if ext == "pdf" {
            guard let doc = PDFDocument(url: url) else { return [] }
            var result: [Passage] = []
            for i in 0..<doc.pageCount {
                guard let raw = doc.page(at: i)?.string else { continue }
                let lines = raw.components(separatedBy: .newlines).map(clean)
                let title = lines.first(where: isTitle) ?? name
                let context = context(of: url, root: root, title: title)
                for body in chunks(lines) { result.append(Passage(title: title, body: body, page: i + 1, context: context)) }
            }
            return result
        }
        guard var text = (try? String(contentsOf: url, encoding: .utf8)) ?? (try? String(contentsOf: url, encoding: .isoLatin1))
        else { return [] }
        if ext == "html" || ext == "htm" { text = stripHTML(text) }
        if ["md", "markdown", "mdx"].contains(ext) {
            // Une section par titre Markdown ; elle garde les titres au-dessus d'elle.
            var result: [Passage] = []
            var title = name
            var section: [String] = []
            var above: [(level: Int, title: String)] = []
            var code = false
            func flush() {
                let context = context(of: url, root: root, title: title, headings: above.dropLast().map(\.title))
                for body in chunks(section) { result.append(Passage(title: title, body: body, page: 0, context: context)) }
            }
            for line in text.components(separatedBy: .newlines) {
                if line.hasPrefix("```") || line.hasPrefix("~~~") { code.toggle() }
                // Un « # » dans un bloc de code est un commentaire, pas un titre.
                if !code, line.range(of: "^#{1,6}\\s+\\S", options: .regularExpression) != nil {
                    flush()
                    section = [line]
                    title = line.trimmingCharacters(in: CharacterSet(charactersIn: "# "))
                    let level = line.prefix { $0 == "#" }.count
                    above.removeAll { $0.level >= level }
                    above.append((level, title))
                } else {
                    section.append(line)
                }
            }
            flush()
            return result
        }
        return chunks(text.components(separatedBy: .newlines)).map { Passage(title: name, body: $0, page: 0, context: context(of: url, root: root, title: name)) }
    }

    /// Une image : son nom en titre (les mots du nom comptent le plus), puis « Image · dossier » et le texte
    /// lu dedans. Sans texte, elle reste trouvable par son nom et son dossier.
    static func imagePassages(of url: URL, root: URL?) -> [Passage] {
        guard let size = ImageText.pixelSize(url), ImageText.worthIndexing(size) else { return [] }
        let title = ImageText.prettyName(url.deletingPathExtension().lastPathComponent)
        let header = "Image · " + ImageText.folderTrail(url, root: root)
        let read = ImageText.load(url, side: 2600).map(ImageText.recognize) ?? ""
        let lines = read.components(separatedBy: .newlines).map(clean).filter { !$0.isEmpty }
        let parts = lines.isEmpty ? [] : Array(chunks(lines).prefix(6))
        guard !parts.isEmpty else { return [Passage(title: title, body: header, page: 0)] }
        return parts.map { Passage(title: title, body: header + "\n" + $0, page: 0) }
    }

    /// Passages d'environ 900 caractères, coupés entre deux paragraphes, avec un léger chevauchement.
    static func chunks(_ lines: [String], target: Int = 900) -> [String] {
        var result: [String] = []
        var current: [String] = []
        var length = 0
        for line in lines {
            let t = line.trimmingCharacters(in: .whitespaces)
            if t.isEmpty && length < target { continue }
            current.append(t)
            length += t.count + 1
            if length >= target {
                result.append(current.joined(separator: "\n"))
                // Chevauchement : la dernière ligne repart dans le passage suivant.
                current = current.last.map { $0.count < 240 ? [$0] : [] } ?? []
                length = current.first?.count ?? 0
            }
        }
        let rest = current.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        if rest.count > 40 || result.isEmpty && !rest.isEmpty { result.append(rest) }
        return result
    }

    /// « T I T R E  E S P A C É » → « TITRE ESPACÉ » ; espaces en trop retirés.
    static func clean(_ line: String) -> String {
        var t = line.trimmingCharacters(in: .whitespaces)
        if t.count >= 5, t.range(of: #"^(\S )+\S$"#, options: .regularExpression) != nil {
            t = t.replacingOccurrences(of: "  ", with: "\u{1}").replacingOccurrences(of: " ", with: "")
                .replacingOccurrences(of: "\u{1}", with: " ")
        }
        return t.replacingOccurrences(of: #"\s{2,}"#, with: " ", options: .regularExpression)
    }

    private static func isTitle(_ line: String) -> Bool {
        guard line.count >= 12, line.count <= 100, line.contains(" "), line.contains(where: \.isLetter),
              !line.hasSuffix("."), line.first.map({ !$0.isPunctuation }) ?? false else { return false }
        // Bandeaux en lettres espacées (« F O R M AT I O N ») : pas un titre de passage.
        let words = line.split(separator: " ")
        let single = words.filter { $0.count == 1 }.count
        return Double(single) / Double(words.count) < 0.5
    }

    static func stripHTML(_ html: String) -> String {
        var t = html.replacingOccurrences(of: #"(?is)<(script|style)[^>]*>.*?</\1>"#, with: " ", options: .regularExpression)
        t = t.replacingOccurrences(of: #"(?i)<(br|/p|/div|/li|/h[1-6]|/tr)[^>]*>"#, with: "\n", options: .regularExpression)
        t = t.replacingOccurrences(of: "<[^>]+>", with: " ", options: .regularExpression)
        for (entity, char) in ["&nbsp;": " ", "&amp;": "&", "&lt;": "<", "&gt;": ">", "&quot;": "\"", "&#39;": "'", "&apos;": "'"] {
            t = t.replacingOccurrences(of: entity, with: char)
        }
        return t
    }

    // MARK: Recherche

    /// Mots trop courants pour aider à trouver un passage.
    private static let stopwords: Set<String> = [
        "le", "la", "les", "un", "une", "des", "de", "du", "et", "ou", "en", "au", "aux", "a", "à", "est", "sont", "que",
        "qui", "quoi", "dans", "pour", "par", "sur", "avec", "sans", "ce", "cet", "cette", "ces", "se", "sa", "son", "ses",
        "il", "elle", "on", "nous", "vous", "ils", "je", "tu", "me", "te", "ne", "pas", "plus", "comment", "pourquoi",
        "quand", "quel", "quelle", "quels", "quelles", "faire", "fait", "y", "l", "d", "c", "j", "qu", "s", "n", "t",
        "the", "a", "an", "of", "to", "in", "is", "and", "or", "for", "how", "what", "why", "with", "on",
    ]

    static func terms(of query: String) -> [String] {
        let folded = RequestPhrase.strip(query).lowercased()
        let words = folded.components(separatedBy: CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "_")).inverted)
        var seen = Set<String>()
        return words.filter { w in
            !w.isEmpty && !stopwords.contains(w) && (w.count > 1 || w.allSatisfy(\.isNumber)) && seen.insert(w).inserted
        }
    }

    /// Les meilleurs passages pour la requête (bm25 : le titre compte quatre fois plus que le texte, le contexte une fois et demie), un seul par page :
    /// d'abord ceux qui contiennent tous les mots, puis ceux qui en contiennent une partie.
    func search(_ input: String, in library: UUID? = nil, limit: Int = 24) -> [PassageHit] {
        let filter = DateFilter.parse(input)
        let text = filter.text
        let terms = Self.terms(of: text)
        let ids = (library.map { [$0] } ?? enabled.map(\.id)).map(\.uuidString)
        guard !terms.isEmpty, !ids.isEmpty else { return [] }
        // depuis:/avant: : seulement les fichiers dont la date de modification est dans l'intervalle.
        var dated = ""
        if let from = filter.from {
            dated += " AND (SELECT mtime FROM files f WHERE f.path = passages.path AND f.library = passages.library) >= \(from.timeIntervalSince1970)"
        }
        if let to = filter.to {
            dated += " AND (SELECT mtime FROM files f WHERE f.path = passages.path AND f.library = passages.library) < \(to.timeIntervalSince1970)"
        }
        let quoted = terms.map { "\"\($0.replacingOccurrences(of: "\"", with: ""))\"*" }
        var matches = [quoted.joined(separator: " ")]
        if quoted.count > 1 { matches.append(quoted.joined(separator: " OR ")) }
        let placeholders = Array(repeating: "?", count: ids.count).joined(separator: ",")
        let sql = """
        SELECT rowid, library, path, page, title, snippet(passages, 1, char(2), char(3), '…', 24), context
        FROM passages WHERE passages MATCH ? AND library IN (\(placeholders))\(dated)
        ORDER BY bm25(passages, 4.0, 1.0, 0, 0, 0, 1.5) LIMIT \(limit * 3)
        """
        var hits: [PassageHit] = []
        var seenPages = Set<String>()
        readQueue.sync {
            for match in matches where hits.count < limit {
                query(readDB, sql, [match] + ids) { row in
                    let path = Self.text(row, 2)
                    let page = Int(sqlite3_column_int64(row, 3))
                    let id = sqlite3_column_int64(row, 0)
                    guard hits.count < limit, !hits.contains(where: { $0.id == id }),
                          seenPages.insert("\(path)#\(page)").inserted || page == 0,
                          let library = UUID(uuidString: Self.text(row, 1)) else { return }
                    hits.append(PassageHit(id: id, libraryID: library, path: path, page: page,
                                           title: Self.text(row, 4), snippet: Self.text(row, 5), context: Self.text(row, 6)))
                }
            }
        }
        return hits
    }

    /// Part des mots cherchés présents dans le texte (début de mot, sans accents ni majuscules).
    static func coverage(of terms: [String], in text: String) -> Double {
        guard !terms.isEmpty else { return 0 }
        func fold(_ s: String) -> String { s.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil) }
        let words = Set(fold(text).components(separatedBy: CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "_")).inverted))
        let found = terms.filter { term in
            let t = fold(term)
            return words.contains { $0.hasPrefix(t) }
        }
        return Double(found.count) / Double(terms.count)
    }

    /// Les passages qui ont vraiment un rapport avec la question : au moins 60 % de ses mots (les deux pour
    /// une question de deux mots). La recherche, elle, ramène tout passage qui contient un seul mot : pour une
    /// question posée à l'IA depuis la barre, un passage hors sujet ne doit pas partir avec elle.
    func relevant(_ hits: [PassageHit], for question: String) -> [PassageHit] {
        let terms = Self.terms(of: DateFilter.parse(question).text)
        guard !terms.isEmpty else { return [] }
        return hits.filter { Self.coverage(of: terms, in: $0.fullTitle + "\n" + body(of: $0)) >= 0.6 }
    }

    /// Texte complet d'un passage (pour le copier).
    func body(of hit: PassageHit) -> String {
        if let own = hit.own { return own.text }
        var body = ""
        readQueue.sync { query(readDB, "SELECT body FROM passages WHERE rowid = ?", [String(hit.id)]) { body = Self.text($0, 0) } }
        return body
    }

    /// L'image à montrer avec ce passage : le fichier lui-même, ou l'image qu'affiche la note (dans ce passage,
    /// sinon dans le reste de sa section).
    func image(for hit: PassageHit) -> URL? {
        if hit.isImage { return URL(fileURLWithPath: hit.path) }
        guard hit.isNote else { return nil }
        let key = "\(hit.id)|\(hit.path)"
        lock.lock()
        if let known = noteImages[key] { lock.unlock(); return known }
        lock.unlock()
        var targets = NoteImages.references(in: body(of: hit))
        if targets.isEmpty {
            var section = ""
            readQueue.sync {
                query(readDB, "SELECT body FROM passages WHERE path = ? AND library = ? AND title = ?",
                      [hit.path, hit.libraryID.uuidString, hit.title]) { section += Self.text($0, 0) + "\n" }
            }
            targets = NoteImages.references(in: section)
        }
        let root = library(hit.libraryID).map { URL(fileURLWithPath: $0.path, isDirectory: true) }
        var found: URL?
        for target in targets where found == nil {
            found = NoteImages.resolve(target, note: URL(fileURLWithPath: hit.path), root: root) { name in
                var path: String?
                let like = "%/" + name.replacingOccurrences(of: "%", with: "").replacingOccurrences(of: "_", with: "\\_")
                self.readQueue.sync {
                    self.query(self.readDB, "SELECT path FROM files WHERE library = ? AND path LIKE ? ESCAPE '\\' LIMIT 1",
                               [hit.libraryID.uuidString, like]) { path = Self.text($0, 0) }
                }
                return path
            }
        }
        lock.lock(); noteImages[key] = found; lock.unlock()
        return found
    }

    /// Date de modification de chaque fichier indexé (clé : chemin).
    func modificationDates(_ paths: Set<String>) -> [String: Date] {
        guard !paths.isEmpty else { return [:] }
        var out: [String: Date] = [:]
        let marks = Array(repeating: "?", count: paths.count).joined(separator: ",")
        readQueue.sync {
            query(readDB, "SELECT path, mtime FROM files WHERE path IN (\(marks))", Array(paths)) { row in
                out[Self.text(row, 0)] = Date(timeIntervalSince1970: sqlite3_column_double(row, 1))
            }
        }
        return out
    }

    /// Garde les passages dont le fichier respecte le filtre de dates.
    func keep(_ hits: [PassageHit], _ filter: DateFilter) -> [PassageHit] {
        guard filter.from != nil || filter.to != nil else { return hits }
        let dates = modificationDates(Set(hits.map(\.path)))
        return hits.filter { dates[$0.path].map(filter.contains) ?? false }
    }

    /// Texte envoyé à l'IA : le passage, encadré de la fin du précédent et du début du suivant
    /// quand ils viennent du même fichier, pour qu'une explication coupée en deux reste entière.
    func answerText(of hit: PassageHit, neighbors: Bool) -> String {
        guard neighbors, hit.own == nil else { return body(of: hit) }
        var parts: [Int64: String] = [:]
        readQueue.sync {
            query(readDB, """
                SELECT rowid, body FROM passages WHERE rowid BETWEEN ? AND ?
                AND path = (SELECT path FROM passages WHERE rowid = ?) AND library = (SELECT library FROM passages WHERE rowid = ?)
                """, [String(hit.id - 1), String(hit.id + 1), String(hit.id), String(hit.id)]) { row in
                parts[sqlite3_column_int64(row, 0)] = Self.text(row, 1)
            }
        }
        return PassageText.join(before: parts[hit.id - 1], body: parts[hit.id] ?? "", after: parts[hit.id + 1])
    }

    func library(_ id: UUID) -> DocLibrary? { libraries.first { $0.id == id } }

    // MARK: SQLite

    /// Vrai si l'index venait d'une version sans contexte : il est vidé, à refaire.
    private func openDatabase() -> Bool {
        var outdated = false
        let url = Self.folder.appendingPathComponent("index.sqlite")
        guard sqlite3_open_v2(url.path, &db, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX, nil) == SQLITE_OK
        else { db = nil; return false }
        queue.sync {
            exec("PRAGMA journal_mode = WAL")
            exec("CREATE TABLE IF NOT EXISTS files(path TEXT, library TEXT, mtime REAL, passages INTEGER, PRIMARY KEY(path, library))")
            var columns: [String] = []
            query(db, "SELECT name FROM pragma_table_info('passages')", []) { columns.append(Self.text($0, 0)) }
            if !columns.isEmpty, !columns.contains("context") {
                outdated = true
                exec("DROP TABLE passages")
                exec("DELETE FROM files")
            }
            exec("""
            CREATE VIRTUAL TABLE IF NOT EXISTS passages USING fts5(
              title, body, library UNINDEXED, path UNINDEXED, page UNINDEXED, context,
              tokenize = 'unicode61 remove_diacritics 2')
            """)
        }
        if sqlite3_open_v2(url.path, &readDB, SQLITE_OPEN_READONLY | SQLITE_OPEN_FULLMUTEX, nil) != SQLITE_OK { readDB = nil }
        return outdated
    }

    private static let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    /// Écriture, sur la connexion de l'indexation.
    private func exec(_ sql: String, _ args: [String] = []) {
        query(db, sql, args) { _ in }
    }

    private func query(_ db: OpaquePointer?, _ sql: String, _ args: [String], _ row: (OpaquePointer) -> Void) {
        guard let db else { return }
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { return }
        defer { sqlite3_finalize(stmt) }
        for (i, arg) in args.enumerated() { sqlite3_bind_text(stmt, Int32(i + 1), arg, -1, Self.transient) }
        while sqlite3_step(stmt) == SQLITE_ROW { row(stmt) }
    }

    private static func text(_ row: OpaquePointer, _ column: Int32) -> String {
        sqlite3_column_text(row, column).map { String(cString: $0) } ?? ""
    }
}

// MARK: - Ouvrir une source

/// Ouvre un passage : un PDF dans une fenêtre de lecture, à la bonne page, les mots cherchés surlignés ;
/// les autres fichiers dans leur app habituelle.
extension LibraryStore {
    /// Tous les passages indexés (contexte, titre et texte), pour les vecteurs de la recherche par le sens.
    /// `bare` : sans le contexte, comme les textes vectorisés avant qu'il existe.
    func allPassages() -> [(id: Int64, library: UUID, path: String, text: String, bare: String)] {
        var out: [(id: Int64, library: UUID, path: String, text: String, bare: String)] = []
        readQueue.sync {
            query(readDB, "SELECT rowid, library, path, context, title, body FROM passages", []) { row in
                guard let library = UUID(uuidString: Self.text(row, 1)) else { return }
                let head = [Self.text(row, 3), Self.text(row, 4)].filter { !$0.isEmpty }.joined(separator: " › ")
                out.append((sqlite3_column_int64(row, 0), library, Self.text(row, 2), head + "\n" + Self.text(row, 5),
                            Self.text(row, 4) + "\n" + Self.text(row, 5)))
            }
        }
        return out
    }

    /// Fichiers indexés d'une bibliothèque.
    func indexedFiles(_ library: UUID) -> [String] {
        var out: [String] = []
        readQueue.sync {
            query(readDB, "SELECT path FROM files WHERE library = ?", [library.uuidString]) { out.append(Self.text($0, 0)) }
        }
        return out
    }

    /// Ce que l'index contient, pour la copie de l'iPhone : chaque fichier, l'empreinte de sa version et ses passages.
    func contents(_ library: UUID) -> [(path: String, stamp: String, passages: Int)] {
        var out: [(path: String, stamp: String, passages: Int)] = []
        readQueue.sync {
            query(readDB, "SELECT path, mtime, passages FROM files WHERE library = ?", [library.uuidString]) { row in
                out.append((Self.text(row, 0), Self.text(row, 1) + "/" + Self.text(row, 2), Int(sqlite3_column_int64(row, 2))))
            }
        }
        return out
    }

    /// Les passages de ces fichiers, dans l'ordre du document.
    func passages(in library: UUID, of paths: [String]) -> [(path: String, passage: Passage)] {
        guard !paths.isEmpty else { return [] }
        let marks = Array(repeating: "?", count: paths.count).joined(separator: ",")
        var out: [(path: String, passage: Passage)] = []
        readQueue.sync {
            query(readDB, "SELECT path, title, body, page, context FROM passages WHERE library = ? AND path IN (\(marks)) ORDER BY rowid",
                  [library.uuidString] + paths) { row in
                out.append((Self.text(row, 0), Passage(title: Self.text(row, 1), body: Self.text(row, 2),
                                                       page: Int(sqlite3_column_int64(row, 3)), context: Self.text(row, 4))))
            }
        }
        return out
    }

    /// Passages retrouvés par le sens seulement : leur début sert d'extrait.
    func hits(for ids: [Int64]) -> [PassageHit] {
        guard !ids.isEmpty else { return [] }
        var found: [Int64: PassageHit] = [:]
        let marks = Array(repeating: "?", count: ids.count).joined(separator: ",")
        readQueue.sync {
            query(readDB, "SELECT rowid, library, path, page, title, substr(body, 1, 220), context FROM passages WHERE rowid IN (\(marks))",
                  ids.map(String.init)) { row in
                guard let library = UUID(uuidString: Self.text(row, 1)) else { return }
                let id = sqlite3_column_int64(row, 0)
                found[id] = PassageHit(id: id, libraryID: library, path: Self.text(row, 2), page: Int(sqlite3_column_int64(row, 3)),
                                       title: Self.text(row, 4), snippet: Self.text(row, 5) + "…", context: Self.text(row, 6))
            }
        }
        return ids.compactMap { found[$0] }
    }
}

enum SourceOpener {
    static func open(_ hit: PassageHit, query: String) {
        let url = URL(fileURLWithPath: hit.path)
        // Un post-it et les tâches s'ouvrent dans l'app, pas dans un éditeur de texte.
        if hit.own != nil, url == NotesStorage.todoFile { TodoPanelController.shared.show(); return }
        if hit.own?.place == ProjectBrief.notePlace { PostItController.shared.reveal(url); return }
        guard hit.isPDF else { NSWorkspace.shared.open(url); return }
        DocumentViewer.shared.show(url: url, page: hit.page, terms: LibraryStore.terms(of: query))
    }
}

final class DocumentViewer: NSObject, NSWindowDelegate {
    static let shared = DocumentViewer()
    private var window: NSWindow?
    private let pdfView = PDFView()

    func show(url: URL, page: Int, terms: [String]) {
        if window == nil {
            let w = FrontPanel(contentRect: NSRect(x: 0, y: 0, width: 820, height: 940),
                               styleMask: [.titled, .closable, .resizable, .miniaturizable, .fullSizeContentView])
            w.appearance = NSAppearance(named: .darkAqua)
            w.titlebarAppearsTransparent = true
            w.isReleasedWhenClosed = false
            w.backgroundColor = NSColor(calibratedWhite: 0.08, alpha: 1)
            pdfView.autoScales = true
            pdfView.displayMode = .singlePageContinuous
            pdfView.backgroundColor = NSColor(calibratedWhite: 0.08, alpha: 1)
            w.contentView = pdfView
            w.setFrameAutosaveName("TouchPresentDocumentViewer")
            if !w.setFrameUsingName("TouchPresentDocumentViewer") { w.center() }
            w.delegate = self
            window = w
        }
        if pdfView.document?.documentURL != url { pdfView.document = PDFDocument(url: url) }
        guard let doc = pdfView.document else { NSWorkspace.shared.open(url); return }
        window?.title = "\(url.deletingPathExtension().lastPathComponent) · p. \(page)"
        let target = doc.page(at: max(0, min(doc.pageCount - 1, page - 1)))
        if let target { pdfView.go(to: target) }
        // Surligner les mots cherchés sur cette page.
        var marks: [PDFSelection] = []
        for term in terms where term.count > 2 {
            for sel in doc.findString(term, withOptions: [.caseInsensitive, .diacriticInsensitive])
            where sel.pages.first == target {
                sel.color = NSColor.systemYellow.withAlphaComponent(0.55)
                marks.append(sel)
            }
        }
        pdfView.highlightedSelections = marks.isEmpty ? nil : marks
        AppFront.show(window)
    }
}

// MARK: - Vue du lanceur

/// Résultats dans le lanceur : passage, fichier, page et extrait avec les mots trouvés.
struct LibraryBrowser: View {
    @ObservedObject var model: LauncherModel
    @ObservedObject var store = LibraryStore.shared

    var body: some View {
        if model.answering {
            ClaudeAnswerView(answer: model.answer) { model.openSource($0) }
        } else if store.libraries.isEmpty {
            emptyState
        } else if model.query.trimmingCharacters(in: .whitespaces).isEmpty {
            overview
        } else if model.hits.isEmpty {
            VStack(spacing: 8) {
                Text("Aucun passage ne correspond.").font(Nacre.display(15))
                Text("Essayez un autre mot, ou le terme exact (nom de fonction, de notion…).")
                    .font(.system(size: 12)).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        if ClaudeConfig.enabled { askRow }
                        ForEach(Array(model.hits.enumerated()), id: \.element.id) { index, hit in
                            PassageRow(hit: hit, selected: index == model.selection,
                                       library: store.library(hit.libraryID)?.name ?? "", image: store.image(for: hit))
                                .id(hit.id)
                                .contentShape(Rectangle())
                                .onTapGesture { model.selection = index; model.perform(.primary) }
                                .accessibilityElement(children: .combine)
                                .accessibilityAddTraits(index == model.selection ? [.isButton, .isSelected] : .isButton)
                                .accessibilityAction { model.selection = index; model.perform(.primary) }
                                .onHover { if $0 { model.selection = index } }
                        }
                    }
                    .nacreChoice(model.selection)
                    .padding(10)
                    // Place gardée en bas pour les documents liés : la liste ne bouge pas quand ils apparaissent.
                    .padding(.bottom, VectorStore.shared.hasVectors ? 48 : 0)
                }
                .onChange(of: model.selection) { value in
                    if model.hits.indices.contains(value) { proxy.scrollTo(model.hits[value].id) }
                }
            }
            .overlay(alignment: .bottom) {
                if !model.linked.isEmpty { linkedBand.transition(.opacity) }
            }
            .animation(.easeOut(duration: 0.12), value: model.linked)
        }
    }

    /// Documents liés au passage choisi : un clic ouvre l'autre document à la bonne page.
    private var linkedBand: some View {
        HStack(spacing: 8) {
            Label("Documents liés", systemImage: "arrow.triangle.branch")
                .font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary).fixedSize()
            ForEach(model.linked) { hit in
                Button { model.openLinked(hit) } label: {
                    Text(hit.shortPlace).font(.system(size: 11.5, weight: .medium)).lineLimit(1)
                        .padding(.horizontal, 10).frame(height: 26)
                        .background(Capsule().fill(Color.white.opacity(0.1)))
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .nacreHover(Capsule())
                .help(hit.fullTitle)
            }
            Spacer(minLength: 0)
        }
        .padding(.leading, 14).padding(.trailing, 6).frame(height: 38)
        .background(Capsule().fill(Color(white: 0.13)))
        .overlay(Capsule().strokeBorder(Color.white.opacity(0.12)))
        .padding(.horizontal, 12).padding(.bottom, 10)
    }

    /// Proposition discrète, au-dessus des passages : faire rédiger la réponse par Claude.
    private var askRow: some View {
        Button { model.askClaude() } label: {
            HStack(spacing: 10) {
                Image(systemName: "sparkles").font(.system(size: 12, weight: .semibold)).foregroundStyle(.white)
                    .frame(width: 30, height: 30).background(Circle().fill(Color.orange.opacity(0.5)))
                VStack(alignment: .leading, spacing: 1) {
                    (ClaudeConfig.provider == .local ? Text("Demander au modèle local (\(LocalServer.chatModel))")
                         : Text("Demander à \(ClaudeConfig.providerTitle)"))
                        .font(.system(size: 13, weight: .semibold))
                    Text("Une réponse rédigée à partir de ces passages, avec ses sources")
                        .font(.system(size: 11)).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                KeyCap(text: "⇥")
            }
            .padding(.horizontal, 10).padding(.vertical, 7)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .nacreHover(RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            Image(systemName: "books.vertical.fill").font(.system(size: 22, weight: .semibold)).foregroundStyle(.white)
                .frame(width: 52, height: 52).background(Circle().fill(Color.green.opacity(0.5).gradient))
            Text("Aucune bibliothèque pour l'instant").font(Nacre.display(17))
            Text("Ajoutez un dossier de cours, de documentation ou de notes : vous pourrez y chercher d'ici. Tout reste sur ce Mac.")
                .font(.system(size: 12.5)).foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 420)
            Button {
                model.close()
                SettingsWindowController.shared.show(.libraries)
            } label: {
                Text("Ajouter un dossier…").font(.system(size: 13, weight: .semibold))
                    .padding(.horizontal, 16).frame(height: 34).background(Capsule().fill(brandColor))
            }
            .buttonStyle(.plain)
            .nacreHover(Capsule(), fill: false)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var overview: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("BIBLIOTHÈQUES").font(.system(size: 10.5, weight: .semibold)).tracking(0.6).foregroundStyle(.secondary)
                .padding(.leading, 6)
            ForEach(store.libraries) { lib in
                HStack(spacing: 12) {
                    Image(systemName: "books.vertical.fill").font(.system(size: 13, weight: .semibold)).foregroundStyle(.white)
                        .frame(width: 30, height: 30).background(Circle().fill(Color.green.opacity(lib.enabled ? 0.5 : 0.2)))
                    VStack(alignment: .leading, spacing: 1) {
                        Text(lib.name).font(.system(size: 13.5, weight: .semibold))
                        Text(LibraryStatus.text(lib, store.progress[lib.id])).font(.system(size: 11.5)).foregroundStyle(.secondary)
                    }
                    Spacer()
                    WordTag(text: lib.keyword)
                }
                .padding(.horizontal, 8).padding(.vertical, 4)
                .opacity(lib.enabled ? 1 : 0.5)
            }
            Text("Tapez votre question : les passages les plus proches s'affichent, ↩ ouvre la source à la bonne page.")
                .font(.system(size: 12)).foregroundStyle(.secondary).padding(.top, 6).padding(.leading, 6)
            Spacer(minLength: 0)
        }
        .padding(18)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

enum LibraryStatus {
    static func text(_ lib: DocLibrary, _ progress: (done: Int, total: Int)?) -> String {
        if let progress {
            return progress.total == 0 ? String(localized: "Recherche des fichiers…")
                : String(localized: "Indexation… \(progress.done) / \(progress.total) fichiers")
        }
        guard lib.indexedAt != nil else { return String(localized: "Pas encore indexée") }
        let files = lib.fileCount > 1 ? String(localized: "\(lib.fileCount) fichiers") : String(localized: "\(lib.fileCount) fichier")
        return String(localized: "\(files) · \(lib.passageCount) passages") + (lib.enabled ? "" : String(localized: " · en pause"))
    }
}

private struct PassageRow: View {
    let hit: PassageHit
    let selected: Bool
    let library: String
    /// Image du passage (le fichier lui-même, ou celle qu'affiche la note).
    var image: URL?

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: hit.isImage ? "photo.fill" : hit.isPDF ? "doc.richtext.fill" : "doc.text.fill")
                .font(.system(size: 13, weight: .semibold)).foregroundStyle(.white)
                .frame(width: 30, height: 30)
                .background(Circle().fill((hit.isImage ? Color.purple : hit.isPDF ? Color.red : Color.blue).opacity(0.45)))
            VStack(alignment: .leading, spacing: 3) {
                Text(hit.title).font(.system(size: 13.5, weight: .semibold)).lineLimit(1)
                Text(snippet).font(.system(size: 12)).foregroundStyle(Color.white.opacity(0.72)).lineLimit(2)
                Text([hit.context.isEmpty ? hit.fileName : hit.context, hit.page > 0 ? "p. \(hit.page)" : nil, library].compactMap { $0 }.joined(separator: " · "))
                    .font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle).help(hit.fileName)
            }
            Spacer(minLength: 0)
            if let image {
                AsyncThumbnail(url: image, side: 320)
                    .frame(width: 112, height: 70)
                    .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(Color.white.opacity(0.12)))
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 9)
        .nacreSelection(selected, radius: 18)
    }

    /// Extrait sur une ligne, mots trouvés en cyan.
    private var snippet: AttributedString {
        var result = AttributedString()
        let flat = hit.snippet.replacingOccurrences(of: "\n", with: " ")
        var bold = false
        var buffer = ""
        func flush() {
            var part = AttributedString(buffer)
            if bold { part.foregroundColor = Nacre.cyan; part.font = .system(size: 12, weight: .semibold) }
            result += part
            buffer = ""
        }
        for ch in flat {
            if ch == "\u{2}" { flush(); bold = true } else if ch == "\u{3}" { flush(); bold = false } else { buffer.append(ch) }
        }
        flush()
        return result
    }
}

// MARK: - Filtre par date

/// « depuis:2025 », « depuis:2025-03 », « avant:2024 » dans la recherche : seuls les fichiers modifiés
/// dans l'intervalle comptent (date de modification du fichier, pas celle écrite dans le texte).
struct DateFilter: Equatable {
    var text: String
    var from: Date?
    var to: Date?

    func contains(_ date: Date) -> Bool {
        (from.map { date >= $0 } ?? true) && (to.map { date < $0 } ?? true)
    }

    var label: String? {
        let f = DateFormatter()
        f.locale = Locale(identifier: AppLanguage.isEnglish ? "en_US" : "fr_FR")
        f.dateFormat = "MMMM yyyy"
        switch (from, to) {
        case let (a?, b?): return String(localized: "de \(f.string(from: a)) à \(f.string(from: b.addingTimeInterval(-1)))")
        case let (a?, nil): return String(localized: "depuis \(f.string(from: a))")
        case let (nil, b?): return String(localized: "avant \(f.string(from: b))")
        default: return nil
        }
    }

    static func parse(_ query: String) -> DateFilter {
        var filter = DateFilter(text: query)
        guard let regex = try? NSRegularExpression(pattern: #"(?i)\b(depuis|après|apres|avant)\s*:\s*(\d{4})(?:-(\d{1,2}))?\b"#) else { return filter }
        let ns = query as NSString
        let calendar = Calendar(identifier: .gregorian)
        for m in regex.matches(in: query, range: NSRange(location: 0, length: ns.length)) {
            let word = ns.substring(with: m.range(at: 1)).lowercased()
            let year = Int(ns.substring(with: m.range(at: 2))) ?? 0
            let month = m.range(at: 3).location != NSNotFound ? Int(ns.substring(with: m.range(at: 3))) : nil
            guard (1970...2100).contains(year), (month ?? 1) >= 1, (month ?? 1) <= 12,
                  let date = calendar.date(from: DateComponents(year: year, month: month ?? 1, day: 1)) else { continue }
            if word == "avant" { filter.to = date } else { filter.from = date }
        }
        filter.text = regex.stringByReplacingMatches(in: query, range: NSRange(location: 0, length: ns.length), withTemplate: "")
            .replacingOccurrences(of: "\\s{2,}", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
        return filter
    }
}
