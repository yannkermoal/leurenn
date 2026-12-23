import Foundation

// Ce que dit une tâche : échéance, priorité, projet, répétition. Fichier commun au Mac, à l'iPhone et à son widget.
//
// Tout tient sur la ligne de « Tâches.md », avec les signes qu'Obsidian (module Tasks) lit déjà :
//   - [ ] Envoyer le devis ⏰ 14:30 #refonte-site ⏫ 🔁 every week 📅 2026-12-24
// Un éditeur de texte ou une version plus ancienne de l'app montre donc une ligne lisible, et rien n'est rangé ailleurs.

struct TaskInfo: Equatable {
    enum Priority: Int, CaseIterable, Comparable {
        case high, medium, normal, low

        static func < (a: Priority, b: Priority) -> Bool { a.rawValue < b.rawValue }

        fileprivate var sign: String? {
            switch self {
            case .high: return "⏫"
            case .medium: return "🔼"
            case .normal: return nil
            case .low: return "🔽"
            }
        }

        var label: String {
            switch self {
            case .high: return String(localized: "Priorité haute")
            case .medium: return String(localized: "Priorité moyenne")
            case .normal: return String(localized: "Sans priorité")
            case .low: return String(localized: "Priorité basse")
            }
        }

        /// À côté d'un drapeau, qui dit déjà « priorité ».
        var short: String {
            switch self {
            case .high: return String(localized: "Haute")
            case .medium: return String(localized: "Moyenne")
            case .normal: return String(localized: "Aucune")
            case .low: return String(localized: "Basse")
            }
        }
    }

    struct Repeat: Hashable {
        enum Unit: String, CaseIterable { case day, weekday, week, month, year }

        var unit: Unit
        var count = 1

        init(_ unit: Unit, count: Int = 1) {
            self.unit = unit
            self.count = max(1, count)
        }

        /// « every week », « every 2 weeks » : la règle telle qu'Obsidian l'écrit. nil si on ne sait pas la suivre.
        init?(rule: String) {
            let words = rule.lowercased().split(separator: " ")
            guard words.count == 2 || words.count == 3, words[0] == "every", let last = words.last else { return nil }
            let count = words.count == 3 ? Int(words[1]) ?? 0 : 1
            guard (1...99).contains(count), let unit = Unit(rawValue: String(last.hasSuffix("s") ? last.dropLast() : last)),
                  unit != .weekday || count == 1 else { return nil }
            self.init(unit, count: count)
        }

        fileprivate var rule: String { count == 1 ? "every \(unit.rawValue)" : "every \(count) \(unit.rawValue)s" }

        var label: String {
            switch (unit, count) {
            case (.day, 1): return String(localized: "Tous les jours")
            case (.weekday, _): return String(localized: "Du lundi au vendredi")
            case (.week, 1): return String(localized: "Toutes les semaines")
            case (.month, 1): return String(localized: "Tous les mois")
            case (.year, 1): return String(localized: "Tous les ans")
            case (.day, _): return String(localized: "Tous les \(count) jours")
            case (.week, _): return String(localized: "Toutes les \(count) semaines")
            case (.month, _): return String(localized: "Tous les \(count) mois")
            case (.year, _): return String(localized: "Tous les \(count) ans")
            }
        }

        /// La prochaine fois après `day`, jamais dans le passé : une tâche en retard de trois semaines n'en crée pas trois.
        func next(after day: Date, now: Date = Date()) -> Date {
            let calendar = TaskInfo.calendar, today = calendar.startOfDay(for: now)
            let component: Calendar.Component = unit == .month ? .month : unit == .year ? .year : .day
            let step = unit == .week ? 7 * count : count
            for n in 1...4000 {
                // Compté depuis le départ : le 31 janvier donne le 28 février, puis bien le 31 mars.
                guard let next = calendar.date(byAdding: component, value: step * n, to: day) else { break }
                if next >= today, unit != .weekday || !calendar.isDateInWeekend(next) { return next }
            }
            return today
        }
    }

    var title: String
    /// Nom court du projet, sans le dièse : « refonte-site ».
    var tag: String?
    var priority = Priority.normal
    /// Échéance, à minuit.
    var day: Date?
    /// Heure de l'échéance, en minutes depuis minuit.
    var time: Int?
    var repeats: Repeat?
    var doneOn: Date?

    // MARK: Ligne de texte

    init(title: String) { self.title = title }

    init(text: String) {
        let words = text.split(whereSeparator: \.isWhitespace).map(String.init)
        var kept: [String] = [], i = 0
        title = ""
        while i < words.count {
            let word = words[i], (sign, rest) = Self.sign(word)
            let attached = !rest.isEmpty, value = attached ? rest : i + 1 < words.count ? words[i + 1] : ""
            var used = 0
            switch sign {
            case "📅", "📆", "🗓":
                if day == nil, let date = Self.date(value) { day = date; used = attached ? 1 : 2 }
            case "✅":
                if doneOn == nil, let date = Self.date(value) { doneOn = date; used = attached ? 1 : 2 }
            case "⏰":
                if time == nil, let minutes = Self.minutes(value) { time = minutes; used = attached ? 1 : 2 }
            case "🔺", "⏫", "🔼", "🔽", "⏬":
                if !attached { priority = sign == "🔼" ? .medium : sign == "🔽" || sign == "⏬" ? .low : .high; used = 1 }
            case "🔁":
                guard repeats == nil, !attached else { break }
                for length in [3, 2] where used == 0 && i + length < words.count {
                    if let rule = Repeat(rule: words[(i + 1)...(i + length)].joined(separator: " ")) { repeats = rule; used = length + 1 }
                }
            default: break
            }
            if used == 0 { kept.append(word) }
            i += max(1, used)
        }
        // Le dernier mot-dièse est le projet ; les autres restent dans le titre.
        if let index = kept.lastIndex(where: { Self.tag(in: $0) != nil }) { tag = Self.tag(in: kept.remove(at: index)) }
        title = kept.joined(separator: " ")
        if title.isEmpty { self = TaskInfo(title: text.trimmingCharacters(in: .whitespaces)) }
    }

    /// La ligne à écrire. L'heure passe devant : Obsidian lit ses propres signes depuis la fin et s'arrête au premier inconnu.
    var text: String {
        var parts = [title]
        if let time { parts.append("⏰ " + String(format: "%02d:%02d", time / 60, time % 60)) }
        if let tag { parts.append("#" + tag) }
        if let sign = priority.sign { parts.append(sign) }
        if let repeats { parts.append("🔁 " + repeats.rule) }
        if let day { parts.append("📅 " + Self.iso(day)) }
        if let doneOn { parts.append("✅ " + Self.iso(doneOn)) }
        return parts.filter { !$0.isEmpty }.joined(separator: " ")
    }

    /// Le signe en tête d'un mot (sans le sélecteur d'emoji que certains claviers ajoutent), et ce qui y est collé.
    private static func sign(_ word: String) -> (String, String) {
        guard let first = word.first, let scalar = first.unicodeScalars.first, scalar.value > 0x2000 else { return ("", "") }
        return (String(scalar), String(word.dropFirst()))
    }

    private static func date(_ iso: String) -> Date? {
        let parts = iso.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 3, parts[0].count == 4, let y = Int(parts[0]), let m = Int(parts[1]), let d = Int(parts[2]) else { return nil }
        return date(year: y, month: m, day: d)
    }

    /// nil si ce jour n'existe pas (31 février).
    static func date(year: Int, month: Int, day: Int) -> Date? {
        let wanted = DateComponents(year: year, month: month, day: day)
        guard let date = calendar.date(from: wanted), calendar.dateComponents([.year, .month, .day], from: date) == wanted else { return nil }
        return date
    }

    static func iso(_ date: Date) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    private static func minutes(_ clock: String) -> Int? {
        let parts = clock.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 2, let h = Int(parts[0]), let m = Int(parts[1]), (0..<24).contains(h), (0..<60).contains(m) else { return nil }
        return h * 60 + m
    }

    // MARK: Projet

    /// « #refonte-site » → « refonte-site ». Il faut une lettre : « #3 » n'est pas un projet.
    static func tag(in word: String) -> String? {
        guard word.hasPrefix("#") else { return nil }
        let name = word.dropFirst()
        guard name.contains(where: \.isLetter), name.allSatisfy({ $0.isLetter || $0.isNumber || "-_/".contains($0) }) else { return nil }
        return String(name)
    }

    /// « Refonte site » → « refonte-site ».
    static func tag(for name: String) -> String {
        name.lowercased().split { !$0.isLetter && !$0.isNumber }.joined(separator: "-")
    }

    /// Même projet, aux accents, aux majuscules et aux tirets près.
    static func sameTag(_ a: String?, _ b: String?) -> Bool {
        guard let a, let b else { return a == nil && b == nil }
        return tag(for: a.folding(options: .diacriticInsensitive, locale: nil)) == tag(for: b.folding(options: .diacriticInsensitive, locale: nil))
    }

    // MARK: Dates

    static var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.firstWeekday = 2
        return calendar
    }

    /// Le moment précis, pour une tâche qui a une heure.
    var moment: Date? {
        guard let day, let time else { return nil }
        return Self.calendar.date(bySettingHour: time / 60, minute: time % 60, second: 0, of: day)
    }

    func isLate(now: Date = Date()) -> Bool {
        guard let day else { return false }
        return (moment ?? Self.calendar.date(byAdding: .day, value: 1, to: day) ?? day) < now
    }

    /// Langue des dates : celle de l'app.
    static let locale = Locale(identifier: Bundle.main.preferredLocalizations.first?.hasPrefix("en") == true ? "en_US" : "fr_FR")

    /// « Aujourd'hui », « Demain », « Jeudi », « 24 déc. »
    static func label(_ day: Date, now: Date = Date()) -> String {
        let calendar = calendar, today = calendar.startOfDay(for: now)
        let offset = calendar.dateComponents([.day], from: today, to: calendar.startOfDay(for: day)).day ?? 0
        switch offset {
        case 0: return String(localized: "Aujourd'hui")
        case 1: return String(localized: "Demain")
        case -1: return String(localized: "Hier")
        case 2...6: return day.formatted(.dateTime.weekday(.wide).locale(locale)).localizedCapitalized
        default:
            let style = Date.FormatStyle.dateTime.day().month(.abbreviated).locale(locale)
            return day.formatted(calendar.component(.year, from: day) == calendar.component(.year, from: now) ? style : style.year())
        }
    }

    /// « 14:30 », ou « 2:30 PM » en anglais.
    static func clock(_ minutes: Int) -> String {
        let date = calendar.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: Date(timeIntervalSinceReferenceDate: 43_200)) ?? Date()
        return date.formatted(.dateTime.hour().minute().locale(locale))
    }

    /// « Demain à 14:30 ». Sous le titre « Aujourd'hui » ou « Demain » d'une liste, l'heure suffit.
    func when(now: Date = Date(), under group: TaskGroup? = nil) -> String? {
        guard let day else { return nil }
        if group == .today || group == .tomorrow, TaskGroup(self, done: false, now: now) == group { return time.map(Self.clock) }
        let label = Self.label(day, now: now)
        return time.map { String(localized: "\(label) à \(Self.clock($0))") } ?? label
    }
}

// MARK: - Cocher

extension TaskLine {
    var info: TaskInfo { TaskInfo(text: text) }
}

extension [TaskLine] {
    /// Coche une tâche, ou la rouvre. Une tâche qui se répète laisse aussitôt la place à la prochaine.
    mutating func toggle(at index: Int, now: Date = Date()) {
        guard indices.contains(index) else { return }
        var info = self[index].info
        if self[index].done {
            // Cochée par erreur : la prochaine fois créée au passage n'a plus lieu d'être.
            if let next = Self.next(info, now: info.doneOn ?? now), let twin = firstIndex(where: { !$0.done && $0.info == next }) {
                info.doneOn = nil
                self[index] = TaskLine(text: info.text, done: false)
                remove(at: twin)
                return
            }
            info.doneOn = nil
            self[index] = TaskLine(text: info.text, done: false)
        } else {
            let next = Self.next(info, now: now)
            info.doneOn = TaskInfo.calendar.startOfDay(for: now)
            self[index] = TaskLine(text: info.text, done: true)
            if let next { insert(TaskLine(text: next.text, done: false), at: index) }
        }
    }

    private static func next(_ info: TaskInfo, now: Date) -> TaskInfo? {
        guard let rule = info.repeats else { return nil }
        var next = info
        next.doneOn = nil
        next.day = rule.next(after: info.day ?? TaskInfo.calendar.startOfDay(for: now), now: now)
        return next
    }
}

// MARK: - Répondre à un rappel

/// Ce que propose la notification d'une tâche, sur le Mac comme sur l'iPhone.
enum TaskAnswer: String, CaseIterable {
    case done, hour, tomorrow

    var title: String {
        switch self {
        case .done: return String(localized: "Marquer comme faite")
        case .hour: return String(localized: "Dans une heure")
        case .tomorrow: return String(localized: "Demain")
        }
    }

    /// La tâche reportée. nil : elle est faite.
    func moved(_ info: TaskInfo, now: Date = Date()) -> TaskInfo? {
        let calendar = TaskInfo.calendar
        var info = info
        switch self {
        case .done: return nil
        case .tomorrow: info.day = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now))
        case .hour:
            let later = now.addingTimeInterval(3600), time = calendar.dateComponents([.hour, .minute], from: later)
            info.day = calendar.startOfDay(for: later)
            info.time = (time.hour ?? 0) * 60 + (time.minute ?? 0)
        }
        return info
    }
}

// MARK: - Ranger

/// Les parties de la liste, de la plus pressée à la plus lointaine.
enum TaskGroup: Int, CaseIterable, Identifiable {
    case late, today, tomorrow, week, later, undated, done

    var id: Int { rawValue }

    var title: String {
        switch self {
        case .late: return String(localized: "En retard")
        case .today: return String(localized: "Aujourd'hui")
        case .tomorrow: return String(localized: "Demain")
        case .week: return String(localized: "7 prochains jours")
        case .later: return String(localized: "Plus tard")
        case .undated: return String(localized: "Sans date")
        case .done: return String(localized: "Faites")
        }
    }

    init(_ info: TaskInfo, done: Bool, now: Date = Date()) {
        guard !done else { self = .done; return }
        guard let day = info.day else { self = .undated; return }
        let calendar = TaskInfo.calendar
        switch calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: day).day ?? 0 {
        case ..<0: self = .late
        case 0: self = .today
        case 1: self = .tomorrow
        case 2...7: self = .week
        default: self = .later
        }
    }
}

enum TaskFilter: Hashable {
    case all, today, upcoming, project(String)

    func accepts(_ info: TaskInfo, _ group: TaskGroup, now: Date = Date()) -> Bool {
        switch self {
        case .all: return true
        case .today: return group == .late || group == .today || group == .done && info.doneOn.map { TaskInfo.calendar.isDate($0, inSameDayAs: now) } == true
        case .upcoming: return [.tomorrow, .week, .later].contains(group)
        case .project(let tag): return TaskInfo.sameTag(info.tag, tag)
        }
    }
}

struct TaskSection<Item> {
    let group: TaskGroup
    let items: [Item]
}

enum TaskBoard {
    /// Range des tâches par échéance. Dans une partie : le jour, l'heure, la priorité, puis l'ordre du fichier.
    static func sections<Item>(_ items: [Item], filter: TaskFilter = .all, now: Date = Date(),
                               line: (Item) -> (info: TaskInfo, done: Bool)) -> [TaskSection<Item>] {
        var groups: [TaskGroup: [(item: Item, info: TaskInfo, rank: Int)]] = [:]
        for (rank, item) in items.enumerated() {
            let (info, done) = line(item), group = TaskGroup(info, done: done, now: now)
            if filter.accepts(info, group, now: now) { groups[group, default: []].append((item, info, rank)) }
        }
        return TaskGroup.allCases.compactMap { group in
            guard let found = groups[group] else { return nil }
            let sorted = found.sorted { a, b in
                if group == .done {
                    let x = a.info.doneOn ?? .distantPast, y = b.info.doneOn ?? .distantPast
                    return x == y ? a.rank < b.rank : x > y
                }
                if a.info.day != b.info.day { return (a.info.day ?? .distantFuture) < (b.info.day ?? .distantFuture) }
                if a.info.time != b.info.time { return (a.info.time ?? 1440) < (b.info.time ?? 1440) }
                return a.info.priority == b.info.priority ? a.rank < b.rank : a.info.priority < b.info.priority
            }
            return TaskSection(group: group, items: sorted.map(\.item))
        }
    }

    /// Ce qui presse : en retard, et à faire aujourd'hui.
    static func due(_ lines: [TaskLine], now: Date = Date()) -> (late: Int, today: Int) {
        lines.reduce(into: (0, 0)) { count, line in
            switch TaskGroup(line.info, done: line.done, now: now) {
            case .late: count.0 += 1
            case .today: count.1 += 1
            default: break
            }
        }
    }
}
