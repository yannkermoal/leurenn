import Foundation
import Testing
@testable import TouchPresent

private func note(_ text: String, _ color: String = "jaune") -> NoteCopy { NoteCopy(text: text, color: color) }
private func task(_ text: String, _ done: Bool = false) -> TaskLine { TaskLine(text: text, done: done) }
private func page(_ notes: [String: NoteCopy], tasks: [TaskLine] = [], folder: String = "f") -> NotebookPage {
    NotebookPage(folder: folder, revision: 1, notes: notes, tasks: tasks)
}

/// Ce que chaque appareil contient après un passage.
private func settle(_ plan: NoteSync.Plan, _ phone: [String: NoteCopy], _ mac: [String: NoteCopy]) -> (phone: [String: NoteCopy], mac: [String: NoteCopy]) {
    var phone = phone, mac = mac
    plan.phone.forEach { phone[$0.name] = $0.new }
    plan.mac.forEach { mac[$0.name] = $0.new }
    return (phone, mac)
}

struct NoteSyncTests {
    private let before = NoteLedger(folder: "f", notes: ["a.md": note("un"), "b.md": note("deux")], tasks: [task("pain"), task("lait")])

    @Test func aFirstMeetingKeepsTheNotesOfBothSides() {
        let phone = ["a.md": note("iPhone")], mac = ["b.md": note("Mac")]
        let after = settle(NoteSync.plan(ledger: nil, phone: phone, tasks: [], mac: page(mac)), phone, mac)
        #expect(after.phone == after.mac && after.phone.count == 2)
    }

    @Test func aChangeOrADeletionOnOneSideReachesTheOther() {
        let phone = ["a.md": note("un, revu")], mac = ["a.md": note("un"), "b.md": note("deux")]
        let after = settle(NoteSync.plan(ledger: before, phone: phone, tasks: [], mac: page(mac)), phone, mac)
        #expect(after.phone == ["a.md": note("un, revu")] && after.mac == after.phone)
    }

    @Test func twoDifferentTextsBecomeTwoNotes() {
        let phone = ["a.md": note("ici"), "b.md": note("deux")], mac = ["a.md": note("là"), "b.md": note("deux")]
        let after = settle(NoteSync.plan(ledger: before, phone: phone, tasks: [], mac: page(mac)), phone, mac)
        #expect(after.phone == after.mac && after.phone.count == 3 && Set(after.phone.values.map(\.text)) == ["ici", "là", "deux"])
    }

    @Test func aTextAndAColorChangedApartAreBothKept() {
        let phone = ["a.md": note("un, revu"), "b.md": note("deux")], mac = ["a.md": note("un", "rose"), "b.md": note("deux")]
        let after = settle(NoteSync.plan(ledger: before, phone: phone, tasks: [], mac: page(mac)), phone, mac)
        #expect(after.phone["a.md"] == note("un, revu", "rose") && after.mac == after.phone)
    }

    @Test func anEditWinsOverADeletion() {
        let phone = ["b.md": note("deux")], mac = ["a.md": note("un, revu"), "b.md": note("deux")]
        let after = settle(NoteSync.plan(ledger: before, phone: phone, tasks: [], mac: page(mac)), phone, mac)
        #expect(after.phone["a.md"]?.text == "un, revu" && after.mac == after.phone)
    }

    @Test func anEmptiedOrDifferentFolderErasesNothing() {
        let many = Dictionary(uniqueKeysWithValues: (0..<6).map { ("\($0).md", note("\($0)")) })
        let known = NoteLedger(folder: "f", notes: many)
        #expect(settle(NoteSync.plan(ledger: known, phone: many, tasks: [], mac: page([:])), many, [:]).mac == many)
        #expect(settle(NoteSync.plan(ledger: known, phone: [:], tasks: [], mac: page(many)), [:], many).phone == many)
        #expect(settle(NoteSync.plan(ledger: known, phone: many, tasks: [], mac: page([:], folder: "autre")), many, [:]).mac == many)
    }

    @Test func tasksTickedAddedAndRemovedOnBothSidesAreMerged() {
        let old = [task("pain"), task("lait"), task("œufs")]
        let phone = [task("beurre"), task("pain", true), task("lait"), task("œufs")]
        let mac = [task("pain"), task("œufs"), task("sel")]
        #expect(NoteSync.merge(before: old, phone: phone, mac: mac) == [task("beurre"), task("pain", true), task("œufs"), task("sel")])
        #expect(NoteSync.merge(before: nil, phone: [task("a")], mac: [task("b")]) == [task("a"), task("b")])
        #expect(NoteSync.merge(before: [task("a"), task("a")], phone: [task("a")], mac: [task("a"), task("a")]) == [task("a")])
    }
}

@MainActor
struct MacSyncTests {
    private func folder() throws -> NoteFolder {
        let root = FileManager.default.temporaryDirectory.appending(path: "carnet-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return NoteFolder(root: root)
    }

    @Test func whatComesFromTheMacIsWrittenWithItsDate() throws {
        let folder = try folder(), date = Date(timeIntervalSince1970: 1_700_000_000)
        let plan = NoteSync.Plan(phone: [.init(name: "a.md", expected: nil, new: note("# Du Mac", "rose"))], phoneTasks: [task("pain")])
        try folder.apply(plan, dates: ["a.md": date], expected: [])
        let contents = try folder.load()
        #expect(contents.notes.first?.file.text == "# Du Mac" && contents.notes.first?.file["couleur"] == "rose" && contents.notes.first?.date == date)
        #expect(contents.tasks == [task("pain")])
    }

    @Test func aNoteChangedMeanwhileOrAPathIsLeftAlone() throws {
        let folder = try folder()
        try folder.apply(.init(phone: [.init(name: "a.md", expected: nil, new: note("nouveau"))]), dates: [:], expected: [])
        try folder.apply(.init(phone: [.init(name: "a.md", expected: note("ancien"), new: nil), .init(name: "../b.md", expected: nil, new: note("dehors"))],
                               phoneTasks: [task("x")]), dates: [:], expected: [task("autre")])
        let contents = try folder.load()
        #expect(contents.notes.map(\.file.text) == ["nouveau"] && contents.tasks.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: folder.root.appending(path: "b.md").path))
    }
}
