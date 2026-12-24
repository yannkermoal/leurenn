import Accelerate
import Foundation
import SQLite3

/// Un passage retrouvé dans la copie de l'iPhone.
struct ShelfHit: Equatable, Identifiable, Sendable {
    var id: Int64
    var library: UUID
    var path: String
    /// 0 : pas de page.
    var page: Int
    var title: String
    var context: String
    var body: String

    var file: VaultFile { VaultFile(library: library, path: path, page: page > 0 ? page : nil) }
    /// « Contrats clients, p. 3 »
    var place: String { file.name + (page > 0 ? ", p. \(page)" : "") }
    /// Ce que lit l'IA : d'où vient le passage, puis son titre.
    var fullTitle: String { [context, title].filter { !$0.isEmpty }.joined(separator: " › ") + " (\(file.fileName)\(page > 0 ? ", p. \(page)" : ""))" }

    func source(_ number: Int) -> VaultAnswer.Source {
        VaultAnswer.Source(id: number, title: title, place: place, text: String(body.prefix(1500)), file: file)
    }
}

/// Les bibliothèques du Mac, copiées dans l'iPhone : le texte de chaque document découpé en passages, cherché par les
/// mots (SQLite) et par le sens (un vecteur par passage). Tout se passe sur l'appareil.
actor ShelfIndex {
    struct Held: Equatable, Sendable {
        var library: VaultLibrary
        var documents: Int
        var passages: Int
    }

    private var db: OpaquePointer?
    private let file: URL
    private let meaning: (any Meaning)?
    /// Les vecteurs en mémoire, rangés bout à bout ; nil : à relire.
    private var matrix: Matrix?

    private struct Matrix {
        var ids: [Int64] = []
        var values: [Float] = []
        var mean: [Float] = []
        var width = 0
    }

    init(file: URL, meaning: (any Meaning)?) {
        self.file = file
        self.meaning = meaning
        db = Self.open(file)
    }

    private static func open(_ file: URL) -> OpaquePointer? {
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        var db: OpaquePointer?, flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX
        #if os(iOS)
        // Chiffré par iOS tant que l'iPhone n'a pas été déverrouillé une fois ; ensuite lisible par Siri et la montre.
        flags |= SQLITE_OPEN_FILEPROTECTION_COMPLETEUNTILFIRSTUSERAUTHENTICATION
        #endif
        guard sqlite3_open_v2(file.path, &db, flags, nil) == SQLITE_OK else { sqlite3_close(db); return nil }
        for sql in ["PRAGMA journal_mode = WAL",
                    "CREATE TABLE IF NOT EXISTS libraries(id TEXT PRIMARY KEY, name TEXT)",
                    "CREATE TABLE IF NOT EXISTS documents(library TEXT, path TEXT, stamp TEXT, PRIMARY KEY(library, path))",
                    "CREATE TABLE IF NOT EXISTS vectors(passage INTEGER PRIMARY KEY, model TEXT, vector BLOB)",
                    """
                    CREATE VIRTUAL TABLE IF NOT EXISTS passages USING fts5(title, body, context, library UNINDEXED, path UNINDEXED,
                      page UNINDEXED, tokenize = 'unicode61 remove_diacritics 2')
                    """] { sqlite3_exec(db, sql, nil, nil, nil) }
        // Une copie du Mac : elle n'a pas à remplir la sauvegarde iCloud.
        var file = file, values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? file.setResourceValues(values)
        return db
    }

    // MARK: Tenir la copie à jour

    func held() -> [Held] {
        var list: [Held] = []
        query("""
            SELECT l.id, l.name, (SELECT count(*) FROM documents d WHERE d.library = l.id), (SELECT count(*) FROM passages p WHERE p.library = l.id)
            FROM libraries l ORDER BY l.name COLLATE NOCASE
            """) { row in
            guard let id = UUID(uuidString: Self.text(row, 0)) else { return }
            list.append(Held(library: VaultLibrary(id: id, name: Self.text(row, 1)), documents: Int(sqlite3_column_int64(row, 2)),
                             passages: Int(sqlite3_column_int64(row, 3))))
        }
        return list
    }

    /// Ce qui manque ou a changé, par bibliothèque. Ce que le Mac n'a plus est retiré tout de suite.
    func missing(from catalog: ShelfCatalog) -> [(library: UUID, documents: [ShelfCatalog.Document])] {
        let kept = Set(catalog.libraries.map(\.id.uuidString))
        var gone: [String] = []
        query("SELECT id FROM libraries") { if !kept.contains(Self.text($0, 0)) { gone.append(Self.text($0, 0)) } }
        transaction {
            for library in gone {
                drop("library = ?", [library])
                run("DELETE FROM documents WHERE library = ?", [library])
                run("DELETE FROM libraries WHERE id = ?", [library])
            }
        }
        return catalog.libraries.map { library in
            let id = library.id.uuidString
            var known: [String: String] = [:]
            query("SELECT path, stamp FROM documents WHERE library = ?", [id]) { known[Self.text($0, 0)] = Self.text($0, 1) }
            let present = Set(library.documents.map(\.path))
            transaction {
                run("INSERT OR REPLACE INTO libraries(id, name) VALUES (?, ?)", [id, library.name])
                for path in known.keys where !present.contains(path) {
                    drop("library = ? AND path = ?", [id, path])
                    run("DELETE FROM documents WHERE library = ? AND path = ?", [id, path])
                }
            }
            return (library.id, library.documents.filter { known[$0.path] != $0.stamp })
        }
    }

    /// Remplace ces documents par leur nouvelle version, d'un seul coup : une coupure laisse l'ancienne entière.
    func replace(_ documents: [ShelfCatalog.Document], in library: UUID, with passages: [ShelfPassage]) {
        let id = library.uuidString, wanted = Set(documents.map(\.path))
        transaction {
            for document in documents {
                drop("library = ? AND path = ?", [id, document.path])
                run("INSERT OR REPLACE INTO documents(library, path, stamp) VALUES (?, ?, ?)", [id, document.path, document.stamp])
            }
            for passage in passages where wanted.contains(passage.path) {
                run("INSERT INTO passages(title, body, context, library, path, page) VALUES (?, ?, ?, ?, ?, ?)",
                    [passage.title, passage.body, passage.context, id, passage.path, String(passage.page)])
            }
        }
    }

    private func drop(_ condition: String, _ values: [String]) {
        run("DELETE FROM vectors WHERE passage IN (SELECT rowid FROM passages WHERE \(condition))", values)
        run("DELETE FROM passages WHERE \(condition)", values)
        matrix = nil
    }

    func forget() {
        sqlite3_close(db)
        db = nil
        matrix = nil
        for end in ["", "-wal", "-shm"] { try? FileManager.default.removeItem(atPath: file.path + end) }
        db = Self.open(file)
    }

    var size: Int64 {
        ["", "-wal"].reduce(0) { $0 + ((try? FileManager.default.attributesOfItem(atPath: file.path + $1))?[.size] as? Int64 ?? 0) }
    }

    // MARK: Le sens des passages

    /// Calcule le vecteur de quelques passages qui n'en ont pas encore. Rend ce qu'il reste à faire.
    func learn(_ count: Int = 24) async -> Int {
        guard let meaning, await meaning.isReady else { return 0 }
        let model = meaning.model
        var todo: [(id: Int64, text: String)] = []
        query("""
            SELECT rowid, title, body FROM passages WHERE rowid NOT IN (SELECT passage FROM vectors WHERE model = ?) LIMIT \(count)
            """, [model]) { row in todo.append((sqlite3_column_int64(row, 0), Self.text(row, 1) + " " + Self.text(row, 2).prefix(900))) }
        guard !todo.isEmpty else { return 0 }
        var learned: [(Int64, [Float])] = []
        for (id, text) in todo { learned.append((id, await meaning.vector(of: text) ?? [])) }
        transaction {
            for (id, vector) in learned { store(vector, for: id, model: model) }
        }
        matrix = nil
        var left = 0
        query("SELECT count(*) FROM passages WHERE rowid NOT IN (SELECT passage FROM vectors WHERE model = ?)", [model]) { left = Int(sqlite3_column_int64($0, 0)) }
        return left
    }

    private func store(_ vector: [Float], for passage: Int64, model: String) {
        var statement: OpaquePointer?
        // Entre-temps, le passage a pu être remplacé : son vecteur ne servirait à rien.
        guard sqlite3_prepare_v2(db, "INSERT OR REPLACE INTO vectors(passage, model, vector) SELECT ?1, ?2, ?3 WHERE EXISTS (SELECT 1 FROM passages WHERE rowid = ?1)",
                                 -1, &statement, nil) == SQLITE_OK else { return }
        defer { sqlite3_finalize(statement) }
        sqlite3_bind_int64(statement, 1, passage)
        sqlite3_bind_text(statement, 2, model, -1, Self.transient)
        _ = vector.withUnsafeBytes { sqlite3_bind_blob(statement, 3, $0.baseAddress, Int32($0.count), Self.transient) }
        sqlite3_step(statement)
    }

    private func loadMatrix(_ model: String) -> Matrix {
        if let matrix { return matrix }
        var fresh = Matrix()
        query("SELECT passage, vector FROM vectors WHERE model = ? ORDER BY passage", [model]) { row in
            let count = Int(sqlite3_column_bytes(row, 1)) / MemoryLayout<Float>.size
            guard count > 0, fresh.width == 0 || count == fresh.width, let raw = sqlite3_column_blob(row, 1) else { return }
            fresh.width = count
            fresh.ids.append(sqlite3_column_int64(row, 0))
            fresh.values.append(contentsOf: UnsafeRawBufferPointer(start: raw, count: count * MemoryLayout<Float>.size).bindMemory(to: Float.self))
        }
        // Les textes d'une même langue se ressemblent tous un peu : leur part commune est retirée, reste ce qui les distingue.
        let count = fresh.ids.count, width = fresh.width
        fresh.mean = [Float](repeating: 0, count: width)
        if count >= 30 {
            for column in 0..<width { fresh.values.withUnsafeBufferPointer { vDSP_meanv($0.baseAddress! + column, width, &fresh.mean[column], vDSP_Length(count)) } }
        }
        for row in 0..<count {
            let place = row * width
            fresh.values.replaceSubrange(place..<place + width, with: Self.unit(Array(fresh.values[place..<place + width]), without: fresh.mean))
        }
        matrix = fresh
        return fresh
    }

    private static func unit(_ vector: [Float], without mean: [Float]) -> [Float] {
        let rest = vDSP.subtract(vector, mean), length = sqrt(vDSP.sumOfSquares(rest))
        return length > 0 ? vDSP.divide(rest, length) : rest
    }

    private func nearest(_ text: String, limit: Int) async -> [Int64] {
        guard let meaning, await meaning.isReady, let raw = await meaning.vector(of: text) else { return [] }
        let matrix = loadMatrix(meaning.model)
        guard matrix.width == raw.count, !matrix.ids.isEmpty else { return [] }
        let wanted = Self.unit(raw, without: matrix.mean)
        var scores = [Float](repeating: 0, count: matrix.ids.count)
        vDSP_mmul(matrix.values, 1, wanted, 1, &scores, 1, vDSP_Length(matrix.ids.count), 1, vDSP_Length(matrix.width))
        return scores.indices.sorted { scores[$0] > scores[$1] }.prefix(limit).map { matrix.ids[$0] }
    }

    /// Le sens d'une question, pour retrouver celles qui lui ressemblent.
    func sense(of text: String) async -> TextSense? {
        guard let meaning, await meaning.isReady, let vector = await meaning.vector(of: text) else { return nil }
        return TextSense(model: meaning.model, vector: vector)
    }

    // MARK: Chercher

    /// Les mots d'une demande qui valent la peine d'être cherchés.
    static func terms(_ text: String) -> [String] {
        var seen = Set<String>()
        return SpeechText.words(text).filter {
            ($0.count > 2 || $0.allSatisfy(\.isNumber) || text.contains($0.uppercased())) && !SpeechText.stopWords.contains($0)
                && !SpeechText.questionWords.contains($0) && seen.insert($0).inserted
        }
    }

    /// Par les mots : d'abord les passages qui les ont tous, puis ceux qui en ont une partie.
    func byWords(_ text: String, in library: UUID?, limit: Int) -> [ShelfHit] {
        let terms = Self.terms(text).map { "\"\($0)\"*" }
        guard !terms.isEmpty else { return [] }
        let matches = terms.count > 1 ? [terms.joined(separator: " "), terms.joined(separator: " OR ")] : terms
        var hits: [ShelfHit] = [], seen = Set<Int64>()
        for match in matches where hits.count < limit {
            query("SELECT rowid, library, path, page, title, context, body FROM passages WHERE passages MATCH ?\(library == nil ? "" : " AND library = ?") "
                  + "ORDER BY bm25(passages, 4.0, 1.0, 1.5) LIMIT \(limit)", [match] + (library.map { [$0.uuidString] } ?? [])) { row in
                if hits.count < limit, let hit = Self.hit(row), seen.insert(hit.id).inserted { hits.append(hit) }
            }
        }
        return hits
    }

    /// Les passages les plus utiles pour répondre : par les mots et par le sens. Le meilleur en tête.
    func search(_ text: String, in library: UUID? = nil, limit: Int) async -> [ShelfHit] {
        let words = byWords(text, in: library, limit: 24)
        let known = Dictionary(words.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var hits = known, score: [Int64: Double] = [:]
        for (rank, hit) in words.enumerated() { score[hit.id, default: 0] += 1 / Double(61 + rank) }
        var rank = 0
        for id in await nearest(text, limit: library == nil ? 24 : 120) where rank < 24 {
            guard let hit = known[id] ?? self.hit(id), library == nil || hit.library == library else { continue }
            hits[id] = hit
            score[id, default: 0] += 1 / Double(61 + rank)
            rank += 1
        }
        return score.sorted { ($0.value, $1.key) > ($1.value, $0.key) }.prefix(limit).compactMap { hits[$0.key] }
    }

    /// Le passage, encadré de la fin du précédent et du début du suivant.
    func widened(_ hit: ShelfHit) -> String {
        PassageText.join(before: neighbor(of: hit, -1), body: hit.body, after: neighbor(of: hit, 1))
    }

    private func neighbor(of hit: ShelfHit, _ step: Int64) -> String? {
        self.hit(hit.id + step).flatMap { $0.path == hit.path && $0.library == hit.library ? $0.body : nil }
    }

    private func hit(_ id: Int64) -> ShelfHit? {
        var found: ShelfHit?
        query("SELECT rowid, library, path, page, title, context, body FROM passages WHERE rowid = ?", [String(id)]) { found = Self.hit($0) }
        return found
    }

    private static func hit(_ row: OpaquePointer) -> ShelfHit? {
        UUID(uuidString: text(row, 1)).map {
            ShelfHit(id: sqlite3_column_int64(row, 0), library: $0, path: text(row, 2), page: Int(sqlite3_column_int64(row, 3)),
                     title: text(row, 4), context: text(row, 5), body: text(row, 6))
        }
    }

    // MARK: Lire sans le Mac

    func paths(_ library: UUID) -> [String] {
        var paths: [String] = []
        query("SELECT path FROM documents WHERE library = ?", [library.uuidString]) { paths.append(Self.text($0, 0)) }
        return paths
    }

    /// Le texte d'un document, remis bout à bout. Un PDF garde ses pages.
    func text(of file: VaultFile) -> String? {
        var parts: [String] = [], heading = "", page = 0
        query("SELECT title, body, page FROM passages WHERE library = ? AND path = ? ORDER BY rowid", [file.library.uuidString, file.path]) { row in
            let title = Self.text(row, 0), body = Self.text(row, 1), number = Int(sqlite3_column_int64(row, 2))
            if number > 0, number != page { parts.append("### " + String(localized: "Page \(number)")) }
            else if number == 0, title != heading, title != file.name, !body.hasPrefix("#") { parts.append("## " + title) }
            (heading, page) = (title, number)
            parts.append(body)
        }
        return parts.isEmpty ? nil : parts.joined(separator: "\n\n")
    }

    /// Les documents qui portent ces mots dans leur nom, puis ceux qui en parlent.
    func files(about text: String, in libraries: [UUID]) -> [VaultFile] {
        let words = SpeechText.words(text)
        guard !words.isEmpty else { return [] }
        var found: [VaultFile] = [], seen = Set<String>()
        for library in libraries {
            for path in paths(library).sorted(by: { $0.localizedStandardCompare($1) == .orderedAscending }) where found.count < 12 {
                let file = VaultFile(library: library, path: path), name = SpeechText.fold(file.fileName)
                if words.allSatisfy(name.contains), seen.insert(file.id).inserted { found.append(file) }
            }
        }
        for hit in byWords(text, in: libraries.count == 1 ? libraries[0] : nil, limit: 40) where seen.insert(hit.file.id).inserted {
            var file = hit.file
            file.excerpt = Self.excerpt(hit.body, words)
            found.append(file)
        }
        return Array(found.prefix(40))
    }

    /// Le texte autour du premier mot trouvé.
    static func excerpt(_ body: String, _ words: [String]) -> String {
        let text = MarkdownText.plain(body).split(whereSeparator: \.isWhitespace).map(String.init)
        let place = text.firstIndex { word in words.contains { SpeechText.fold(word).contains($0) } } ?? 0
        let start = max(0, place - 6)
        return (start > 0 ? "… " : "") + text[start...].prefix(32).joined(separator: " ") + (text.count > start + 32 ? "…" : "")
    }

    /// Le document désigné par un lien de note : « [[Contrat]] » ou « [voir](../Clients/Contrat.md) ».
    func linked(_ target: String, from file: VaultFile) -> VaultFile? {
        let bare = (target.removingPercentEncoding ?? target).components(separatedBy: "#")[0].trimmingCharacters(in: .whitespaces)
        guard !bare.isEmpty else { return nil }
        let paths = paths(file.library), all = Set(paths)
        var near = file.folder.split(separator: "/").map(String.init)
        for step in bare.split(separator: "/").map(String.init) where step != "." { if step == ".." { _ = near.popLast() } else { near.append(step) } }
        for candidate in [near.joined(separator: "/"), bare].flatMap({ [$0, $0 + ".md"] }) where all.contains(candidate) {
            return VaultFile(library: file.library, path: candidate)
        }
        let ends = [bare, bare + ".md"].map { "/" + $0.lowercased() }
        return paths.filter { path in ends.contains { ("/" + path.lowercased()).hasSuffix($0) } }.min { ($0.count, $0) < ($1.count, $1) }
            .map { VaultFile(library: file.library, path: $0) }
    }

    // MARK: SQLite

    private static let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    private func run(_ sql: String, _ values: [String] = []) { query(sql, values) { _ in } }

    private func transaction(_ work: () -> Void) {
        sqlite3_exec(db, "BEGIN", nil, nil, nil)
        work()
        sqlite3_exec(db, "COMMIT", nil, nil, nil)
    }

    private func query(_ sql: String, _ values: [String] = [], _ row: (OpaquePointer) -> Void) {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let statement else { return }
        defer { sqlite3_finalize(statement) }
        for (place, value) in values.enumerated() { sqlite3_bind_text(statement, Int32(place + 1), value, -1, Self.transient) }
        while sqlite3_step(statement) == SQLITE_ROW { row(statement) }
    }

    private static func text(_ row: OpaquePointer, _ column: Int32) -> String { sqlite3_column_text(row, column).map { String(cString: $0) } ?? "" }
}
