import Foundation
import Observation

/// Le carnet de l'iPhone et celui du Mac, tenus identiques par la liaison chiffrée, dès que l'un des deux change.
/// Sert quand le carnet est sur l'iPhone ; un dossier iCloud choisi dans Fichiers se synchronise déjà tout seul.
@MainActor
@Observable
final class MacSync {
    static let shared = MacSync(file: .applicationSupportDirectory.appending(path: "Carnet-Mac.json")) { PairingStore.load().map(MacClient.init(link:)) }

    static let key = "syncsNotebook"
    static var isAllowed: Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? true }

    private(set) var isWorking = false
    /// Dernière fois où les deux carnets étaient identiques.
    private(set) var settled: Date?

    private let file: URL
    private let client: () -> MacClient?
    private var ledger: NoteLedger?
    private var again = false

    init(file: URL, client: @escaping () -> MacClient?) {
        self.file = file
        self.client = client
        ledger = (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(NoteLedger.self, from: $0) }
    }

    /// Met les deux carnets d'accord. Un appel pendant un passage en demande un autre juste après.
    func run(_ notebook: Notebook) async {
        guard Self.isAllowed, !notebook.folder.isExternal, let client = client() else { return }
        guard !isWorking else { again = true; return }
        isWorking = true
        defer { isWorking = false }
        repeat {
            again = false
            // Le Mac refuse ce qui a changé entre-temps : le passage suivant repart de sa nouvelle version.
            for _ in 0..<3 where (try? await round(notebook, client)) == false {}
        } while again
    }

    /// Un passage. Faux s'il reste des différences.
    private func round(_ notebook: Notebook, _ client: MacClient) async throws -> Bool {
        await notebook.flush()
        let folder = notebook.folder
        var page = try await client.notebook()
        if let projects = page.projects { notebook.know(projects) }
        let mine = try await Self.read(folder)
        let plan = NoteSync.plan(ledger: ledger, phone: mine.notes, tasks: mine.tasks, mac: page)
        if !plan.isEmpty {
            let dates = page.dates
            // L'iPhone d'abord : si la liaison se coupe ensuite, rien n'a disparu nulle part.
            guard folder == notebook.folder else { return true }
            try await Task.detached { try folder.apply(plan, dates: dates, expected: mine.tasks) }.value
            if !plan.mac.isEmpty || plan.macTasks != nil {
                page = try await client.change(NotebookChange(folder: page.folder, notes: plan.mac,
                                                              tasks: plan.macTasks.map { .init(expected: page.tasks, new: $0) }))
            }
            await notebook.load()
        }
        let now = try await Self.read(folder)
        var settled = ledger?.folder == page.folder ? ledger! : NoteLedger(folder: page.folder)
        settled.settle(phone: now.notes, tasks: now.tasks, mac: page)
        if settled != ledger {
            ledger = settled
            try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? JSONEncoder().encode(settled).write(to: file, options: .atomic)
        }
        guard now.notes == page.notes, now.tasks == page.tasks else { return false }
        self.settled = .now
        return true
    }

    private static func read(_ folder: NoteFolder) async throws -> (notes: [String: NoteCopy], tasks: [TaskLine]) {
        try await Task.detached {
            let contents = try folder.load()
            let notes = contents.notes.filter { !$0.file.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
                .map { ($0.url.lastPathComponent, NoteCopy(text: $0.file.text, color: $0.file["couleur"] ?? PostItFile.colorKeys[0])) }
            return (Dictionary(notes, uniquingKeysWith: { a, _ in a }), contents.tasks)
        }.value
    }
}

extension NoteFolder {
    /// Écrit ce qui vient du Mac. Un post-it changé ici depuis la lecture est laissé : le prochain passage s'en occupe.
    func apply(_ plan: NoteSync.Plan, dates: [String: Date], expected: [TaskLine]) throws {
        for edit in plan.phone {
            // Un nom de fichier, jamais un chemin.
            guard edit.name.hasSuffix(".md"), !edit.name.hasPrefix("."), !edit.name.contains("/") else { continue }
            let url = postIts.appending(path: edit.name, directoryHint: .notDirectory)
            guard try copy(at: url) == edit.expected else { continue }
            if let new = edit.new {
                try save(PostItFile(color: new.color, text: new.text), to: url, base: edit.expected?.text)
                if let date = dates[edit.name] { try? FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: url.path) }
            } else {
                try delete(url)
            }
        }
        if let tasks = plan.phoneTasks { _ = try changeTasks { if $0 == expected { $0 = tasks } } }
    }

    private func copy(at url: URL) throws -> NoteCopy? {
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        let file = PostItFile(content: try String(contentsOf: url, encoding: .utf8))
        return file.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil
            : NoteCopy(text: file.text, color: file["couleur"] ?? PostItFile.colorKeys[0])
    }
}
