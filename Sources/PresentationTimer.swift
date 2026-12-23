import AppKit

/// Chronomètre ou compte à rebours pour la présentation.
final class PresentationTimer {
    private(set) var isRunning = false
    private var accumulated: TimeInterval = 0
    private var startedAt: Date?
    private var ticker: Timer?
    var onUpdate: (() -> Void)?
    /// Durée propre à ce minuteur (nil : celle des réglages ; 0 : chronomètre).
    var minutes: Int?
    /// Temps ajouté pendant le compte à rebours (+1 min, +5 min).
    private(set) var bonus: TimeInterval = 0

    var totalMinutes: Int { minutes ?? Settings.shared.timerMinutes }
    var isCountdown: Bool { totalMinutes > 0 }
    /// Part écoulée du compte à rebours, de 0 à 1 (nil pour un chronomètre).
    var progress: Double? {
        guard isCountdown else { return nil }
        return min(1, elapsed / (Double(totalMinutes * 60) + bonus))
    }

    /// Temps restant du compte à rebours, négatif une fois dépassé (nil pour un chronomètre).
    var remaining: TimeInterval? { isCountdown ? Double(totalMinutes * 60) + bonus - elapsed : nil }

    func addTime(_ seconds: TimeInterval) {
        guard isCountdown else { return }
        bonus += seconds
        onUpdate?()
    }

    var hasStarted: Bool { isRunning || accumulated > 0 }
    var elapsed: TimeInterval { accumulated + (startedAt.map { Date().timeIntervalSince($0) } ?? 0) }

    func toggle() { isRunning ? pause() : start() }

    func start() {
        guard !isRunning else { return }
        isRunning = true
        startedAt = Date()
        let timer = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in self?.onUpdate?() }
        RunLoop.main.add(timer, forMode: .common)
        ticker = timer
        onUpdate?()
    }

    func pause() {
        accumulated = elapsed
        startedAt = nil
        isRunning = false
        ticker?.invalidate()
        ticker = nil
        onUpdate?()
    }

    func reset() {
        ticker?.invalidate()
        ticker = nil
        isRunning = false
        startedAt = nil
        accumulated = 0
        bonus = 0
        onUpdate?()
    }

    /// Texte et couleur à afficher (nil si le minuteur n'a pas démarré).
    func display() -> (text: String, color: NSColor)? {
        guard hasStarted else { return nil }
        let pauseMark = isRunning ? "" : "  ❚❚"
        let minutes = totalMinutes
        if minutes == 0 {
            return (Self.format(Int(elapsed)) + pauseMark, .white)
        }
        let remaining = Double(minutes * 60) + bonus - elapsed
        if remaining <= 0 {
            return ("+" + Self.format(Int(-remaining)) + pauseMark, .systemRed)
        }
        return (Self.format(Int(remaining.rounded(.up))) + pauseMark, remaining <= 60 ? .systemOrange : .white)
    }

    /// Texte court pour le panneau du menu.
    var shortText: String { display()?.text ?? "00:00" }

    static func format(_ seconds: Int) -> String {
        let h = seconds / 3600, m = (seconds % 3600) / 60, s = seconds % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%02d:%02d", m, s)
    }
}

/// Les minuteurs du dock : le principal (⌃⌥T) et ceux ajoutés depuis le dock, qui se cumulent.
final class TimerHub {
    static let shared = TimerHub()
    private(set) var extras: [PresentationTimer] = []
    private var main: PresentationTimer { OverlayManager.shared.timer }

    /// Minuteurs lancés (en cours ou en pause), dans l'ordre où ils ont été ajoutés.
    var active: [PresentationTimer] { ([main] + extras).filter(\.hasStarted) }

    /// Nouveau minuteur (0 minute : chronomètre). Le principal sert d'abord, puis ils s'empilent.
    func add(minutes: Int) {
        if !main.hasStarted {
            main.minutes = minutes
            main.start()
        } else {
            let timer = PresentationTimer()
            timer.minutes = minutes
            extras.append(timer)
            timer.start()
        }
        NotificationCenter.default.post(name: .timersChanged, object: nil)
    }

    /// Arrête et retire un minuteur.
    func stop(_ timer: PresentationTimer) {
        timer.reset()
        if timer === main { timer.minutes = nil } else { extras.removeAll { $0 === timer } }
        NotificationCenter.default.post(name: .timersChanged, object: nil)
    }
}

extension Notification.Name {
    static let timersChanged = Notification.Name("TouchPresentTimersChanged")
}
