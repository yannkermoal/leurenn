import AppKit

/// Chronomètre ou compte à rebours pour la présentation.
final class PresentationTimer {
    private(set) var isRunning = false
    private var accumulated: TimeInterval = 0
    private var startedAt: Date?
    private var ticker: Timer?
    var onUpdate: (() -> Void)?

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
        onUpdate?()
    }

    /// Texte et couleur à afficher (nil si le minuteur n'a pas démarré).
    func display() -> (text: String, color: NSColor)? {
        guard hasStarted else { return nil }
        let pauseMark = isRunning ? "" : "  ❚❚"
        let minutes = Settings.shared.timerMinutes
        if minutes == 0 {
            return (Self.format(Int(elapsed)) + pauseMark, .white)
        }
        let remaining = Double(minutes * 60) - elapsed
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
