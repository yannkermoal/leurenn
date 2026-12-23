import AppKit
import CryptoKit

/// Le carnet du Mac, partagé en direct avec l'iPhone relié.
@MainActor
enum PhoneNotebook {
    /// Le carnet tel qu'il est maintenant. nil si son dossier ne répond pas : l'iPhone ne doit rien en conclure.
    static var page: NotebookPage? {
        let folder = NotesStorage.postItFolder
        guard FileManager.default.fileExists(atPath: folder.path) else { return nil }
        let notes = copies
        var dates: [String: Date] = [:]
        for name in notes.keys {
            dates[name] = (try? FileManager.default.attributesOfItem(atPath: folder.appendingPathComponent(name).path))?[.modificationDate] as? Date
        }
        return NotebookPage(folder: identity, revision: revision, notes: notes, dates: dates, tasks: TodoStore.shared.lines, projects: projects)
    }

    /// Les projets en cours, pour que l'iPhone montre leur nom et leur couleur sur les tâches.
    private static var projects: [ProjectTag] {
        ProjectStore.shared.active.filter { !$0.tag.isEmpty }.map { project in
            let color = NSColor(project.color).usingColorSpace(.sRGB) ?? .gray
            let parts = [color.redComponent, color.greenComponent, color.blueComponent].map { String(format: "%02X", Int(($0 * 255).rounded())) }
            return ProjectTag(name: project.name, tag: project.tag, color: parts.joined())
        }
    }

    /// Sans les post-it vides : le Mac les jette à son prochain lancement.
    private static var copies: [String: NoteCopy] {
        Dictionary(PostItController.shared.notes.filter { !$0.isEmpty }.map { ($0.url.lastPathComponent, $0.copy) }, uniquingKeysWith: { a, _ in a })
    }

    /// Avance dès qu'un post-it, une tâche ou un projet change. Annoncée à l'iPhone chaque fois qu'il demande des nouvelles.
    static var revision: Int {
        var hasher = Hasher()
        hasher.combine(identity)
        for note in PostItController.shared.notes where !note.isEmpty {
            hasher.combine(note.url.lastPathComponent)
            hasher.combine(note.text)
            hasher.combine(note.colorIndex)
        }
        for line in TodoStore.shared.lines {
            hasher.combine(line.text)
            hasher.combine(line.done)
        }
        hasher.combine(projects)
        return hasher.finalize()
    }

    /// Ce Mac et ce dossier, sans donner son chemin.
    private static var identity: String {
        SHA256.hash(data: Data((thisMac + NotesStorage.folder.path).utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
    }

    /// Tiré au sort une fois : le nom du Mac change d'un réseau à l'autre.
    private static let thisMac: String = {
        let key = "notebookIdentity"
        if let known = UserDefaults.standard.string(forKey: key) { return known }
        let new = UUID().uuidString
        UserDefaults.standard.set(new, forKey: key)
        return new
    }()

    /// Applique ce qui vient de l'iPhone. Un post-it changé entre-temps sur le Mac est laissé tel quel : l'iPhone le
    /// verra dans la réponse et recommencera.
    static func apply(_ change: NotebookChange) {
        guard change.folder == identity, FileManager.default.fileExists(atPath: NotesStorage.postItFolder.path) else { return }
        for edit in change.notes where isSafe(edit.name) {
            guard copies[edit.name] == edit.expected else { continue }
            PostItController.shared.receive(edit.new, named: edit.name)
        }
        if let tasks = change.tasks, TodoStore.shared.lines == tasks.expected { TodoStore.shared.replace(with: tasks.new) }
    }

    /// Un nom de fichier, rien d'autre : jamais un chemin.
    static func isSafe(_ name: String) -> Bool {
        name.hasSuffix(".md") && name.count > 3 && name.utf8.count < 240 && !name.hasPrefix(".")
            && !name.contains { "/:\\\0".contains($0) || $0.isNewline }
    }
}
