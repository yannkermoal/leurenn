import Foundation
import Observation

/// Répéter sa présentation avec l'iPhone : il écoute, suit les diapos, et fait le bilan. Tout reste sur l'iPhone, et
/// rien n'est enregistré : seul le texte sert au bilan.
@MainActor
@Observable
final class Rehearsal {
    static let shared = Rehearsal()

    enum State: Equatable { case off, starting, on, finishing }

    struct Report: Identifiable {
        let id = UUID()
        let date: Date
        let stats: RehearsalStats
    }

    private(set) var state = State.off
    private(set) var started = Date.now
    private(set) var isDownloading = false
    var report: Report?
    var problem: String?

    private let microphone = Microphone()
    private var pieces: [TranscriptPiece] = []
    private var marks: [(time: Double, index: Int)] = []
    private var titles: [Int: String] = [:]
    private var work: Task<Void, Never>?

    /// `index`, `title` : la diapo affichée au départ.
    func start(index: Int?, title: String) {
        guard state == .off else { return }
        // Un seul micro : la répétition prend la place de l'écoute.
        Listening.shared.stop()
        state = .starting
        pieces = []
        marks = []
        titles = [:]
        work = Task {
            do {
                try await microphone.start(onDownload: { self.isDownloading = true },
                                           onText: { if $0.isFinal { self.pieces.append(TranscriptPiece(start: $0.start, end: $0.end, text: $0.text)) } },
                                           onEnd: { self.fail($0) })
            } catch is CancellationError { return } catch { return fail(error.localizedDescription) }
            guard !Task.isCancelled else { return microphone.stop() }
            isDownloading = false
            started = .now
            state = .on
            if let index { mark(index, title) }
        }
    }

    /// Le micro s'est arrêté seul : ce qui a été dit jusque-là a quand même son bilan.
    private func fail(_ message: String?) {
        let wasOn = state == .on
        state = .off
        isDownloading = false
        problem = message
        if wasOn, !pieces.isEmpty { conclude(Date.now.timeIntervalSince(started)) }
    }

    private func conclude(_ duration: Double) {
        report = Report(date: started, stats: .compute(pieces: pieces, duration: duration, marks: marks, slideTitles: names))
    }

    /// Une diapo vient de s'afficher.
    func mark(_ index: Int, _ title: String) {
        guard state == .on, marks.last?.index != index else { return }
        marks.append((Date.now.timeIntervalSince(started), index))
        titles[index] = title
    }

    func stop() {
        guard state == .on else {
            if state == .starting { cancel() }
            return
        }
        state = .finishing
        let duration = Date.now.timeIntervalSince(started)
        Task {
            await microphone.finish()
            state = .off
            guard !pieces.isEmpty else { return problem = String(localized: "Aucune parole entendue : pas de bilan.") }
            conclude(duration)
        }
    }

    func cancel() {
        work?.cancel()
        microphone.stop()
        state = .off
        isDownloading = false
    }

    /// Titres par rang de diapo ; celles qui n'ont pas été montrées ne figurent pas au bilan.
    private var names: [String] {
        (0...(titles.keys.max() ?? 0)).map { titles[$0].flatMap { $0.isEmpty ? nil : $0 } ?? String(localized: "Diapo \($0 + 1)") }
    }
}
