import Foundation
import Testing
@testable import TouchPresent

/// Mardi 22 décembre 2026, 10 h.
private let now = moment("2026-12-22", 10)

private func moment(_ day: String, _ hour: Int, _ minute: Int = 0) -> Date {
    TaskInfo.calendar.date(bySettingHour: hour, minute: minute, second: 0, of: TaskInfo(text: "x 📅 \(day)").day!)!
}

private func read(_ raw: String, ignoring: Set<TaskEntry.Kind> = []) -> String {
    TaskEntry(raw, ignoring: ignoring, now: now, monthFirst: false).info.text
}

struct TaskInfoTests {
    @Test(arguments: [
        "Appeler Paul",
        "Envoyer le devis ⏰ 14:30 #refonte-site ⏫ 🔁 every week 📅 2026-12-24",
        "Payer le loyer 🔁 every 2 months 📅 2027-01-01 ✅ 2026-12-22",
        "Relire #a #b 🔽",
        "Finir le point #3",
        "Garder 🔁 every full moon 📅 demain",
    ])
    func aLineIsReadAndWrittenBackIdentically(_ line: String) {
        #expect(TaskInfo(text: line).text == line)
    }

    @Test func everySignIsRead() {
        let info = TaskInfo(text: "Envoyer le devis 📅 2026-12-24 ⏫ #refonte-site 🔁 every weekday ⏰ 14:30")
        #expect(info.title == "Envoyer le devis" && info.tag == "refonte-site" && info.priority == .high)
        #expect(info.moment == moment("2026-12-24", 14, 30) && info.repeats == .init(.weekday))
    }

    @Test func whatObsidianWritesOtherwiseIsUnderstoodOrLeftAlone() {
        #expect(TaskInfo(text: "x 🗓️ 2026-12-24").day != nil)
        #expect(TaskInfo(text: "x 📅2026-12-24").day != nil)
        // Un jour qui n'existe pas et un signe inconnu restent visibles.
        #expect(TaskInfo(text: "x 📅 2026-02-31").title == "x 📅 2026-02-31")
        #expect(TaskInfo(text: "x ⏳ 2026-12-24").title == "x ⏳ 2026-12-24")
        #expect(TaskInfo(text: "📅 2026-12-24").title == "📅 2026-12-24")
    }

    @Test func tickingARepeatingTaskPlansTheNextOne() {
        var tasks = [TaskLine(text: "Arroser 🔁 every week 📅 2026-12-01", done: false)]
        tasks.toggle(at: 0, now: now)
        // En retard de trois semaines : une seule prochaine fois, le même jour de la semaine.
        #expect(tasks.map(\.text) == ["Arroser 🔁 every week 📅 2026-12-22", "Arroser 🔁 every week 📅 2026-12-01 ✅ 2026-12-22"])
        #expect(tasks.map(\.done) == [false, true])
        // Rouverte : tout redevient comme avant.
        tasks.toggle(at: 1, now: now)
        #expect(tasks == [TaskLine(text: "Arroser 🔁 every week 📅 2026-12-01", done: false)])
    }

    @Test func repeatsSkipWeekendsAndShortMonths() {
        func next(_ rule: TaskInfo.Repeat, _ day: String) -> String { TaskInfo.iso(rule.next(after: moment(day, 0), now: moment(day, 9))) }
        #expect(next(.init(.weekday), "2026-12-25") == "2026-12-28")
        #expect(next(.init(.month), "2027-01-31") == "2027-02-28")
        #expect(next(.init(.day, count: 3), "2026-12-30") == "2027-01-02")
        #expect(TaskInfo.iso(TaskInfo.Repeat(.month).next(after: moment("2027-01-31", 0), now: moment("2027-03-05", 9))) == "2027-03-31")
    }

    @Test func tasksAreSortedByUrgency() {
        let lines = ["sans date", "sans date, haute ⏫", "ce soir ⏰ 18:00 📅 2026-12-22", "ce matin ⏰ 09:00 📅 2026-12-22", "aujourd'hui 📅 2026-12-22",
                     "hier 📅 2026-12-21", "demain 📅 2026-12-23", "Noël #fête 📅 2026-12-25", "loin 📅 2027-03-01"].map { TaskLine(text: $0, done: false) }
            + [TaskLine(text: "faite ✅ 2026-12-22", done: true), TaskLine(text: "faite avant ✅ 2026-12-20", done: true)]
        func board(_ filter: TaskFilter) -> [[String]] {
            TaskBoard.sections(lines, filter: filter, now: now) { ($0.info, $0.done) }.map { ["\($0.group)"] + $0.items.map(\.info.title) }
        }
        #expect(board(.all) == [["late", "hier"], ["today", "ce matin", "ce soir", "aujourd'hui"], ["tomorrow", "demain"], ["week", "Noël"], ["later", "loin"],
                                ["undated", "sans date, haute", "sans date"], ["done", "faite", "faite avant"]])
        #expect(board(.today) == [["late", "hier"], ["today", "ce matin", "ce soir", "aujourd'hui"], ["done", "faite"]])
        #expect(board(.upcoming).map(\.[0]) == ["tomorrow", "week", "later"])
        #expect(board(.project("Fete")) == [["week", "Noël"]])
        #expect(TaskBoard.due(lines, now: now) == (1, 3))
        #expect(lines.map { $0.info.isLate(now: now) } == [false, false, false, true, false, true, false, false, false, false, false])
    }
}

struct TaskWhenTests {
    @Test(arguments: [("2026-12-23", TaskGroup.tomorrow), ("2026-12-22", .today)])
    func theDayIsNotSaidTwice(_ day: String, _ group: TaskGroup) {
        #expect(TaskInfo(text: "x ⏰ 14:00 📅 \(day)").when(now: now, under: group) == TaskInfo.clock(840))
        #expect(TaskInfo(text: "x 📅 \(day)").when(now: now, under: group) == nil)
    }

    @Test func aLateTaskKeepsItsDayInTheDayList() {
        #expect(TaskInfo(text: "x 📅 2026-12-20").when(now: now, under: .today) == TaskInfo.label(moment("2026-12-20", 0), now: now))
    }
}

struct TaskEntryTests {
    @Test(arguments: [
        ("Envoyer le devis demain à 14h30 #refonte !!", "Envoyer le devis ⏰ 14:30 #refonte ⏫ 📅 2026-12-23"),
        ("Appeler Paul demain matin", "Appeler Paul ⏰ 09:00 📅 2026-12-23"),
        ("demain appeler Paul", "Appeler Paul 📅 2026-12-23"),
        ("Sortir les poubelles ce soir", "Sortir les poubelles ⏰ 18:00 📅 2026-12-22"),
        ("Relancer le client vendredi", "Relancer le client 📅 2026-12-25"),
        ("Relancer le client mardi prochain", "Relancer le client 📅 2026-12-29"),
        ("Rendre le dossier avant le 24/12", "Rendre le dossier 📅 2026-12-24"),
        ("Rendre le dossier le 5", "Rendre le dossier 📅 2027-01-05"),
        ("Déclaration pour le 1er février 2027", "Déclaration 📅 2027-02-01"),
        ("Cadeau jeudi 24 décembre à 18h", "Cadeau ⏰ 18:00 📅 2026-12-24"),
        ("Renouveler le nom de domaine dans 3 semaines", "Renouveler le nom de domaine 📅 2027-01-12"),
        ("Sortir le gâteau dans 30 min", "Sortir le gâteau ⏰ 10:30 📅 2026-12-22"),
        ("Point d’équipe après-demain", "Point d'équipe 📅 2026-12-24"),
        ("Bilan à la fin du mois", "Bilan 📅 2026-12-31"),
        ("Ranger le bureau ce week-end", "Ranger le bureau 📅 2026-12-26"),
        ("Préparer la semaine la semaine prochaine", "Préparer la semaine 📅 2026-12-28"),
        ("Rappeler à 9h", "Rappeler ⏰ 09:00 📅 2026-12-23"),
        ("Rappeler 16h", "Rappeler ⏰ 16:00 📅 2026-12-22"),
        ("Réunion demain de 14h à 15h", "Réunion ⏰ 14:00 📅 2026-12-23"),
        ("Prendre le train vendredi 6h45", "Prendre le train ⏰ 06:45 📅 2026-12-25"),
        ("Faire le point tous les lundis à 9h", "Faire le point ⏰ 09:00 🔁 every week 📅 2026-12-28"),
        ("Méditer chaque matin", "Méditer ⏰ 09:00 🔁 every day 📅 2026-12-23"),
        ("Payer le loyer tous les mois", "Payer le loyer 🔁 every month 📅 2026-12-22"),
        ("Arroser toutes les 2 semaines", "Arroser 🔁 every 2 weeks 📅 2026-12-22"),
        ("Envoyer le compte rendu (vendredi)", "Envoyer le compte rendu 📅 2026-12-25"),
        ("Call Paul tomorrow at 3pm", "Call Paul ⏰ 15:00 📅 2026-12-23"),
        ("Send the report by next Friday !2", "Send the report 🔼 📅 2026-12-25"),
        ("Stand-up every weekday at 9:30", "Stand-up ⏰ 09:30 🔁 every weekday 📅 2026-12-23"),
        ("Renew passport on March 3rd", "Renew passport 📅 2027-03-03"),
    ])
    func everydayWordsBecomeADeadline(_ raw: String, _ line: String) {
        #expect(read(raw) == line)
    }

    /// Le doute profite au titre : une échéance inventée est pire qu'une échéance oubliée.
    @Test(arguments: [
        "Préparer la réunion de lundi", "Relire le compte rendu du 24 décembre", "Acheter le journal d'aujourd'hui", "Écrire le menu de demain",
        "Bloquer 2h pour le rapport", "Prévoir une réunion de 14h", "Facturer 8h de travail", "Préparer 1/2 journée de formation", "Visiter le 3 pièces",
        "Rappeler le client !", "Corriger le point #3", "Choisir entre lundi et jeudi", "Exporter en 16:9", "Lire « Vendredi saint »", "Review Monday's deck",
        "Ouvrir la version 2026", "Demain",
    ])
    func ordinaryTitlesAreLeftAlone(_ title: String) {
        #expect(read(title) == title)
    }

    @Test func aRefusedWordStaysInTheTitle() {
        #expect(read("Regarder le film Demain", ignoring: [.day]) == "Regarder le film Demain")
        #expect(read("Regarder Demain à 20h", ignoring: [.day]) == "Regarder Demain ⏰ 20:00 📅 2026-12-22")
        let entry = TaskEntry("Appeler Paul demain à 14h #crm", now: now)
        #expect(entry.pieces.map(\.kind) == [.day, .time, .tag])
        #expect(entry.pieces.map(\.phrase) == ["demain", "à 14h", "#crm"])
        #expect(read("Appeler Paul ce soir", ignoring: [.time]) == "Appeler Paul 📅 2026-12-22")
    }

    @Test func aTaskStaysInTheViewWhereItIsAdded() {
        func add(_ raw: String, _ filter: TaskFilter, _ ignoring: Set<TaskEntry.Kind> = []) -> String {
            TaskEntry(raw, ignoring: ignoring, in: filter, now: now).info.text
        }
        #expect(add("Pain", .all) == "Pain")
        #expect(add("Pain", .today) == "Pain 📅 2026-12-22")
        #expect(add("Pain", .today, [.day]) == "Pain")
        #expect(add("Pain vendredi", .today) == "Pain 📅 2026-12-25")
        #expect(add("Pain", .upcoming) == "Pain 📅 2026-12-23")
        #expect(add("Devis", .project("crm")) == "Devis #crm")
        #expect(add("Devis #site", .project("crm")) == "Devis #site")
    }

    @Test func renamingKeepsWhatWasSetAndReadsOnlyWhatIsNew() {
        let old = TaskInfo(text: "Regarder le film Demain #loisirs 📅 2026-12-30")
        #expect(TaskEntry(renaming: old, to: "Revoir le film Demain", now: now).info.text == "Revoir le film Demain #loisirs 📅 2026-12-30")
        #expect(TaskEntry(renaming: old, to: "Regarder le film Demain à 21h", now: now).info.text == "Regarder le film Demain ⏰ 21:00 #loisirs 📅 2026-12-30")
        #expect(TaskEntry(renaming: TaskInfo(text: "Appeler Paul"), to: "Appeler Paul vendredi !!", now: now).info.text == "Appeler Paul ⏫ 📅 2026-12-25")
    }

    @Test func aPastedListGivesOneTaskPerLine() {
        #expect(TaskEntry.lines("- [ ] pain\n* lait\n\n1. œufs\n  • 2 citrons\n3 pommes") == ["pain", "lait", "œufs", "2 citrons", "3 pommes"])
    }
}

struct TaskSyncTests {
    private func merge(_ before: [String], _ phone: [(String, Bool)], _ mac: [(String, Bool)]) -> [TaskLine] {
        NoteSync.merge(before: before.map { TaskLine(text: $0, done: false) }, phone: phone.map { TaskLine(text: $0.0, done: $0.1) },
                       mac: mac.map { TaskLine(text: $0.0, done: $0.1) })
    }

    @Test func aDateSetOnOneSideAndATickOnTheOtherAreBothKept() {
        #expect(merge(["Devis"], [("Devis ✅ 2026-12-22", true)], [("Devis ⏫ 📅 2026-12-24", false)])
                == [TaskLine(text: "Devis ⏫ 📅 2026-12-24 ✅ 2026-12-22", done: true)])
        #expect(merge(["Devis 📅 2026-12-24"], [("Devis 📅 2026-12-28", false)], [("Devis #crm 📅 2026-12-24", false)])
                == [TaskLine(text: "Devis #crm 📅 2026-12-28", done: false)])
    }

    @Test func aRepeatingTaskTickedOnBothSidesIsNotDoubled() {
        var ticked = [TaskLine(text: "Arroser 🔁 every week 📅 2026-12-22", done: false)]
        ticked.toggle(at: 0, now: now)
        let both = ticked.map { ($0.text, $0.done) }
        #expect(merge(["Arroser 🔁 every week 📅 2026-12-22"], both, both) == ticked)
        // Cochée d'un seul côté : l'autre reçoit la prochaine fois et la tâche faite.
        #expect(Set(merge(["Arroser 🔁 every week 📅 2026-12-22"], both, [("Arroser 🔁 every week 📅 2026-12-22", false)]).map(\.text)) == Set(ticked.map(\.text)))
    }
}

@MainActor
struct NotebookTaskTests {
    private func notebook(_ lines: [String] = []) async throws -> Notebook {
        let root = URL.temporaryDirectory.appending(path: "taches-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let notebook = Notebook(folder: NoteFolder(root: root))
        // Les projets d'un Mac relié plus tôt sur cette machine n'ont rien à faire dans l'essai.
        notebook.know([])
        _ = try notebook.folder.changeTasks { $0 = lines.map { TaskLine(text: $0, done: false) } }
        await notebook.load()
        return notebook
    }

    @Test func aTaskIsUnderstoodAndWritten() async throws {
        let notebook = try await notebook()
        await notebook.addTask("Appeler Paul 📅 2026-12-24 à 14h #refonte !!")
        #expect(notebook.tasks.first?.info.title == "Appeler Paul" && notebook.tasks.first?.info.time == 840)
        #expect(try notebook.folder.load().tasks.first?.text.contains("#refonte") == true)
        #expect(notebook.taskProjects.map(\.tag) == ["refonte"])
    }

    @Test func aPastedListGivesOneTaskPerLineAndNoTwin() async throws {
        let notebook = try await notebook(["Lire le contrat"])
        let added = await notebook.addTask("- [ ] Lire le contrat\n- Rappeler Zoé\n• Payer")
        #expect(added.map(\.title) == ["Rappeler Zoé", "Payer"] && notebook.tasks.count == 3)
    }

    @Test func aTaskAddedInAProjectStaysThere() async throws {
        let notebook = try await notebook()
        await notebook.addTask("Choisir la photo", in: .project("lumen"))
        await notebook.addTask("Sortir le chien", in: .today)
        #expect(notebook.tasks.map(\.info.tag) == [nil, "lumen"] && notebook.due.today == 1)
    }

    @Test func checkingARepeatedTaskPlansTheNextAndCanBeUndone() async throws {
        let notebook = try await notebook(["Arroser 🔁 every week 📅 2026-12-21"]), before = notebook.tasks.map(\.line)
        await notebook.toggle(try #require(notebook.tasks.first))
        #expect(notebook.tasks.count == 2 && notebook.tasks.filter(\.line.done).count == 1)
        await notebook.undoLast()
        #expect(notebook.tasks.map(\.line) == before && notebook.undo == nil)
        #expect(try notebook.folder.load().tasks == before)
    }

    @Test func undoKeepsWhatCameFromTheMacMeanwhile() async throws {
        let notebook = try await notebook(["Lire", "Payer"])
        await notebook.remove(try #require(notebook.tasks.first))
        _ = try notebook.folder.changeTasks { $0.append(TaskLine(text: "Venue du Mac", done: false)) }
        await notebook.undoLast()
        #expect(Set(notebook.tasks.map(\.info.title)) == ["Lire", "Payer", "Venue du Mac"])
    }

    @Test func anEditFindsATaskThatMoved() async throws {
        let notebook = try await notebook(["Lire", "Payer"]), item = try #require(notebook.tasks.last)
        _ = try notebook.folder.changeTasks { $0 = [TaskLine(text: "Payer 📅 2026-12-30", done: false)] }
        await notebook.edit(item) { $0.priority = .high }
        #expect(notebook.tasks.map(\.line.text) == ["Payer ⏫"])
    }

    @Test func onlyMissingBoxesAreOffered() async throws {
        let notebook = try await notebook(["Lire le contrat ⏫"])
        #expect(notebook.missing(from: "# Point\n- [ ] Lire le contrat\n- [x] Fini\n- [ ] **Appeler** Zoé") == ["Appeler Zoé"])
    }

    @Test func alarmsAreTheNextOnesOnly() async throws {
        let notebook = try await notebook(["Passée ⏰ 09:00 📅 2026-12-22", "Sans heure 📅 2026-12-23", "Demain ⏰ 14:00 #lumen 📅 2026-12-23", "Bientôt ⏰ 11:00 📅 2026-12-22"])
        let alarms = TaskAlarms.plan(notebook.tasks, projects: [ProjectTag(name: "Atelier Lumen", tag: "lumen", color: "FF0000")], now: now)
        #expect(alarms.map(\.title) == ["Bientôt", "Demain"] && alarms.last?.detail.hasSuffix("Atelier Lumen") == true)
        #expect(alarms.first?.date == moment("2026-12-22", 11))
        let many = (1...90).map { TaskItem(line: TaskLine(text: "T\($0) ⏰ 14:00 📅 2027-01-0\($0 % 9 + 1)", done: false)) }
        #expect(TaskAlarms.plan(many, projects: [], now: now).count == 60)
    }

    @Test(arguments: [(TaskAnswer.hour, "Appeler ⏰ 11:00 📅 2026-12-22"), (.tomorrow, "Appeler ⏰ 09:00 📅 2026-12-23")])
    func aReminderIsPutOff(_ answer: TaskAnswer, _ expected: String) async throws {
        let line = "Appeler ⏰ 09:00 📅 2026-12-22", notebook = try await notebook([line])
        await TaskAlarms.answer(answer, line: line, in: notebook, now: now)
        #expect(notebook.tasks.map(\.line.text) == [expected])
    }

    @Test func aReminderMarksItsTaskDone() async throws {
        let line = "Appeler ⏰ 09:00 📅 2026-12-22", notebook = try await notebook([line, "Autre"])
        await TaskAlarms.answer(.done, line: line, in: notebook, now: now)
        #expect(notebook.tasks.filter(\.line.done).map(\.info.title) == ["Appeler"])
    }

    @Test func siriReadsTheLateAndTheDay() {
        let tasks = ["Payer 📅 2026-12-20", "Appeler Paul ⏰ 14:00 📅 2026-12-22", "Plus tard 📅 2026-12-29"].map { TaskItem(line: TaskLine(text: $0, done: false)) }
        let said = TodayTasksIntent.spoken(tasks, now: now)
        #expect(said.contains("Appeler Paul") && said.contains("Payer") && !said.contains("Plus tard"))
    }

    @Test func anAnswerBecomesSteps() {
        var task = TaskInfo(title: "Refaire le site")
        task.tag = "site"
        #expect(TaskPrompt.steps(in: "- Lister les pages\n- Écrire les textes", of: task).map(\.text) == ["Lister les pages #site", "Écrire les textes #site"])
        #expect(TaskPrompt.steps(in: "- Refaire le site", of: task).isEmpty)
    }

    @Test(arguments: [("Appeler Paul demain.", "Appeler Paul demain"), ("Attendre...", "Attendre..."), (" Payer ", "Payer")])
    func aSpokenTaskLosesItsFinalDot(_ said: String, _ kept: String) { #expect(TaskEntry.spoken(said) == kept) }
}

