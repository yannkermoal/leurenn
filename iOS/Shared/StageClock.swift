import SwiftUI

/// Chronomètre ou compte à rebours de la scène. Décrit par des dates : l'écran verrouillé le fait avancer sans l'app.
struct StageClock: Codable, Hashable {
    /// Moment où le compteur était à zéro (nil : en pause).
    private(set) var start: Date?
    /// Temps écoulé, une fois en pause.
    private(set) var banked: TimeInterval = 0
    /// Durée du compte à rebours (nil : chronomètre).
    var total: TimeInterval?

    init(minutes: Int = 0) { total = minutes > 0 ? Double(minutes * 60) : nil }

    /// Ce que le Mac annonce, à la seconde près.
    init(elapsed: TimeInterval, remaining: TimeInterval?, running: Bool, now: Date = .now) {
        start = running ? now.addingTimeInterval(-elapsed) : nil
        banked = running ? 0 : elapsed
        total = remaining.map { elapsed + $0 }
    }

    var isRunning: Bool { start != nil }
    var hasStarted: Bool { isRunning || banked > 0 }
    var isCountdown: Bool { total != nil }
    /// Date à afficher par le système : la fin du compte à rebours, ou le début du chronomètre.
    var anchor: Date? { start.map { $0.addingTimeInterval(total ?? 0) } }

    func elapsed(at now: Date = .now) -> TimeInterval { start.map { now.timeIntervalSince($0) } ?? banked }
    func remaining(at now: Date = .now) -> TimeInterval? { total.map { $0 - elapsed(at: now) } }

    mutating func toggle(at now: Date = .now) {
        if let start {
            banked = now.timeIntervalSince(start)
            self.start = nil
        } else {
            start = now.addingTimeInterval(-banked)
            banked = 0
        }
    }

    mutating func reset() {
        start = nil
        banked = 0
    }

    /// Reprend l'heure du Mac. Il l'annonce à la seconde près : un écart plus petit ne fait pas sauter l'affichage.
    func following(_ new: StageClock) -> StageClock {
        guard isRunning == new.isRunning, abs((total ?? -1) - (new.total ?? -1)) < 1.5 else { return new }
        if let start, let other = new.start {
            guard abs(start.timeIntervalSince(other)) < 1.5 else { return new }
            var kept = self
            kept.start = min(start, other)
            return kept
        }
        return abs(banked - new.banked) < 1.5 ? self : new
    }

    /// « 12:40 », « 1:02:05 », ou « +0:12 » une fois le temps dépassé.
    func text(at now: Date = .now) -> String {
        if let remaining = remaining(at: now) {
            return remaining < 0 ? "+" + Self.format(-remaining) : Self.format(remaining.rounded(.up))
        }
        return Self.format(elapsed(at: now))
    }

    static func format(_ interval: TimeInterval) -> String {
        let seconds = max(0, Int(interval)), hours = seconds / 3600, minutes = seconds % 3600 / 60
        return hours > 0 ? String(format: "%d:%02d:%02d", hours, minutes, seconds % 60)
            : String(format: "%d:%02d", minutes, seconds % 60)
    }

    /// Blanc, puis ambre pendant la dernière minute, puis rouge.
    func color(at now: Date = .now) -> Color {
        guard isRunning, let remaining = remaining(at: now) else { return .white }
        return remaining <= 0 ? .red : remaining <= 60 ? Nacre.amber : .white
    }
}
