import AppKit
import PDFKit
import SQLite3
import SwiftUI

/// Bibliothèques : des dossiers que l'utilisateur ajoute lui-même (cours, documentation, notes),
/// indexés sur ce Mac pour les retrouver depuis le lanceur (« ? » ou le mot-clé de la bibliothèque).
/// Les fichiers restent où ils sont : seul un index (texte découpé en passages) est gardé,
/// dans le dossier de données de Touch Present. Rien n'est importé sans action de l'utilisateur.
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
    ]
    static let defaultTypes = ["pdf", "md", "txt", "html"]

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

    var fileName: String { (path as NSString).lastPathComponent }
    var isPDF: Bool { path.lowercased().hasSuffix(".pdf") }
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
    private let lock = NSLock()
    private var cancelledIDs: Set<UUID> = []

    private func cancel(_ id: UUID, _ on: Bool) {
        lock.lock(); defer { lock.unlock() }
        if on { cancelledIDs.insert(id) } else { cancelledIDs.remove(id) }
    }

    private func isCancelled(_ id: UUID) -> Bool {
        lock.lock(); defer { lock.unlock() }
        return cancelledIDs.contains(id)
    }

    static var folder: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("Touch Present/Bibliothèques", isDirectory: true)
    }
    private var listURL: URL { Self.folder.appendingPathComponent("bibliotheques.json") }

    init() {
        try? FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
        if let data = try? Data(contentsOf: listURL),
           let saved = try? JSONDecoder().decode([DocLibrary].self, from: data) {
            libraries = saved
        }
        openDatabase()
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

    func setKeyword(_ id: UUID, _ keyword: String) {
        let key = DocLibrary.keyword(from: keyword)
        guard !key.isEmpty, !libraries.contains(where: { $0.keyword == key && $0.id != id }) else { return }
        update(id) { $0.keyword = key }
    }

    /// Au lancement de l'app : remet à jour les bibliothèques déjà ajoutées (seuls les fichiers modifiés sont relus).
    func refreshAll() {
        libraries.filter(\.enabled).forEach { index($0.id) }
    }

    private func save() {
        if let data = try? JSONEncoder().encode(libraries) { try? data.write(to: listURL, options: .atomic) }
        NotificationCenter.default.post(name: .librariesChanged, object: nil)
    }

    // MARK: Indexation

    func index(_ id: UUID) {
        guard let library = libraries.first(where: { $0.id == id }), !pending.contains(id) else { return }
        pending.append(id)
        cancel(id, false)
        progress[id] = (0, 0)
        queue.async { [weak self] in self?.runIndex(library) }
    }

    private func runIndex(_ library: DocLibrary) {
        let files = Self.files(in: library)
        let key = library.id.uuidString
        var known: [String: Double] = [:]
        query(db, "SELECT path, mtime FROM files WHERE library = ?", [key]) { row in
            known[Self.text(row, 0)] = sqlite3_column_double(row, 1)
        }
        // Fichiers disparus ou décochés : retirés de l'index.
        let present = Set(files.map(\.path))
        for gone in known.keys where !present.contains(gone) {
            exec("DELETE FROM passages WHERE path = ? AND library = ?", [gone, key])
            exec("DELETE FROM files WHERE path = ? AND library = ?", [gone, key])
        }
        for (i, file) in files.enumerated() {
            if isCancelled(library.id) { break }
            let mtime = (try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate)?
                .timeIntervalSince1970 ?? 0
            if known[file.path] != mtime {
                let passages = Self.passages(of: file)
                exec("BEGIN")
                exec("DELETE FROM passages WHERE path = ? AND library = ?", [file.path, key])
                for p in passages {
                    exec("INSERT INTO passages(title, body, library, path, page) VALUES (?, ?, ?, ?, ?)",
                         [p.title, p.body, key, file.path, String(p.page)])
                }
                exec("INSERT OR REPLACE INTO files(path, library, mtime, passages) VALUES (?, ?, ?, ?)",
                     [file.path, key, String(mtime), String(passages.count)])
                exec("COMMIT")
            }
            if i % 2 == 0 || i == files.count - 1 {
                DispatchQueue.main.async { self.progress[library.id] = (i + 1, files.count) }
            }
        }
        var count = 0
        query(db, "SELECT count(*) FROM passages WHERE library = ?", [key]) { count = Int(sqlite3_column_int64($0, 0)) }
        DispatchQueue.main.async {
            self.pending.removeAll { $0 == library.id }
            self.progress[library.id] = nil
            guard !self.isCancelled(library.id) else { return }
            self.update(library.id) {
                $0.fileCount = files.count
                $0.passageCount = count
                $0.indexedAt = Date()
            }
        }
    }

    /// Fichiers du dossier aux types choisis (dossiers cachés, paquets, node_modules, .git et build ignorés).
    static func files(in library: DocLibrary) -> [URL] {
        let root = URL(fileURLWithPath: library.path, isDirectory: true)
        let exts = library.extensions
        let skip: Set<String> = ["node_modules", ".git", "build", "dist", ".build", "DerivedData", "Pods", ".next", "vendor"]
        guard let walker = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.isDirectoryKey, .fileSizeKey],
                                                          options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { return [] }
        var found: [URL] = []
        for case let url as URL in walker {
            if skip.contains(url.lastPathComponent) { walker.skipDescendants(); continue }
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

    struct Passage { let title: String; let body: String; let page: Int }

    static func passages(of url: URL) -> [Passage] {
        let ext = url.pathExtension.lowercased()
        let name = url.deletingPathExtension().lastPathComponent
        if ext == "pdf" {
            guard let doc = PDFDocument(url: url) else { return [] }
            var result: [Passage] = []
            for i in 0..<doc.pageCount {
                guard let raw = doc.page(at: i)?.string else { continue }
                let lines = raw.components(separatedBy: .newlines).map(clean)
                let title = lines.first(where: isTitle) ?? name
                for body in chunks(lines) { result.append(Passage(title: title, body: body, page: i + 1)) }
            }
            return result
        }
        guard var text = (try? String(contentsOf: url, encoding: .utf8)) ?? (try? String(contentsOf: url, encoding: .isoLatin1))
        else { return [] }
        if ext == "html" || ext == "htm" { text = stripHTML(text) }
        if ["md", "markdown", "mdx"].contains(ext) {
            // Une section par titre Markdown.
            var result: [Passage] = []
            var title = name
            var section: [String] = []
            func flush() { for body in chunks(section) { result.append(Passage(title: title, body: body, page: 0)) } }
            for line in text.components(separatedBy: .newlines) {
                if line.hasPrefix("#") {
                    flush()
                    section = [line]
                    title = line.trimmingCharacters(in: CharacterSet(charactersIn: "# "))
                } else {
                    section.append(line)
                }
            }
            flush()
            return result
        }
        return chunks(text.components(separatedBy: .newlines)).map { Passage(title: name, body: $0, page: 0) }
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
        let folded = query.lowercased()
        let words = folded.components(separatedBy: CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "_")).inverted)
        var seen = Set<String>()
        return words.filter { w in
            !w.isEmpty && !stopwords.contains(w) && (w.count > 1 || w.allSatisfy(\.isNumber)) && seen.insert(w).inserted
        }
    }

    /// Les meilleurs passages pour la requête (bm25, le titre compte quatre fois plus), un seul par page :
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
        SELECT rowid, library, path, page, title, snippet(passages, 1, char(2), char(3), '…', 24)
        FROM passages WHERE passages MATCH ? AND library IN (\(placeholders))\(dated)
        ORDER BY bm25(passages, 4.0, 1.0) LIMIT \(limit * 3)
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
                                           title: Self.text(row, 4), snippet: Self.text(row, 5)))
                }
            }
        }
        return hits
    }

    /// Texte complet d'un passage (pour le copier).
    func body(of hit: PassageHit) -> String {
        var body = ""
        readQueue.sync { query(readDB, "SELECT body FROM passages WHERE rowid = ?", [String(hit.id)]) { body = Self.text($0, 0) } }
        return body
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
        guard neighbors else { return body(of: hit) }
        var parts: [Int64: String] = [:]
        readQueue.sync {
            query(readDB, """
                SELECT rowid, body FROM passages WHERE rowid BETWEEN ? AND ?
                AND path = (SELECT path FROM passages WHERE rowid = ?) AND library = (SELECT library FROM passages WHERE rowid = ?)
                """, [String(hit.id - 1), String(hit.id + 1), String(hit.id), String(hit.id)]) { row in
                parts[sqlite3_column_int64(row, 0)] = Self.text(row, 1)
            }
        }
        return Self.joinNeighbors(before: parts[hit.id - 1], body: parts[hit.id] ?? "", after: parts[hit.id + 1])
    }

    /// Garde environ 400 caractères de chaque voisin, coupés à une ligne ou à un mot.
    static func joinNeighbors(before: String?, body: String, after: String?, keep: Int = 400) -> String {
        var out = body
        if let before, !before.isEmpty {
            var tail = String(before.suffix(keep))
            if before.count > keep, let cut = tail.firstIndex(where: { $0 == "\n" || $0 == " " }) { tail = "…" + tail[tail.index(after: cut)...] }
            out = tail + "\n\n" + out
        }
        if let after, !after.isEmpty {
            var head = String(after.prefix(keep))
            if after.count > keep, let cut = head.lastIndex(where: { $0 == "\n" || $0 == " " }) { head = head[..<cut] + "…" }
            out += "\n\n" + head
        }
        return out
    }

    func library(_ id: UUID) -> DocLibrary? { libraries.first { $0.id == id } }

    // MARK: SQLite

    private func openDatabase() {
        let url = Self.folder.appendingPathComponent("index.sqlite")
        guard sqlite3_open_v2(url.path, &db, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX, nil) == SQLITE_OK
        else { db = nil; return }
        queue.sync {
            exec("PRAGMA journal_mode = WAL")
            exec("CREATE TABLE IF NOT EXISTS files(path TEXT, library TEXT, mtime REAL, passages INTEGER, PRIMARY KEY(path, library))")
            exec("""
            CREATE VIRTUAL TABLE IF NOT EXISTS passages USING fts5(
              title, body, library UNINDEXED, path UNINDEXED, page UNINDEXED,
              tokenize = 'unicode61 remove_diacritics 2')
            """)
        }
        if sqlite3_open_v2(url.path, &readDB, SQLITE_OPEN_READONLY | SQLITE_OPEN_FULLMUTEX, nil) != SQLITE_OK { readDB = nil }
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
    /// Tous les passages indexés (titre et texte), pour les vecteurs de la recherche par le sens.
    func allPassages() -> [(id: Int64, library: UUID, text: String)] {
        var out: [(id: Int64, library: UUID, text: String)] = []
        readQueue.sync {
            query(readDB, "SELECT rowid, library, title, body FROM passages", []) { row in
                guard let library = UUID(uuidString: Self.text(row, 1)) else { return }
                out.append((sqlite3_column_int64(row, 0), library, Self.text(row, 2) + "\n" + Self.text(row, 3)))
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
            query(readDB, "SELECT rowid, library, path, page, title, substr(body, 1, 220) FROM passages WHERE rowid IN (\(marks))",
                  ids.map(String.init)) { row in
                guard let library = UUID(uuidString: Self.text(row, 1)) else { return }
                let id = sqlite3_column_int64(row, 0)
                found[id] = PassageHit(id: id, libraryID: library, path: Self.text(row, 2), page: Int(sqlite3_column_int64(row, 3)),
                                       title: Self.text(row, 4), snippet: Self.text(row, 5) + "…")
            }
        }
        return ids.compactMap { found[$0] }
    }
}

enum SourceOpener {
    static func open(_ hit: PassageHit, query: String) {
        let url = URL(fileURLWithPath: hit.path)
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
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 820, height: 940),
                             styleMask: [.titled, .closable, .resizable, .miniaturizable, .fullSizeContentView],
                             backing: .buffered, defer: false)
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
                                       library: store.library(hit.libraryID)?.name ?? "")
                                .id(hit.id)
                                .contentShape(Rectangle())
                                .onTapGesture { model.selection = index; model.perform(.primary) }
                                .onHover { if $0 { model.selection = index } }
                        }
                    }
                    .padding(10)
                }
                .onChange(of: model.selection) { value in
                    if model.hits.indices.contains(value) { proxy.scrollTo(model.hits[value].id) }
                }
            }
        }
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
                    KeyCap(text: lib.keyword)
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

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: hit.isPDF ? "doc.richtext.fill" : "doc.text.fill")
                .font(.system(size: 13, weight: .semibold)).foregroundStyle(.white)
                .frame(width: 30, height: 30)
                .background(Circle().fill((hit.isPDF ? Color.red : Color.blue).opacity(0.45)))
            VStack(alignment: .leading, spacing: 3) {
                Text(hit.title).font(.system(size: 13.5, weight: .semibold)).lineLimit(1)
                Text(snippet).font(.system(size: 12)).foregroundStyle(Color.white.opacity(0.72)).lineLimit(2)
                Text([hit.fileName, hit.page > 0 ? "p. \(hit.page)" : nil, library].compactMap { $0 }.joined(separator: " · "))
                    .font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10).padding(.vertical, 9)
        .nacreSelection(selected, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .nacreHover(RoundedRectangle(cornerRadius: 18, style: .continuous), fill: !selected)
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
