import Foundation

// Le carnet partagé entre le Mac et l'iPhone, par la liaison chiffrée. Fichier commun aux deux apps.

/// Un post-it sans sa place à l'écran, propre à chaque Mac.
struct NoteCopy: Codable, Equatable {
    var text: String
    var color: String
}

/// Un projet du Mac, pour que l'iPhone montre son nom et sa couleur sur les tâches.
struct ProjectTag: Codable, Equatable, Hashable, Identifiable {
    var name: String
    /// « refonte-site », écrit #refonte-site sur la tâche.
    var tag: String
    /// « 6660FA »
    var color: String
    var id: String { tag }
}

/// Le carnet du Mac. Les post-it sont désignés par le nom de leur fichier.
struct NotebookPage: Codable, Equatable {
    /// Change si le Mac utilise un autre dossier : ce qui y manque n'a pas été supprimé.
    var folder: String
    /// Change avec le contenu.
    var revision: Int
    var notes: [String: NoteCopy]
    var dates: [String: Date] = [:]
    var tasks: [TaskLine]
    /// nil : un Mac plus ancien, qui ne les envoie pas.
    var projects: [ProjectTag]?
}

/// Ce que l'iPhone demande de changer sur le Mac. `expected` : ce qu'il y a vu. Si le Mac a changé entre-temps, il
/// refuse, et l'iPhone recommence avec la nouvelle version.
struct NotebookChange: Codable {
    struct Edit: Codable, Equatable {
        var name: String
        var expected: NoteCopy?
        /// nil : à supprimer.
        var new: NoteCopy?
    }
    struct Tasks: Codable, Equatable {
        var expected: [TaskLine]
        var new: [TaskLine]
    }

    var folder: String
    var notes: [Edit] = []
    var tasks: Tasks?
}

/// Le carnet tel que les deux appareils l'avaient en commun la dernière fois : dit qui a changé quoi depuis.
struct NoteLedger: Codable, Equatable {
    var folder: String
    var notes: [String: NoteCopy] = [:]
    var tasks: [TaskLine]?

    /// Retient ce qui est identique des deux côtés ; le reste garde son ancien point commun.
    mutating func settle(phone: [String: NoteCopy], tasks phoneTasks: [TaskLine], mac: NotebookPage) {
        for name in Set(notes.keys).union(phone.keys).union(mac.notes.keys) where phone[name] == mac.notes[name] {
            notes[name] = phone[name]
        }
        if phoneTasks == mac.tasks { tasks = phoneTasks }
    }
}

/// Décide ce que chaque appareil doit prendre à l'autre. Rien n'est jamais perdu : deux textes changés des deux côtés
/// deviennent deux post-it, et une modification l'emporte sur une suppression.
enum NoteSync {
    struct Plan: Equatable {
        /// À écrire sur l'iPhone (`new` nil : à supprimer).
        var phone: [NotebookChange.Edit] = []
        var mac: [NotebookChange.Edit] = []
        var phoneTasks: [TaskLine]?
        var macTasks: [TaskLine]?

        var isEmpty: Bool { phone.isEmpty && mac.isEmpty && phoneTasks == nil && macTasks == nil }
    }

    static func plan(ledger: NoteLedger?, phone: [String: NoteCopy], tasks: [TaskLine], mac: NotebookPage) -> Plan {
        // Un carnet entier qui disparaît d'un coup est un dossier absent, pas une série de suppressions.
        let known = ledger.flatMap { $0.folder == mac.folder && !($0.notes.count > 3 && (phone.isEmpty || mac.notes.isEmpty)) ? $0 : nil }
        var plan = Plan(), taken = Set(phone.keys).union(mac.notes.keys)
        for name in taken.union(known?.notes.keys.map { $0 } ?? []).sorted() {
            let before = known?.notes[name], mine = phone[name], theirs = mac.notes[name]
            func toPhone(_ copy: NoteCopy?) { if copy != mine { plan.phone.append(.init(name: name, expected: mine, new: copy)) } }
            func toMac(_ copy: NoteCopy?) { if copy != theirs { plan.mac.append(.init(name: name, expected: theirs, new: copy)) } }
            if mine == theirs { continue }
            if theirs == before { toMac(mine); continue }
            if mine == before { toPhone(theirs); continue }
            switch (mine, theirs) {
            case (nil, _): toPhone(theirs)
            case (_, nil): toMac(mine)
            case (let mine?, let theirs?):
                // La couleur suit celui qui l'a changée ; le texte aussi, s'il n'a changé que d'un côté.
                let color = mine.color == before?.color ? theirs.color : mine.color
                if mine.text == theirs.text || theirs.text == before?.text || mine.text == before?.text {
                    let merged = NoteCopy(text: mine.text == before?.text ? theirs.text : mine.text, color: color)
                    toPhone(merged)
                    toMac(merged)
                } else {
                    let copy = free(name, &taken)
                    toPhone(theirs)
                    plan.phone.append(.init(name: copy, expected: nil, new: mine))
                    plan.mac.append(.init(name: copy, expected: nil, new: mine))
                }
            }
        }
        let merged = merge(before: known?.tasks, phone: tasks, mac: mac.tasks)
        if merged != tasks { plan.phoneTasks = merged }
        if merged != mac.tasks { plan.macTasks = merged }
        return plan
    }

    /// « Post-it 2026-01-31 14.05.09 2.md »
    private static func free(_ name: String, _ taken: inout Set<String>) -> String {
        let base = (name as NSString).deletingPathExtension
        var n = 2
        while taken.contains("\(base) \(n).md") { n += 1 }
        taken.insert("\(base) \(n).md")
        return "\(base) \(n).md"
    }

    /// Les tâches ajoutées, cochées ou retirées de chaque côté. L'ordre est celui du Mac, les nouvelles de l'iPhone en tête.
    static func merge(before: [TaskLine]?, phone: [TaskLine], mac: [TaskLine]) -> [TaskLine] {
        let old = keyed(before ?? []), mine = keyed(phone), theirs = keyed(mac)
        let known = Dictionary(uniqueKeysWithValues: old), here = Dictionary(uniqueKeysWithValues: mine)
        let there = Set(theirs.map(\.0))
        // Absente du Mac mais connue avant : retirée là-bas, sauf si l'iPhone l'a changée depuis.
        let added = mine.filter { !there.contains($0.0) && known[$0.0] != $0.1 }.map(\.1)
        return added + theirs.compactMap { key, line in
            guard let own = here[key] else { return known[key] == line ? nil : line }
            if line == own || line == known[key] { return own }
            return own == known[key] ? line : combine(before: known[key], own, line)
        }
    }

    /// La même tâche changée des deux côtés : une date posée ici et une coche mise là-bas sont gardées toutes les deux.
    /// Si les deux ont touché à la même chose, le Mac l'emporte.
    private static func combine(before: TaskLine?, _ own: TaskLine, _ mac: TaskLine) -> TaskLine {
        let old = before?.info ?? TaskInfo(title: mac.info.title), mine = own.info
        var result = mac.info
        func pick<T: Equatable>(_ path: WritableKeyPath<TaskInfo, T>) {
            if result[keyPath: path] == old[keyPath: path] { result[keyPath: path] = mine[keyPath: path] }
        }
        pick(\.tag)
        pick(\.priority)
        pick(\.day)
        pick(\.time)
        pick(\.repeats)
        pick(\.doneOn)
        return TaskLine(text: result.text, done: mac.done == (before?.done ?? false) ? own.done : mac.done)
    }

    /// Une tâche se reconnaît à son titre : elle peut avoir reçu une date ou une priorité d'un côté. Deux tâches au même
    /// titre se distinguent par leur rang.
    private static func keyed(_ lines: [TaskLine]) -> [(String, TaskLine)] {
        var seen: [String: Int] = [:]
        return lines.map { line in
            let title = line.info.title
            seen[title, default: 0] += 1
            return ("\(seen[title]!) \(title)", line)
        }
    }
}
