import AppKit
import EventKit
import SwiftUI

/// Les rendez-vous des 7 prochains jours, lus dans l'app Calendrier (iCloud, Google, Exchange… s'ils y sont
/// ajoutés). L'app n'y écrit que les rendez-vous créés depuis le lanceur ; rien ne quitte le Mac.
final class Agenda {
    static let shared = Agenda()
    static let days = 7

    struct Event: Equatable {
        let id: String
        let title: String
        let start: Date
        let end: Date
        let allDay: Bool
        let calendar: String
        let color: NSColor
        let place: String
        /// Lien de la visio (Zoom, Meet, Teams…), s'il y en a un.
        let call: URL?
    }

    enum Access { case unknown, granted, denied }

    /// Remplace le calendrier dans les essais.
    static var override: (access: Access, events: [Event])?

    private let store = EKEventStore()
    private(set) var events: [Event] = []

    static var access: Access {
        if let override { return override.access }
        let status = EKEventStore.authorizationStatus(for: .event)
        if status == .notDetermined { return .unknown }
        if #available(macOS 14.0, *) { return status == .fullAccess ? .granted : .denied }
        return status == .authorized ? .granted : .denied
    }

    /// Demande l'accès : macOS affiche sa propre fenêtre.
    func ask(_ done: @escaping (Bool) -> Void) {
        let answer: (Bool, Error?) -> Void = { granted, _ in DispatchQueue.main.async { done(granted) } }
        if #available(macOS 14.0, *) { store.requestFullAccessToEvents(completion: answer) }
        else { store.requestAccess(to: .event, completion: answer) }
    }

    static func openPrivacySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars") { NSWorkspace.shared.open(url) }
    }

    /// Relit les rendez-vous hors du fil principal.
    func refresh(_ done: @escaping () -> Void) {
        guard Self.access == .granted else { events = []; done(); return }
        if let override = Self.override { events = override.events; done(); return }
        DispatchQueue.global(qos: .userInitiated).async {
            let now = Date()
            let end = Calendar.current.date(byAdding: .day, value: Self.days, to: Calendar.current.startOfDay(for: now)) ?? now
            let found = self.read(from: now, to: end)
            DispatchQueue.main.async { self.events = found; done() }
        }
    }

    /// Les rendez-vous d'une période, du premier au dernier (aucun sans accès au calendrier). Hors du fil principal.
    func read(from start: Date, to end: Date) -> [Event] {
        guard Self.access == .granted else { return [] }
        if let override = Self.override { return override.events.filter { $0.end > start && $0.start < end } }
        return store.events(matching: store.predicateForEvents(withStart: start, end: end, calendars: nil))
            .filter { $0.status != .canceled }
            .map { event in
                Event(id: event.eventIdentifier ?? UUID().uuidString, title: event.title ?? String(localized: "Sans titre"),
                      start: event.startDate, end: event.endDate, allDay: event.isAllDay, calendar: event.calendar?.title ?? "",
                      color: event.calendar?.color ?? .systemRed, place: event.location ?? "",
                      call: Self.call(in: [event.url?.absoluteString, event.location, event.notes].compactMap { $0 }))
            }
            .sorted { ($0.start, $0.title) < ($1.start, $1.title) }
    }

    /// Écrit un rendez-vous dans le calendrier par défaut.
    func add(_ draft: AgendaDraft) throws -> Event {
        if let override = Self.override {
            let event = Event(id: UUID().uuidString, title: draft.title, start: draft.start, end: draft.end, allDay: draft.allDay, calendar: "Essai",
                              color: .systemBlue, place: draft.place, call: nil)
            Self.override = (override.access, override.events + [event])
            return event
        }
        let event = EKEvent(eventStore: store)
        event.title = draft.title
        event.startDate = draft.start
        event.endDate = draft.end
        event.isAllDay = draft.allDay
        if !draft.place.isEmpty { event.location = draft.place }
        guard let calendar = store.defaultCalendarForNewEvents else {
            throw NSError(domain: "TouchPresent", code: 1, userInfo: [NSLocalizedDescriptionKey: String(localized: "Aucun calendrier où écrire : ajoutez-en un dans l'app Calendrier.")])
        }
        event.calendar = calendar
        try store.save(event, span: .thisEvent, commit: true)
        return Event(id: event.eventIdentifier ?? "", title: draft.title, start: draft.start, end: draft.end, allDay: draft.allDay,
                     calendar: calendar.title, color: calendar.color, place: draft.place, call: nil)
    }

    /// Retire un rendez-vous que l'app vient de créer (« Annuler »).
    func remove(_ created: Event) -> Bool {
        if let override = Self.override {
            Self.override = (override.access, override.events.filter { $0.id != created.id })
            return override.events.contains { $0.id == created.id }
        }
        guard !created.id.isEmpty, let event = store.event(withIdentifier: created.id) else { return false }
        return (try? store.remove(event, span: .thisEvent, commit: true)) != nil
    }

    // MARK: Visio

    private static let callHosts = ["zoom.us", "zoomgov.com", "meet.google.com", "teams.microsoft.com", "teams.live.com", "webex.com",
                                    "whereby.com", "meet.jit.si", "facetime.apple.com", "gotomeeting.com", "meet.goto.com", "around.co", "livestorm.co"]

    /// Le premier lien de visio trouvé dans l'adresse, le lieu puis les notes. Le domaine doit être exactement
    /// celui du service (ou un de ses sous-domaines) : « zoom.us.exemple.com » n'en est pas un.
    static func call(in texts: [String]) -> URL? {
        guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else { return nil }
        for text in texts {
            for match in detector.matches(in: text, range: NSRange(location: 0, length: (text as NSString).length)) {
                guard var url = match.url else { continue }
                // Outlook enveloppe les liens : le vrai est dans « url= ».
                if url.host?.hasSuffix(".safelinks.protection.outlook.com") == true,
                   let inner = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "url" })?.value,
                   let real = URL(string: inner) { url = real }
                guard url.scheme?.lowercased() == "https", let host = url.host?.lowercased(), url.path.count > 1 || url.fragment != nil,
                      callHosts.contains(where: { host == $0 || host.hasSuffix("." + $0) }) else { continue }
                return url
            }
        }
        return nil
    }

    // MARK: Affichage

    static func day(_ date: Date, now: Date = Date()) -> String {
        let calendar = Calendar.current
        if calendar.isDate(date, inSameDayAs: now) || date < now { return String(localized: "Aujourd'hui") }
        if let tomorrow = calendar.date(byAdding: .day, value: 1, to: now), calendar.isDate(date, inSameDayAs: tomorrow) { return String(localized: "Demain") }
        let locale = Locale(identifier: AppLanguage.isEnglish ? "en_US" : "fr_FR")
        return date.formatted(.dateTime.weekday(.wide).day().month(.wide).locale(locale)).capitalized(with: locale)
    }

    static func hours(_ event: Event) -> String {
        if event.allDay { return String(localized: "Toute la journée") }
        let style = Date.FormatStyle.dateTime.hour().minute().locale(Locale(identifier: AppLanguage.isEnglish ? "en_US" : "fr_FR"))
        return "\(event.start.formatted(style)) – \(event.end.formatted(style))"
    }

    /// « en cours », « dans 12 min », ou rien au-delà d'une heure.
    static func soon(_ event: Event, now: Date = Date()) -> String? {
        guard !event.allDay, event.end > now else { return nil }
        if event.start <= now { return String(localized: "en cours") }
        let minutes = Int((event.start.timeIntervalSince(now) / 60).rounded(.up))
        return minutes <= 60 ? String(localized: "dans \(minutes) min") : nil
    }

    static func item(_ event: Event, now: Date = Date()) -> LauncherItem {
        LauncherItem(id: "event:\(event.id):\(Int(event.start.timeIntervalSince1970))", title: event.title,
                     subtitle: [hours(event), event.place.isEmpty || event.call != nil ? nil : event.place, event.calendar]
                        .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "),
                     kind: event.call == nil ? "Rendez-vous" : "Visio",
                     icon: .symbol(event.call == nil ? "calendar" : "video.fill", Color(nsColor: event.color)),
                     note: soon(event, now: now)) { open(event) }
    }

    /// Rejoint la visio, sinon montre le rendez-vous dans Calendrier.
    static func open(_ event: Event) {
        if let call = event.call { NSWorkspace.shared.open(call) } else { show(event) }
    }

    static func show(_ event: Event) {
        let id = event.id.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? ""
        if let url = URL(string: "ical://ekevent/\(id)?method=show&options=more") { NSWorkspace.shared.open(url) }
    }

    /// Le rendez-vous en cours ou qui commence dans l'heure, pour l'écran vide du lanceur.
    func next(now: Date = Date()) -> Event? {
        let near = events.filter { Self.soon($0, now: now) != nil }
        // Celui qui va commencer passe avant celui qui est déjà commencé depuis plus de 10 minutes.
        return near.first { $0.start > now.addingTimeInterval(-600) } ?? near.first
    }
}
