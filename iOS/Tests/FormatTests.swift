import Foundation
import Testing
@testable import TouchPresent

/// Un dossier de carnet jetable.
private func temporaryFolder() throws -> NoteFolder {
    let root = FileManager.default.temporaryDirectory.appending(path: "carnet-\(UUID().uuidString)", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    return NoteFolder(root: root)
}

private let macNote = """
    ---
    couleur: rose
    position: 812, 96, 300, 260
    réduit: non
    premier plan: oui
    masqué: non
    ---

    # Titre
    une ligne

    """

struct PostItTests {
    @Test func rewritesAMacNoteByteForByte() {
        #expect(PostItFile(content: macNote).content == macNote)
    }

    @Test func changingTheColorKeepsTheRestOfTheHeader() {
        var file = PostItFile(content: macNote)
        file["couleur"] = "vert"
        #expect(file.content == macNote.replacingOccurrences(of: "rose", with: "vert"))
    }

    @Test func readsAPlainFileAsText() {
        let file = PostItFile(content: "juste du texte\n---\npas un en-tête")
        #expect(file.header.isEmpty && file.text == "juste du texte\n---\npas un en-tête")
    }

    @Test func savingKeepsThePositionSetByTheMacMeanwhile() throws {
        let folder = try temporaryFolder(), url = folder.newPostItURL()
        try folder.save(PostItFile(color: "jaune", text: "avant"), to: url, base: nil)
        var mine = PostItFile(content: try String(contentsOf: url, encoding: .utf8))
        // Le Mac déplace le post-it pendant que l'iPhone l'a ouvert.
        var moved = mine
        moved["position"] = "10, 20, 300, 200"
        try moved.content.write(to: url, atomically: true, encoding: .utf8)
        mine.text = "après"
        mine["couleur"] = "bleu"
        let saved = try folder.save(mine, to: url, base: "avant")
        #expect(!saved.copied)
        let disk = PostItFile(content: try String(contentsOf: url, encoding: .utf8))
        #expect(disk.text == "après" && disk["couleur"] == "bleu" && disk["position"] == "10, 20, 300, 200")
    }

    @Test func aTextChangedElsewhereIsKeptInItsOwnNote() throws {
        let folder = try temporaryFolder(), url = folder.newPostItURL()
        try folder.save(PostItFile(color: "jaune", text: "départ"), to: url, base: nil)
        try PostItFile(color: "jaune", text: "version du Mac").content.write(to: url, atomically: true, encoding: .utf8)
        let saved = try folder.save(PostItFile(color: "jaune", text: "version de l'iPhone"), to: url, base: "départ")
        #expect(saved.copied)
        #expect(Set(try folder.load().notes.map(\.file.text)) == ["version du Mac", "version de l'iPhone"])
    }

    @Test func fileNameMatchesTheMac() throws {
        let folder = try temporaryFolder()
        let name = folder.newPostItURL().lastPathComponent
        #expect(name.wholeMatch(of: #/Post-it \d{4}-\d{2}-\d{2} \d{2}\.\d{2}\.\d{2}\.md/#) != nil)
    }
}

struct TaskTests {
    @Test func aTaskAddedOnTheMacSurvivesAChangeOnTheIPhone() throws {
        let folder = try temporaryFolder()
        try "# Tâches\n\n- [ ] ajoutée sur le Mac\n- [ ] ancienne\n".write(to: folder.tasksFile, atomically: true, encoding: .utf8)
        let tasks = try folder.changeTasks { tasks in
            if let index = tasks.firstIndex(of: TaskLine(text: "ancienne", done: false)) { tasks[index].done = true }
        }
        #expect(tasks == [TaskLine(text: "ajoutée sur le Mac", done: false), TaskLine(text: "ancienne", done: true)])
        #expect(try String(contentsOf: folder.tasksFile, encoding: .utf8) == "# Tâches\n\n- [ ] ajoutée sur le Mac\n- [x] ancienne\n")
    }
}

@MainActor
struct NotebookTests {
    @Test func anEmptyNewNoteLeavesNoFile() async throws {
        let folder = try temporaryFolder(), notebook = Notebook(folder: folder)
        let note = notebook.add()
        await notebook.close(note.id)
        #expect(notebook.notes.isEmpty)
        #expect(try folder.load().notes.isEmpty)
    }

    @Test func typingIsWrittenWhenTheNoteCloses() async throws {
        let folder = try temporaryFolder(), notebook = Notebook(folder: folder)
        let note = notebook.add()
        notebook.edit(note.id, text: "# Idée")
        notebook.paint(note.id, color: "violet")
        await notebook.close(note.id)
        let saved = try folder.load().notes
        #expect(saved.count == 1 && saved[0].file.text == "# Idée" && saved[0].file["couleur"] == "violet")
    }

    @Test func reloadingDoesNotEraseWhatIsBeingTyped() async throws {
        let folder = try temporaryFolder(), notebook = Notebook(folder: folder)
        let note = notebook.add(text: "un")
        await notebook.flush()
        notebook.edit(note.id, text: "un deux")
        await notebook.load()
        #expect(notebook.note(note.id)?.file.text == "un deux")
    }

    /// Retour dans l'app avec un post-it neuf encore vide : ce qu'on y écrit ensuite est gardé.
    @Test func aNewNoteSurvivesAReload() async throws {
        let folder = try temporaryFolder(), notebook = Notebook(folder: folder)
        let note = notebook.add()
        await notebook.load()
        notebook.edit(note.id, text: "écrit après")
        await notebook.close(note.id)
        #expect(try folder.load().notes.map(\.file.text) == ["écrit après"])
    }

    @Test func anOpenNoteDeletedElsewhereCanStillBeWritten() async throws {
        let folder = try temporaryFolder(), notebook = Notebook(folder: folder)
        let note = notebook.add(text: "lu")
        await notebook.flush()
        notebook.openNote = note.id
        try FileManager.default.removeItem(at: note.url)
        await notebook.load()
        notebook.edit(note.id, text: "lu et complété")
        await notebook.close(note.id)
        #expect(try folder.load().notes.map(\.file.text) == ["lu et complété"])
    }

    @Test func theExcerptSkipsSpeakerNotes() {
        let note = Note(url: URL(filePath: "/x.md"), file: PostItFile(color: "jaune", text: "# Titre\nNote : secret\n---\n- suite"), date: .now)
        #expect(note.headline == "Titre" && note.excerpt == "suite")
    }

    @Test func deletingRemovesTheFile() async throws {
        let folder = try temporaryFolder(), notebook = Notebook(folder: folder)
        let note = notebook.add(text: "à jeter")
        await notebook.flush()
        await notebook.delete(note.id)
        #expect(notebook.notes.isEmpty)
        #expect(try folder.load().notes.isEmpty)
    }

    @Test func aTaskKeepsItsIdentityWhenChecked() async throws {
        let notebook = Notebook(folder: try temporaryFolder())
        await notebook.addTask("deux")
        await notebook.addTask("  un  ")
        let item = try #require(notebook.tasks.first)
        await notebook.toggle(item)
        #expect(notebook.tasks.map(\.info.title) == ["un", "deux"] && notebook.tasks.map(\.line.done) == [true, false])
        #expect(notebook.tasks.first?.info.doneOn != nil)
        #expect(notebook.tasks.first?.id == item.id)
    }
}

@MainActor
struct IdeaTests {
    private func inbox() -> IdeaInbox {
        IdeaInbox(directory: FileManager.default.temporaryDirectory.appending(path: "idées-\(UUID().uuidString)", directoryHint: .isDirectory))
    }

    @Test func anIdeaFromSiriBecomesANote() async throws {
        let folder = try temporaryFolder(), inbox = inbox(), notebook = Notebook(folder: folder, inbox: inbox)
        try await notebook.receive("  acheter un micro-cravate\n")
        #expect(try folder.load().notes.map(\.file.text) == ["acheter un micro-cravate"])
        #expect(inbox.waiting().isEmpty)
        await notebook.load()
        #expect(notebook.notes.map(\.headline) == ["acheter un micro-cravate"])
    }

    @Test func sharedIdeasAreFiledWhenTheAppOpens() async throws {
        let folder = try temporaryFolder(), inbox = inbox(), noon = Date(timeIntervalSince1970: 1_800_000_000)
        try inbox.add("seconde", date: noon.addingTimeInterval(1))
        try inbox.add("première", date: noon)
        try inbox.add("en même temps", date: noon)
        #expect(inbox.waiting().last?.text == "seconde")
        await Notebook(folder: folder, inbox: inbox).load()
        let notes = try folder.load().notes
        #expect(Set(notes.map(\.file.text)) == ["première", "seconde", "en même temps"])
        #expect(notes.allSatisfy { $0.url.lastPathComponent.hasPrefix("Post-it 2027-01-15 ") })
        #expect(Set(notes.compactMap { $0.file["couleur"] }).count == 3)
    }

    /// Dossier déplacé ou effacé : l'idée attend, et le dossier ne renaît pas vide à son ancienne place.
    @Test func anIdeaWaitsWhenTheFolderIsGone() async throws {
        let folder = try temporaryFolder(), inbox = inbox(), notebook = Notebook(folder: folder, inbox: inbox)
        try FileManager.default.removeItem(at: folder.root)
        try await notebook.receive("à ne pas perdre")
        #expect(inbox.waiting().map(\.text) == ["à ne pas perdre"])
        #expect(!FileManager.default.fileExists(atPath: folder.root.path))
        try FileManager.default.createDirectory(at: folder.root, withIntermediateDirectories: true)
        await notebook.load()
        #expect(notebook.notes.map(\.file.text) == ["à ne pas perdre"] && inbox.waiting().isEmpty)
    }

    /// L'app arrêtée entre l'écriture du post-it et le vidage de la boîte : pas de doublon au retour.
    @Test func anIdeaAlreadyFiledIsNotDoubled() async throws {
        let folder = try temporaryFolder(), first = inbox(), again = inbox(), date = Date.now
        try first.add("une seule fois", date: date)
        try again.add("une seule fois", date: date)
        #expect(folder.collect(first) == 1 && folder.collect(again) == 1)
        #expect(try folder.load().notes.count == 1)
    }

    @Test func ideasArrivingTogetherAreAllKeptOnce() async throws {
        let folder = try temporaryFolder(), notebook = Notebook(folder: folder, inbox: inbox())
        await withTaskGroup(of: Void.self) { group in
            for index in 0..<20 { group.addTask { try? await notebook.receive("idée \(index)") } }
        }
        await notebook.load()
        #expect(notebook.notes.count == 20 && Set(notebook.notes.map(\.file.text)).count == 20)
    }

    @Test func aSharedPageKeepsItsTitleAndAddressOnce() {
        #expect(IdeaInbox.compose(["Un titre", " Un titre ", "", "https://exemple.fr/a"]) == "Un titre\nhttps://exemple.fr/a")
        #expect(IdeaInbox.compose(["À lire : https://exemple.fr", "https://exemple.fr"]) == "À lire : https://exemple.fr")
    }
}
