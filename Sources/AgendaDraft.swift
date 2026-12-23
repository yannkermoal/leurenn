import AppKit
import EventKit

/// Un rendez-vous écrit en une ligne dans le lanceur : « déjeuner avec Paul jeudi 12 h 30 ». Rien n'est créé tant que
/// la ligne proposée n'est pas validée ; la date comprise s'y lit en entier.
struct AgendaDraft: Equatable {
    var title: String
    var start: Date
    var end: Date
    var allDay = false
    var place = ""

    static var enabled: Bool { UserDefaults.standard.object(forKey: "agendaCreates") as? Bool ?? true }

    // MARK: Lecture

    private static let days = ["dimanche": 1, "lundi": 2, "mardi": 3, "mercredi": 4, "jeudi": 5, "vendredi": 6, "samedi": 7,
                               "sunday": 1, "monday": 2, "tuesday": 3, "wednesday": 4, "thursday": 5, "friday": 6, "saturday": 7]
    private static let months = ["janvier": 1, "janv": 1, "février": 2, "fevrier": 2, "févr": 2, "mars": 3, "avril": 4, "mai": 5, "juin": 6, "juillet": 7, "juil": 7,
                                 "août": 8, "aout": 8, "septembre": 9, "sept": 9, "octobre": 10, "oct": 10, "novembre": 11, "nov": 11, "décembre": 12, "decembre": 12, "déc": 12,
                                 "january": 1, "jan": 1, "february": 2, "feb": 2, "march": 3, "mar": 3, "april": 4, "apr": 4, "may": 5, "june": 6, "jun": 6, "july": 7, "jul": 7,
                                 "august": 8, "aug": 8, "september": 9, "sep": 9, "october": 10, "november": 11, "december": 12, "dec": 12]
    private static func either(_ words: Dictionary<String, Int>.Keys) -> String { words.sorted { $0.count > $1.count }.joined(separator: "|") }
    private static let dayWord = either(days.keys), monthWord = either(months.keys)
    /// Une heure : « 12 h 30 », « 12h », « 14:30 », « 3 pm », « midi ».
    private static let hour = #"(\d{1,2})\s?h\s?(\d{2})?(?![a-zà-ÿ0-9])|(\d{1,2}):(\d{2})\s?(am|pm)?(?!\d)|(\d{1,2})\s?(am|pm)\b|\b(midi|noon|minuit|midnight)\b"#
    private static let hourGroups = 8

    private static var known: [String: NSRegularExpression] = [:]

    /// Retire du texte la première occurrence du motif et rend ses groupes (minuscules).
    private static func take(_ pattern: String, _ text: inout String) -> [String?]? {
        let regex: NSRegularExpression
        if let found = known[pattern] { regex = found } else {
            guard let made = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) else { return nil }
            known[pattern] = made
            regex = made
        }
        guard let m = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)), let whole = Range(m.range, in: text) else { return nil }
        let groups = (0..<m.numberOfRanges).map { Range(m.range(at: $0), in: text).map { text[$0].lowercased() } }
        text.replaceSubrange(whole, with: " \u{1} ")
        return groups
    }

    /// Minutes depuis minuit ; nil si ce n'est pas une heure possible.
    private static func minutes(_ g: ArraySlice<String?>) -> Int? {
        let g = Array(g)
        var h = 0, m = 0
        if let v = g[0] { h = Int(v)!; m = g[1].flatMap { Int($0) } ?? 0 }
        else if let v = g[2] { h = Int(v)!; m = Int(g[3]!)!; if let half = g[4] { guard (1...12).contains(h) else { return nil }; h = h % 12 + (half == "pm" ? 12 : 0) } }
        else if let v = g[5] { h = Int(v)!; guard (1...12).contains(h) else { return nil }; h = h % 12 + (g[6] == "pm" ? 12 : 0) }
        else if let v = g[7] { h = v == "midi" || v == "noon" ? 12 : 0 } else { return nil }
        return h < 24 && m < 60 ? h * 60 + m : nil
    }

    /// `monthFirst` : « 12/01 » se lit à l'américaine.
    static func parse(_ typed: String, now: Date = Date(), calendar: Calendar = .current, monthFirst: Bool = AppLanguage.isEnglish) -> AgendaDraft? {
        var text = " " + typed.trimmingCharacters(in: .whitespacesAndNewlines) + " "
        guard text.count > 8, text.count < 200, !text.contains("?") else { return nil }
        let today = calendar.startOfDay(for: now)
        // « ajoute un rdv… » : l'intention est claire, un jour ou une heure suffit.
        let explicit = take(#"^\s*(?:(?:ajoute[rz]?|cr[ée]e[rz]?|note[rz]?|planifie[rz]?|add|create|schedule|new|nouveau|nouvel)\s+)?(?:(?:un|une|a|an|le|mon)\s+)?(?:rdv|rendez-vous|[ée]v[ée]nement|event|appointment)\b(?:\s+(?:avec|with)\b)?"#, &text)
        let with = explicit?[0].map { $0.hasSuffix("avec") || $0.hasSuffix("with") } ?? false

        var place = ""
        if let at = text.range(of: " @ ") {
            place = text[at.upperBound...].trimmingCharacters(in: .whitespaces)
            text = String(text[..<at.lowerBound]) + " "
        }

        // Le jour.
        var day: Date?, evening: Int?
        func date(_ d: Int, _ m: Int, _ year: Int?) -> Date? {
            var y = year.map { $0 < 100 ? $0 + 2000 : $0 } ?? calendar.component(.year, from: now)
            func made() -> Date? {
                guard let date = calendar.date(from: DateComponents(year: y, month: m, day: d)), calendar.component(.day, from: date) == d,
                      calendar.component(.month, from: date) == m else { return nil }
                return date
            }
            guard let first = made() else { return nil }
            // Sans année, une date passée est celle de l'an prochain.
            if year == nil, first < today { y += 1; return made() }
            return first
        }
        let article = #"(?:\b(?:le|on|du|pour le)\s+)?"#
        if let g = take(article + "(?:(?:\(dayWord))\\s+)?\\b(\\d{1,2})(?:er)?\\s+(\(monthWord))\\b\\.?(?:\\s+(\\d{4}))?", &text) {
            day = date(Int(g[1]!)!, months[g[2]!] ?? 0, g[3].flatMap { Int($0) }); if day == nil { return nil }
        } else if let g = take(article + "(?:(?:\(dayWord)),?\\s+)?\\b(\(monthWord))\\.?\\s+(\\d{1,2})(?:st|nd|rd|th)?\\b(?!\\s?[h:])(?:,?\\s+(\\d{4}))?", &text) {
            day = date(Int(g[2]!)!, months[g[1]!] ?? 0, g[3].flatMap { Int($0) }); if day == nil { return nil }
        } else if let g = take(article + "(?:(?:\(dayWord))\\s+)?(?<![\\d/])(\\d{1,2})/(\\d{1,2})(?:/(\\d{2,4}))?(?![\\d/])", &text) {
            let (a, b) = (Int(g[1]!)!, Int(g[2]!)!)
            day = monthFirst ? date(b, a, g[3].flatMap { Int($0) }) : date(a, b, g[3].flatMap { Int($0) }); if day == nil { return nil }
        } else if take(#"\b(?:apr[eè]s[- ]demain|(?:the )?day after tomorrow)\b"#, &text) != nil {
            day = calendar.date(byAdding: .day, value: 2, to: today)
        } else if take(#"\b(?:demain|tomorrow)\b"#, &text) != nil {
            day = calendar.date(byAdding: .day, value: 1, to: today)
        } else if let g = take(#"\b(?:dans|in)\s+(\d{1,3})\s+(jours?|days?|semaines?|weeks?)\b"#, &text) {
            day = calendar.date(byAdding: .day, value: Int(g[1]!)! * (g[2]!.hasPrefix("s") || g[2]!.hasPrefix("w") ? 7 : 1), to: today)
        } else if let g = take("(?:\\b(ce|this|le|on|next)\\s+)?\\b(\(dayWord))\\b(?:\\s+(prochain|next))?", &text) {
            var ahead = (days[g[2]!]! - calendar.component(.weekday, from: now) + 7) % 7
            if ahead == 0, g[1] != "ce", g[1] != "this" { ahead = 7 }
            day = calendar.date(byAdding: .day, value: ahead, to: today)
        } else if take(#"\b(?:aujourd['’]hui|today)\b"#, &text) != nil {
            day = today
        }
        // Le moment de la journée, s'il n'y a pas d'heure.
        if let g = take(#"\b(?:(ce|cet|this)\s+)?(matin|morning|apr[eè]s[- ]midi|afternoon|soir|evening)\b"#, &text) {
            let word = g[2]!
            evening = word == "matin" || word == "morning" ? 9 * 60 : word == "soir" || word == "evening" ? 19 * 60 : 14 * 60
            if day == nil, g[1] != nil { day = today }
        } else if take(#"\b(?:tonight)\b"#, &text) != nil { evening = 19 * 60; day = day ?? today }

        // L'heure, ou une plage.
        let whole = take(#"\b(?:toute la journ[ée]e|all day)\b"#, &text) != nil
        var length: Int?
        if let g = take(#"\b(?:pendant|durant|dur[ée]e|for)\s+(?:(\d{1,2})\s?(?:h|heures?|hours?)\s?(\d{2})?|(\d{1,3})\s?(?:min|minutes?|mn))\b"#, &text) {
            length = g[3].flatMap { Int($0) } ?? (Int(g[1]!)! * 60 + (g[2].flatMap { Int($0) } ?? 0))
        }
        var from: Int?, to: Int?
        if let g = take("(?:\\b(?:de|from)\\s+)?(?:\(hour))\\s*(?:à|a|-|–|to|until|jusqu['’]?\\s?à)\\s*(?:\(hour))", &text) {
            guard let a = minutes(g[1...hourGroups]), let b = minutes(g[(hourGroups + 1)...(2 * hourGroups)]) else { return nil }
            from = a; to = b
        } else if let g = take("(?:(?:\\b(?:vers|at|around|from|d[eè]s)|(?<!\\S)à)\\s+)?(?:\(hour))", &text) {
            guard let a = minutes(g[1...hourGroups]) else { return nil }
            from = a
        } else if let g = take(#"\bat\s+(\d{1,2})\b(?!\s?\S*[/:])"#, &text), let h = Int(g[1]!), (1...12).contains(h) {
            // « at 3 » : l'après-midi jusqu'à 7 heures.
            from = (h < 8 ? h + 12 : h) * 60
        }
        let timed = from ?? evening
        guard (day != nil && (timed != nil || whole)) || (explicit != nil && (day != nil || timed != nil)) else { return nil }

        // Ce qui reste est le titre.
        var title = text.replacingOccurrences(of: "\u{1}", with: " ").replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet(charactersIn: " ,;:·-–"))
        while let r = title.range(of: #"(?i)(?:^|\s)(?:à|le|la|de|du|pour|vers|on|at|from|the)$"#, options: .regularExpression) { title.removeSubrange(r) }
        while let r = title.range(of: #"(?i)^(?:à|le|de|du|pour|for|on|at)\s+"#, options: .regularExpression) { title.removeSubrange(r) }
        title = title.trimmingCharacters(in: .whitespaces)
        guard title.filter(\.isLetter).count >= 2 else { return nil }
        if with { title = (AppLanguage.isEnglish ? "Meeting with " : "Rendez-vous avec ") + title }
        title = title.prefix(1).uppercased() + title.dropFirst()

        guard let timed, !whole else {
            let start = day ?? today
            return AgendaDraft(title: title, start: start, end: start, allDay: true, place: place)
        }
        func at(_ day: Date, _ minutes: Int) -> Date? { calendar.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: day) }
        guard var start = at(day ?? today, timed) else { return nil }
        // Une heure seule, déjà passée : demain.
        if day == nil, start <= now, let next = calendar.date(byAdding: .day, value: 1, to: today).flatMap({ at($0, timed) }) { start = next }
        var end = start.addingTimeInterval(Double(length ?? 60) * 60)
        if let to { end = start.addingTimeInterval(Double(to > timed ? to - timed : to + 1440 - timed) * 60) }
        return AgendaDraft(title: title, start: start, end: end, place: place)
    }

    // MARK: Affichage

    /// « jeudi 24 décembre, 12:30 – 13:30 · Lyon », avec l'année si ce n'est pas celle-ci.
    func when(now: Date = Date()) -> String {
        let locale = Locale(identifier: AppLanguage.isEnglish ? "en_US" : "fr_FR")
        var style = Date.FormatStyle.dateTime.weekday(.wide).day().month(.wide).locale(locale)
        if !Calendar.current.isDate(start, equalTo: now, toGranularity: .year) { style = style.year() }
        let hours = Date.FormatStyle.dateTime.hour().minute().locale(locale)
        let time = allDay ? String(localized: "Toute la journée") : "\(start.formatted(hours)) – \(end.formatted(hours))"
        return "\(start.formatted(style)), \(allDay ? time.lowercased() : time)" + (place.isEmpty ? "" : " · " + place)
    }
}

extension Agenda {
    /// Ajoute le rendez-vous au calendrier par défaut, après avoir demandé l'accès s'il le faut.
    func create(_ draft: AgendaDraft) {
        switch Self.access {
        case .granted: save(draft)
        case .unknown: ask { granted in granted ? self.save(draft) : self.refused() }
        case .denied: refused()
        }
    }

    private func refused() {
        Toast.show(icon: "calendar.badge.exclamationmark", title: String(localized: "Rendez-vous non créé"),
                   message: String(localized: "Touch Present n'a pas accès à vos calendriers"),
                   primary: (String(localized: "Ouvrir les réglages"), { Agenda.openPrivacySettings() }), autoHide: 10)
    }

    private func save(_ draft: AgendaDraft) {
        do {
            let event = try add(draft)
            Toast.show(icon: "calendar.badge.plus", title: String(localized: "« \(draft.title) » ajouté"), message: draft.when(),
                       primary: (String(localized: "Voir"), { Agenda.show(event) }),
                       secondary: (String(localized: "Annuler"), { [weak self] in
                           guard let self else { return }
                           let done = self.remove(event)
                           Toast.show(icon: "calendar.badge.minus", title: done ? String(localized: "Rendez-vous retiré") : String(localized: "Rendez-vous introuvable"), message: draft.title, autoHide: 3)
                       }), autoHide: 10)
        } catch {
            Toast.show(icon: "calendar.badge.exclamationmark", title: String(localized: "Rendez-vous non créé"), message: error.localizedDescription, autoHide: 8)
        }
    }
}
