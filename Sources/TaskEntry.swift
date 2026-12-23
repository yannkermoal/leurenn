import Foundation

// Une tâche écrite comme on la dit : « Envoyer le devis demain à 14h #refonte !! ». Fichier commun au Mac et à l'iPhone.

/// Comprend l'échéance, l'heure, la répétition, la priorité et le projet, en français et en anglais, sans IA ni réseau.
/// Dans le doute, les mots restent dans le titre : « Préparer la réunion de lundi » n'a pas d'échéance.
struct TaskEntry: Equatable {
    enum Kind: Hashable { case day, time, repeats, priority, tag }

    /// Une partie reconnue, et les mots qui l'ont donnée.
    struct Piece: Equatable, Identifiable {
        let kind: Kind
        let phrase: String
        var id: Kind { kind }
    }

    private(set) var info: TaskInfo
    private(set) var pieces: [Piece] = []

    /// `ignoring` : ce que l'on a refusé d'un clic ; ces mots restent dans le titre.
    init(_ raw: String, ignoring: Set<Kind> = [], now: Date = Date(), monthFirst: Bool = Self.monthFirst) {
        let clean = raw.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        info = TaskInfo(text: clean)
        var reader = TaskReader(text: info.title, now: now, monthFirst: monthFirst)
        if info.tag == nil { reader.readTag() }
        if !ignoring.contains(.priority), info.priority == .normal { reader.readPriority() }
        if !ignoring.contains(.repeats), info.repeats == nil { reader.readRepeat() }
        if !ignoring.contains(.day), info.day == nil { reader.readDay() }
        if !ignoring.contains(.time), info.time == nil { reader.readTime() }
        let title = reader.title
        guard !title.isEmpty else { return }
        info.title = title
        info.tag = info.tag ?? reader.tag
        if let priority = reader.priority { info.priority = priority }
        info.repeats = info.repeats ?? reader.repeats
        // « ce soir » donne le jour et l'heure : on peut garder l'un sans l'autre.
        if !ignoring.contains(.time) { info.time = info.time ?? reader.time }
        info.day = info.day ?? reader.day ?? Self.firstDay(info, now: now)
        pieces = reader.pieces
        if let tag = info.tag, !pieces.contains(where: { $0.kind == .tag }) { pieces.append(Piece(kind: .tag, phrase: "#" + tag)) }
    }

    /// Ajoutée depuis une vue, la tâche y reste : la vue du jour donne le jour, celle d'un projet donne le projet.
    init(_ raw: String, ignoring: Set<Kind> = [], in filter: TaskFilter, now: Date = Date()) {
        self.init(raw, ignoring: ignoring, now: now)
        let today = TaskInfo.calendar.startOfDay(for: now)
        switch filter {
        case .all: break
        case .project(let tag): info.tag = info.tag ?? tag
        case .today: if !ignoring.contains(.day) { info.day = info.day ?? today }
        case .upcoming: if !ignoring.contains(.day) { info.day = info.day ?? TaskInfo.calendar.date(byAdding: .day, value: 1, to: today) }
        }
    }

    /// Un titre corrigé : seuls les mots ajoutés comptent. Ceux qui y étaient déjà avaient été laissés exprès.
    init(renaming old: TaskInfo, to raw: String, now: Date = Date()) {
        let known = Set(TaskEntry(old.title, now: now).pieces.map(\.kind))
        let new = TaskEntry(raw, ignoring: known, now: now)
        info = old
        pieces = new.pieces
        guard !new.info.title.isEmpty else { return }
        info.title = new.info.title
        for piece in new.pieces {
            switch piece.kind {
            case .day: info.day = new.info.day; if new.info.time != nil { info.time = new.info.time }
            case .time: info.time = new.info.time; info.day = info.day ?? new.info.day
            case .repeats: info.repeats = new.info.repeats; info.day = info.day ?? new.info.day; info.time = new.info.time ?? info.time
            case .priority: info.priority = new.info.priority
            case .tag: info.tag = new.info.tag
            }
        }
    }

    /// Une heure seule vaut pour aujourd'hui, ou demain si elle est passée ; une répétition commence aujourd'hui.
    private static func firstDay(_ info: TaskInfo, now: Date) -> Date? {
        guard info.time != nil || info.repeats != nil else { return nil }
        let calendar = TaskInfo.calendar
        var day = calendar.startOfDay(for: now), today = info
        today.day = day
        if let moment = today.moment, moment <= now { day = calendar.date(byAdding: .day, value: 1, to: day) ?? day }
        while info.repeats?.unit == .weekday, calendar.isDateInWeekend(day) { day = calendar.date(byAdding: .day, value: 1, to: day) ?? day }
        return day
    }

    /// Plusieurs lignes collées : une tâche par ligne, sans les puces.
    static func lines(_ raw: String) -> [String] {
        raw.components(separatedBy: .newlines).map { line in
            line.replacingOccurrences(of: #"^\s*(?:(?:[-*•+]|\d{1,3}[.)])\s+)?(?:\[[ xX]?\]\s+)?"#, with: "", options: .regularExpression)
                .trimmingCharacters(in: .whitespaces)
        }.filter { !$0.isEmpty }
    }

    /// Les cases à cocher d'un texte (post-it, compte rendu) dont le titre n'est pas encore dans la liste.
    static func missing(from text: String, known: [TaskInfo]) -> [String] {
        guard text.contains("[ ]") else { return [] }
        let known = Set(known.map(\.title))
        return TaskLine.parse(text).filter { !$0.done && !$0.text.isEmpty }.map { $0.text.replacingOccurrences(of: "**", with: "") }
            .filter { !known.contains(TaskEntry($0).info.title) }
    }

    /// Une tâche dictée : la transcription lui met le point d'une phrase.
    static func spoken(_ line: String) -> String {
        let line = line.trimmingCharacters(in: .whitespaces)
        return line.hasSuffix(".") && !line.hasSuffix("..") ? String(line.dropLast()) : line
    }

    /// « 12/24 » : le mois d'abord, seulement aux États-Unis.
    static var monthFirst: Bool { TaskInfo.locale.identifier.hasPrefix("en") && Locale.current.region?.identifier == "US" }
}

// MARK: - Lecture

private struct TaskReader {
    /// Le texte dont on retire ce qui est compris. Une marque garde la place d'une date : « demain matin ».
    private var text: String
    private let now: Date
    private let monthFirst: Bool
    private let calendar = TaskInfo.calendar
    private var today: Date { calendar.startOfDay(for: now) }

    private(set) var pieces: [TaskEntry.Piece] = []
    private(set) var tag: String?
    private(set) var priority: TaskInfo.Priority?
    private(set) var repeats: TaskInfo.Repeat?
    private(set) var day: Date?
    private(set) var time: Int?

    private static let mark = "\u{1}"

    init(text: String, now: Date, monthFirst: Bool) {
        self.text = text.replacingOccurrences(of: Self.mark, with: "").replacingOccurrences(of: "’", with: "'")
        self.now = now
        self.monthFirst = monthFirst
        original = text
    }

    private let original: String

    var title: String {
        guard !pieces.isEmpty else { return original }
        let moved = text.trimmingCharacters(in: .whitespaces).hasPrefix(Self.mark)
        var title = text.replacingOccurrences(of: Self.mark, with: " ")
            .replacingOccurrences(of: #"[(\[]\s*[)\]]"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #" (?=[,.)])"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet(charactersIn: " ,;–—-"))
        // « demain appeler Paul » → « Appeler Paul »
        if moved, let first = title.first { title = first.uppercased() + title.dropFirst() }
        return title
    }

    // MARK: Mots

    private static let weekdays = ["dimanche": 1, "lundi": 2, "mardi": 3, "mercredi": 4, "jeudi": 5, "vendredi": 6, "samedi": 7,
                                   "sunday": 1, "monday": 2, "tuesday": 3, "wednesday": 4, "thursday": 5, "friday": 6, "saturday": 7]
    private static let months = ["janvier": 1, "janv": 1, "février": 2, "fevrier": 2, "févr": 2, "fév": 2, "mars": 3, "avril": 4, "avr": 4, "mai": 5,
                                 "juin": 6, "juillet": 7, "juil": 7, "août": 8, "aout": 8, "septembre": 9, "sept": 9, "octobre": 10, "oct": 10,
                                 "novembre": 11, "nov": 11, "décembre": 12, "decembre": 12, "déc": 12, "dec": 12]
    private static let englishMonths = ["january": 1, "jan": 1, "february": 2, "feb": 2, "march": 3, "april": 4, "apr": 4, "may": 5, "june": 6,
                                        "july": 7, "august": 8, "aug": 8, "september": 9, "sep": 9, "october": 10, "november": 11, "december": 12]
    private static let numbers = ["un": 1, "une": 1, "a": 1, "an": 1, "one": 1, "deux": 2, "two": 2, "trois": 3, "three": 3, "quatre": 4, "four": 4,
                                  "cinq": 5, "five": 5, "six": 6, "huit": 8, "dix": 10, "ten": 10, "quinze": 15]
    private static let parts = ["matin": 540, "morning": 540, "midi": 720, "noon": 720, "après-midi": 840, "apres-midi": 840, "aprem": 840,
                                "afternoon": 840, "soir": 1080, "evening": 1080, "night": 1200]

    private static func any(_ words: some Sequence<String>) -> String { "(?:" + words.sorted { $0.count > $1.count }.joined(separator: "|") + ")" }

    private static let weekday = any(weekdays.keys), month = any(Array(months.keys) + Array(englishMonths.keys)), number = #"(?:\d{1,2}|"# + any(numbers.keys) + ")"
    /// Début et fin de mot.
    private static let start = #"(?<![\p{L}\p{N}#/])"#, end = #"(?![\p{L}\p{N}])"#
    /// « la réunion de lundi », « lundi et jeudi » : le jour décrit la chose, ce n'est pas une échéance.
    private static let free = #"(?<!\bde )(?<!\bdu )(?<!\bdes )(?<!\bd')(?<!\bof )(?<!\bce )(?<!\bet )(?<!\bou )(?<!\bau )(?<!\band )(?<!\bor )(?<!\bblack )"#
    private static let intro = #"(?:(?:pour|avant|d'ici|dès|le|ce|before|by|on|due|for|until)\s+)"#
    /// Ce qui peut suivre « le 24 » sans en faire une quantité : la fin, une heure, un dièse, une priorité.
    private static let last = #"(?=\s*(?:$|[,;.)!#\x01]|(?:à|a|vers|at)\s|\d{1,2}\s?[h:]))"#

    private static var cache: [String: NSRegularExpression] = [:]
    private static let lock = NSLock()

    private static func regex(_ pattern: String) -> NSRegularExpression {
        lock.lock()
        defer { lock.unlock() }
        if let known = cache[pattern] { return known }
        let new = try! NSRegularExpression(pattern: pattern, options: .caseInsensitive)
        cache[pattern] = new
        return new
    }

    /// Retire les premiers mots reconnus et renvoie les groupes du motif, en minuscules.
    private mutating func take(_ pattern: String, _ kind: TaskEntry.Kind, last: Bool = false, where accepts: ([String]) -> Bool = { _ in true }) -> [String]? {
        let whole = NSRange(text.startIndex..., in: text)
        let matches = Self.regex(pattern).matches(in: text, range: whole)
        for match in last ? matches.reversed() : matches {
            let groups = (0..<match.numberOfRanges).map { i in Range(match.range(at: i), in: text).map { text[$0].lowercased() } ?? "" }
            guard accepts(groups), let range = Range(match.range, in: text) else { continue }
            let phrase = text[range].replacingOccurrences(of: Self.mark, with: "").trimmingCharacters(in: .whitespaces)
            text.replaceSubrange(range, with: Self.mark)
            pieces.append(.init(kind: kind, phrase: phrase))
            return groups
        }
        return nil
    }

    private static func count(_ word: String) -> Int { Int(word) ?? numbers[word] ?? 1 }
    private func add(_ n: Int, _ unit: Calendar.Component) -> Date { calendar.date(byAdding: unit, value: n, to: today) ?? today }

    // MARK: Projet et priorité

    mutating func readTag() {
        guard let found = take(#"(?<!\S)#([\p{L}\p{N}_/-]*\p{L}[\p{L}\p{N}_/-]*)(?=$|[\s,;.])"#, .tag, last: true) else { return }
        // Écrit comme l'utilisateur l'a tapé.
        tag = pieces.last.map { String($0.phrase.dropFirst()) } ?? found[1]
    }

    /// « !! » : haute. « !1 », « !2 », « !3 » : haute, moyenne, basse. Un seul « ! » est de la ponctuation.
    mutating func readPriority() {
        guard let found = take(#"(?<!\S)(!{2,3}|![123])(?!\S)"#, .priority) else { return }
        priority = found[1] == "!2" ? .medium : found[1] == "!3" ? .low : .high
    }

    // MARK: Répétition

    mutating func readRepeat() {
        let every = Self.start + #"(?:tous les|toutes les|chaque|every)\s+"#
        if let found = take(every + "(" + Self.weekday + ")s?" + Self.end, .repeats) {
            repeats = .init(.week)
            day = following(Self.weekdays[found[1]] ?? 2, includingToday: true)
        } else if take(every + #"(?:jours? ouvr[ée]s?|weekday)"# + Self.end, .repeats) != nil {
            repeats = .init(.weekday)
        } else if let found = take(every + #"(matin|midi|soir|morning|evening|night)s?"# + Self.end, .repeats) {
            repeats = .init(.day)
            time = Self.parts[found[1]]
        } else if let found = take(every + "(?:(" + Self.number + #")\s+)?(jour|semaine|mois|an|année|day|week|month|year)s?"# + Self.end, .repeats) {
            let unit: TaskInfo.Repeat.Unit
            switch found[2] {
            case "jour", "day": unit = .day
            case "semaine", "week": unit = .week
            case "mois", "month": unit = .month
            default: unit = .year
            }
            repeats = .init(unit, count: found[1].isEmpty ? 1 : Self.count(found[1]))
        }
    }

    // MARK: Jour

    private func following(_ weekday: Int, includingToday: Bool = false) -> Date {
        let gap = (weekday - calendar.component(.weekday, from: today) + 7) % 7
        return add(gap == 0 && !includingToday ? 7 : gap, .day)
    }

    /// Le jour demandé, cette année ou la prochaine s'il est passé.
    private func upcoming(day: Int, month: Int, year: String = "") -> Date? {
        if var year = Int(year) {
            if year < 100 { year += 2000 }
            return TaskInfo.date(year: year, month: month, day: day)
        }
        let year = calendar.component(.year, from: today)
        guard let date = TaskInfo.date(year: year, month: month, day: day) else { return TaskInfo.date(year: year + 1, month: month, day: day) }
        return date < today ? TaskInfo.date(year: year + 1, month: month, day: day) : date
    }

    /// Le prochain 24, ce mois-ci ou l'un des suivants (le 31 n'existe pas toujours).
    private func upcoming(day: Int) -> Date? {
        let now = calendar.dateComponents([.year, .month], from: today)
        for n in 0..<12 {
            let month = (now.month ?? 1) - 1 + n
            if let date = TaskInfo.date(year: (now.year ?? 2000) + month / 12, month: month % 12 + 1, day: day), date >= today { return date }
        }
        return nil
    }

    mutating func readDay() {
        guard day == nil else { return }
        let s = Self.start + Self.free, intro = Self.intro + "*", e = Self.end
        let named = "(?:" + Self.weekday + #",?\s+)?"#
        let monthNumber = { (name: String) in Self.months[name] ?? Self.englishMonths[name] ?? 0 }

        if let f = take(s + intro + #"(\d{4})-(\d{2})-(\d{2})"# + e, .day, where: { TaskInfo.date(year: Int($0[1])!, month: Int($0[2])!, day: Int($0[3])!) != nil }) {
            day = TaskInfo.date(year: Int(f[1])!, month: Int(f[2])!, day: Int(f[3])!)
            return
        }
        // « jeudi 24 décembre », « 1er janvier 2027 », « 24 December »
        let written = { (r: TaskReader, f: [String]) in r.upcoming(day: Int(f[1]) ?? 0, month: monthNumber(f[2]), year: f[3]) }
        var copy = self
        if let f = copy.take(s + intro + named + "(?:le\\s+)?" + #"(\d{1,2})(?:er|st|nd|rd|th)?\s+(?:of\s+)?("# + Self.month + #")\b\.?(?:\s+(\d{4}))?"# + e, .day),
           let date = written(self, f) {
            self = copy
            day = date
            return
        }
        copy = self
        if let f = copy.take(s + intro + named + "(" + Self.any(Self.englishMonths.keys) + #")\.?\s+(\d{1,2})(?:st|nd|rd|th)?(?:,?\s+(\d{4}))?(?!\s?[h:])"# + e, .day),
           let date = upcoming(day: Int(f[2]) ?? 0, month: monthNumber(f[1]), year: f[3]) {
            self = copy
            day = date
            return
        }
        // « 24/12 » : introduit par « le », « avant »… ou en fin de phrase. « 1/2 journée » reste une quantité.
        let slashes = named + #"(\d{1,2})/(\d{1,2})(?:/(\d{4}|\d{2}))?"#
        for pattern in [s + Self.intro + "+" + slashes + e, s + slashes + e + Self.last] {
            copy = self
            guard let f = copy.take(pattern, .day), let a = Int(f[1]), let b = Int(f[2]) else { continue }
            let isMonthFirst = a <= 12 && (b > 12 || monthFirst)
            guard let date = upcoming(day: isMonthFirst ? b : a, month: isMonthFirst ? a : b, year: f[3]) else { continue }
            self = copy
            day = date
            return
        }
        // « jeudi 24 », « le 24 »
        for pattern in [s + intro + Self.weekday + #"\s+(\d{1,2})"# + e + #"(?!\s?[h:€%/])"#, s + #"(?:(?:pour|avant|d'ici)\s+)?le\s+(\d{1,2})(?:er)?"# + e + Self.last] {
            copy = self
            guard let f = copy.take(pattern, .day), let number = Int(f[1]), let date = upcoming(day: number) else { continue }
            self = copy
            day = date
            return
        }
        if let f = take(s + #"(?:ce|cet|this)\s+(matin|midi|après-midi|apres-midi|aprem|soir|morning|afternoon|evening)"# + e, .day) {
            day = today
            time = Self.parts[f[1]]
            return
        }
        if take(s + "tonight" + e, .day) != nil {
            day = today
            time = 1200
            return
        }
        if let f = take(s + intro + "(?:l')?" + #"(aujourd'hui|après[- ]demain|apres[- ]demain|demain|the day after tomorrow|day after tomorrow|today|tomorrow)(?!'s)"# + e, .day) {
            day = add(["aujourd'hui", "today"].contains(f[1]) ? 0 : ["demain", "tomorrow"].contains(f[1]) ? 1 : 2, .day)
            return
        }
        // « dans 3 jours », « in two weeks », « dans 30 min »
        if let f = take(s + #"(?:dans|d'ici|in|within)\s+("# + Self.number + #")\s*(jours?|semaines?|mois|ans?|days?|weeks?|months?|years?)"# + e, .day) {
            let n = Self.count(f[1])
            switch f[2].prefix(2) {
            case "jo", "da": day = add(n, .day)
            case "se", "we": day = add(7 * n, .day)
            case "mo": day = add(n, .month)
            default: day = add(n, .year)
            }
            return
        }
        if let f = take(s + #"(?:dans|in)\s+("# + Self.number + #")\s*(h|heures?|hours?|min|mins|minutes?)"# + e, .day) {
            let moment = now.addingTimeInterval(Double(Self.count(f[1])) * (f[2].hasPrefix("h") ? 3600 : 60))
            let c = calendar.dateComponents([.hour, .minute], from: moment)
            day = calendar.startOfDay(for: moment)
            time = (c.hour ?? 0) * 60 + (c.minute ?? 0)
            return
        }
        if take(s + #"(?:pour\s+|avant\s+|by\s+)?(?:(?:à la |en |the )?(?:fin de (?:la )?semaine|end of (?:the )?week))"# + e, .day) != nil {
            day = following(6, includingToday: true)
            return
        }
        if take(s + #"(?:pour\s+|avant\s+|by\s+)?(?:(?:à la |en |the )?(?:fin (?:du|de) mois|end of (?:the )?month))"# + e, .day) != nil {
            let next = calendar.dateInterval(of: .month, for: today)?.end ?? today
            day = calendar.date(byAdding: .day, value: -1, to: next)
            return
        }
        if take(s + #"(?:(?:pour|avant|d'ici|by|before)\s+)?(?:la semaine prochaine|next week)"# + e, .day) != nil { day = following(2); return }
        if take(s + #"(?:(?:pour|avant|d'ici|by|before)\s+)?(?:le mois prochain|next month)"# + e, .day) != nil {
            day = calendar.dateInterval(of: .month, for: today)?.end
            return
        }
        if take(s + #"(?:(?:pour|avant)\s+)?(?:ce week-?end|this weekend)"# + e, .day) != nil { day = following(7, includingToday: true); return }
        let several = #"(?!\s*(?:,|et|ou|au|and|or|to|-)\s*"# + Self.weekday + ")"
        if let f = take(s + intro + #"(?:next\s+|this\s+)?("# + Self.weekday + #")(?:\s+prochain)?(?!'s|\s+(?:gras|saint))"# + several + e, .day) {
            day = following(Self.weekdays[f[1]] ?? 2)
        }
    }

    // MARK: Heure

    mutating func readTime() {
        guard time == nil else { return }
        let m = Self.mark, s = Self.start, e = Self.end
        // « demain matin »
        if let f = take(m + #"\s*(?:au\s+|dans la\s+|in the\s+|at\s+|à\s+)?(matin|midi|après-midi|apres-midi|aprem|soir|morning|noon|afternoon|evening|night)"# + e, .time) {
            time = Self.parts[f[1]]
            return
        }
        func minutes(_ hour: String, _ minute: String, _ half: String = "") -> Int? {
            guard var h = Int(hour) else { return nil }
            if !half.isEmpty {
                guard (1...12).contains(h) else { return nil }
                h = h % 12 + (half == "pm" ? 12 : 0)
            }
            let m = Int(minute) ?? 0
            return (0..<24).contains(h) && (0..<60).contains(m) ? h * 60 + m : nil
        }
        // « de 14h à 15h » : le début.
        if let f = take(s + #"(?:de|entre|from|between)\s+(\d{1,2})\s?(?:h|:)\s?([0-5]\d)?\s*(?:à|et|to|and|-|–)\s*\d{1,2}\s?(?:h|:)\s?(?:[0-5]\d)?"# + e, .time,
                        where: { minutes($0[1], $0[2]) != nil }) {
            time = minutes(f[1], f[2])
            return
        }
        let range = #"(?:\s?[-–]\s?\d{1,2}\s?[h:](?:\s?[0-5]\d)?)?"#
        let clock = #"(\d{1,2})(?:\s?h(?:\s?([0-5]\d))?|:([0-5]\d))"# + range + e + #"(?!\s?[ap]m\b)"#
        let half = #"(\d{1,2})(?::([0-5]\d))?\s?(am|pm)"# + e
        // Introduite (« à 5h »), ou juste après le jour (« demain 5h »).
        let led = "(?:" + s + #"(?:à|a|vers|dès|at|around|by|pour)\s+|@\s?|"# + m + #"\s*)"#
        if let f = take(led + clock, .time, where: { minutes($0[1], $0[2] + $0[3]) != nil }) { time = minutes(f[1], f[2] + f[3]); return }
        if let f = take(led + half, .time, where: { minutes($0[1], $0[2], $0[3]) != nil }) { time = minutes(f[1], f[2], f[3]); return }
        if take(s + #"(?:à|at)\s+(?:midi|noon)"# + e, .time) != nil { time = 720; return }
        // Seule : une vraie heure de la journée. « Bloquer 2h » et « 8h de travail » sont des durées.
        let alone = s + #"(?<!\bde )(?<!\bd')(?<!\ben )(?<!\bpendant )(?<!\bfor )"#
        if let f = take(alone + clock + #"(?!\s+(?:de|d'|of)\b)"#, .time, where: { minutes($0[1], $0[2] + $0[3]).map { $0 >= 420 } == true }) {
            time = minutes(f[1], f[2] + f[3])
            return
        }
        if let f = take(alone + half, .time, where: { minutes($0[1], $0[2], $0[3]) != nil }) { time = minutes(f[1], f[2], f[3]) }
    }
}
