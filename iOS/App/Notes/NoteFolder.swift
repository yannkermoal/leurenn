import Foundation

/// Le dossier « Leurenn » : `Post-it/*.md` et `Tâches.md`, au même format que sur le Mac.
/// Dans l'iPhone, ou un dossier synchronisé choisi par l'utilisateur. Chaque accès est coordonné avec les autres
/// apps (iCloud Drive, Fichiers).
struct NoteFolder: Equatable, Sendable {
    var root: URL
    /// Dossier hors de l'app : iOS demande d'ouvrir l'accès avant chaque lecture.
    var isExternal = false

    struct Contents: Sendable {
        var notes: [(url: URL, file: PostItFile, date: Date)] = []
        var tasks: [TaskLine] = []
        /// Fichiers connus d'iCloud, pas encore descendus sur l'iPhone.
        var pending = 0
    }

    enum Failure: Error { case unreadable }

    var postIts: URL { root.appending(path: "Post-it", directoryHint: .isDirectory) }
    var tasksFile: URL { root.appending(path: "Tâches.md", directoryHint: .notDirectory) }

    /// Si l'utilisateur a choisi le dossier parent, on prend « Leurenn » dedans, ou « Touch Present », son ancien nom.
    static func locate(_ chosen: URL) -> URL {
        // L'ancien d'abord, comme sur le Mac.
        for name in ["Touch Present", "Leurenn"] {
            let inside = chosen.appending(path: name, directoryHint: .isDirectory)
            var isFolder: ObjCBool = false
            if FileManager.default.fileExists(atPath: inside.path, isDirectory: &isFolder), isFolder.boolValue { return inside }
        }
        return chosen
    }

    // MARK: Lecture

    func load() throws -> Contents {
        try access {
            let fm = FileManager.default
            guard fm.fileExists(atPath: root.path) else { throw Failure.unreadable }
            var result = Contents()
            let keys: Set<URLResourceKey> = [.contentModificationDateKey, .ubiquitousItemDownloadingStatusKey]
            let files = (try? fm.contentsOfDirectory(at: postIts, includingPropertiesForKeys: Array(keys))) ?? []
            for url in files {
                let name = url.lastPathComponent
                // « .Nom.md.icloud » : un fichier resté dans iCloud. On demande sa copie, il arrivera à la prochaine lecture.
                if name.hasSuffix(".md.icloud") || (name.hasSuffix(".md") && isRemote(url)) {
                    try? fm.startDownloadingUbiquitousItem(at: url)
                    result.pending += 1
                    continue
                }
                guard url.pathExtension.lowercased() == "md", let content = read(url) else { continue }
                let date = (try? url.resourceValues(forKeys: keys))?.contentModificationDate ?? .distantPast
                result.notes.append((url, PostItFile(content: content), date))
            }
            if isRemote(tasksFile) {
                try? fm.startDownloadingUbiquitousItem(at: tasksFile)
                result.pending += 1
            } else {
                result.tasks = read(tasksFile).map(TaskLine.parse) ?? []
            }
            return result
        }
    }

    private func isRemote(_ url: URL) -> Bool {
        let status = (try? url.resourceValues(forKeys: [.ubiquitousItemDownloadingStatusKey]))?.ubiquitousItemDownloadingStatus
        return status == .notDownloaded
    }

    // MARK: Post-it

    /// Nom d'un nouveau post-it, comme sur le Mac : « Post-it 2026-01-31 14.05.09.md ».
    func newPostItURL(date: Date = .now) -> URL { free(Self.postItName(date)) }

    private static func postItName(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH.mm.ss"
        return "Post-it \(formatter.string(from: date))"
    }

    private func free(_ base: String) -> URL {
        var url = postIts.appending(path: "\(base).md", directoryHint: .notDirectory), n = 2
        while FileManager.default.fileExists(atPath: url.path) {
            url = postIts.appending(path: "\(base) \(n).md", directoryHint: .notDirectory)
            n += 1
        }
        return url
    }

    /// Range en post-it les idées en attente. Celles qui ne passent pas restent dans la boîte pour la prochaine fois.
    /// Renvoie le nombre d'idées rangées.
    func collect(_ inbox: IdeaInbox) -> Int {
        let ideas = inbox.waiting()
        guard !ideas.isEmpty else { return 0 }
        return (try? access {
            // Un dossier choisi puis déplacé ne doit pas renaître vide à son ancienne place.
            guard FileManager.default.fileExists(atPath: root.path) else { throw Failure.unreadable }
            try FileManager.default.createDirectory(at: postIts, withIntermediateDirectories: true)
            var count = 0
            for idea in ideas where (try? add(idea)) != nil {
                inbox.remove(idea)
                count += 1
            }
            return count
        }) ?? 0
    }

    private func add(_ idea: IdeaInbox.Idea) throws {
        let name = Self.postItName(idea.date)
        // Déjà rangée : l'app a été arrêtée avant de vider la boîte.
        if let content = read(postIts.appending(path: "\(name).md", directoryHint: .notDirectory)),
           PostItFile(content: content).text == idea.text { return }
        let count = (try? FileManager.default.contentsOfDirectory(atPath: postIts.path).count) ?? 0
        try write(PostItFile(color: PostItFile.colorKeys[count % PostItFile.colorKeys.count], text: idea.text).content, to: free(name))
    }

    /// Enregistre le texte et la couleur ; le reste de l'en-tête vient du disque (le Mac a pu déplacer le post-it).
    /// Si le texte a changé ailleurs depuis `base`, l'autre version part dans son propre post-it : rien n'est perdu.
    /// Renvoie ce qui est maintenant sur le disque, et si une copie a été mise à part.
    @discardableResult
    func save(_ file: PostItFile, to url: URL, base: String?) throws -> (file: PostItFile, copied: Bool) {
        try access {
            try FileManager.default.createDirectory(at: postIts, withIntermediateDirectories: true)
            var saved = file, copied = false
            if let content = read(url) {
                var disk = PostItFile(content: content)
                if let base, disk.text != base, disk.text != file.text,
                   !disk.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    try write(disk.content, to: free(url.deletingPathExtension().lastPathComponent))
                    copied = true
                }
                disk.text = file.text
                if let color = file["couleur"] { disk["couleur"] = color }
                saved = disk
            }
            try write(saved.content, to: url)
            return (saved, copied)
        }
    }

    /// Met le post-it dans « Supprimés récemment » quand le dossier le permet, sinon l'efface.
    func delete(_ url: URL) throws {
        try access {
            var failure: NSError?, result: Error?
            NSFileCoordinator().coordinate(writingItemAt: url, options: .forDeleting, error: &failure) { url in
                do { try FileManager.default.trashItem(at: url, resultingItemURL: nil) } catch {
                    do { try FileManager.default.removeItem(at: url) } catch { result = error }
                }
            }
            if let error = failure ?? result { throw error }
        }
    }

    // MARK: Tâches

    /// Relit le fichier, applique le changement et l'enregistre d'un seul geste : une tâche ajoutée sur le Mac
    /// entre-temps n'est pas écrasée.
    func changeTasks(_ change: (inout [TaskLine]) -> Void) throws -> [TaskLine] {
        try access {
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            var tasks = read(tasksFile).map(TaskLine.parse) ?? []
            change(&tasks)
            try write(TaskLine.file(tasks), to: tasksFile)
            return tasks
        }
    }

    // MARK: Accès aux fichiers

    private func access<T>(_ work: () throws -> T) throws -> T {
        let opened = isExternal && root.startAccessingSecurityScopedResource()
        defer { if opened { root.stopAccessingSecurityScopedResource() } }
        return try work()
    }

    private func read(_ url: URL) -> String? {
        var failure: NSError?, text: String?
        NSFileCoordinator().coordinate(readingItemAt: url, options: .withoutChanges, error: &failure) { url in
            text = try? String(contentsOf: url, encoding: .utf8)
        }
        return text
    }

    private func write(_ text: String, to url: URL) throws {
        var failure: NSError?, result: Error?
        NSFileCoordinator().coordinate(writingItemAt: url, options: .forReplacing, error: &failure) { url in
            do { try Data(text.utf8).write(to: url, options: .atomic) } catch { result = error }
        }
        if let error = failure ?? result { throw error }
    }
}
