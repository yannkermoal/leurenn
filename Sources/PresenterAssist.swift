import AppKit
import Combine
import SwiftUI

/// Mots ramenés à leur forme simple : minuscules, sans accents ni ponctuation.
enum SpeechText {
    static func words(_ text: String) -> [String] {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "fr_FR"))
            .lowercased()
            .split { !$0.isLetter && !$0.isNumber }
            .map(String.init)
    }

    /// Petits mots sans valeur pour reconnaître une phrase.
    static let stopWords: Set<String> = ["les", "des", "une", "est", "que", "qui", "pour", "par", "dans", "sur", "avec",
                                         "pas", "plus", "son", "ses", "aux", "the", "and", "for", "you", "with", "this",
                                         "that", "nous", "vous", "ils", "elle", "mais", "donc", "car", "aussi", "tout",
                                         "cette", "ces", "leur", "leurs", "ont", "sont", "fait", "comme"]
}

/// Diapos qui suivent la voix : quand vous prononcez la fin de la diapo (la fin de ses notes de l'orateur,
/// sinon de son texte), la suivante s'affiche. V dans le diaporama.
final class VoiceFollow {
    static let shared = VoiceFollow()

    private(set) var isOn = false
    private var subscription: AnyCancellable?

    func toggle() {
        if isOn {
            isOn = false
            subscription = nil
            LiveCaptions.shared.release("voice")
            Toast.show(icon: "waveform", title: String(localized: "Diapos à la voix"), message: String(localized: "Désactivé."), autoHide: 2)
        } else {
            isOn = true
            LiveCaptions.shared.require("voice")
            subscription = LiveCaptions.shared.$heardCount.receive(on: RunLoop.main).sink { [weak self] _ in self?.check() }
            Toast.show(icon: "waveform", title: String(localized: "Diapos à la voix"),
                       message: String(localized: "La diapo suivante s'affiche quand vous dites la fin de celle-ci (ses notes, sinon son texte)."),
                       autoHide: 4)
        }
    }

    private func check() {
        let show = SlideShow.shared
        guard isOn, show.isOn, let slide = show.current, Date().timeIntervalSince(show.shownAt) > 4,
              show.index < show.slides.count - 1 else { return }
        let spoken = LiveCaptions.shared.heard.filter { $0.time >= show.shownAt }.map(\.word)
        if Self.shouldAdvance(slide: slide, spoken: spoken) { show.go(to: show.index + 1) }
    }

    /// Les 3 derniers mots importants de la diapo (notes, sinon texte, sinon titre).
    static func cue(for slide: Slide) -> [String] {
        let source = !slide.notes.isEmpty ? slide.notes.joined(separator: " ")
            : !slide.spokenLines.isEmpty ? slide.spokenLines.joined(separator: " ") : (slide.title ?? "")
        let important = SpeechText.words(source).filter { $0.count >= 3 && !SpeechText.stopWords.contains($0) }
        return Array(important.suffix(3))
    }

    /// Vrai si les mots-repères ont été dits, dans l'ordre, parmi les 15 derniers mots.
    static func shouldAdvance(slide: Slide, spoken: [String]) -> Bool {
        let cue = cue(for: slide)
        guard cue.count >= 2 else { return false }
        let recent = SpeechText.words(spoken.suffix(15).joined(separator: " "))
        var i = 0
        for word in recent where i < cue.count && (word == cue[i] || (cue[i].count > 5 && word.hasPrefix(String(cue[i].prefix(5))))) {
            i += 1
        }
        return i == cue.count
    }
}

/// Coach en direct : pendant que vous présentez, un petit cadran (invisible au partage d'écran) montre votre
/// débit, les mots de remplissage et le temps passé sur la diapo, et vous prévient discrètement. C dans le diaporama.
final class LiveCoach: ObservableObject {
    static let shared = LiveCoach()

    @Published private(set) var isOn = false
    private var panel: NSPanel?

    /// Temps conseillé par diapo, en secondes.
    static var slideBudget: Double {
        let value = UserDefaults.standard.double(forKey: "coachSlideSeconds")
        return value > 0 ? value : 120
    }

    func toggle() { isOn ? stop() : start() }

    func start() {
        guard !isOn else { return }
        isOn = true
        LiveCaptions.shared.require("coach")
        let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
        guard let visible = screen?.frame else { return }
        let size = NSSize(width: 250, height: 118)
        let panel = NSPanel(contentRect: NSRect(x: visible.maxX - size.width - 24, y: visible.maxY - size.height - 40,
                                                width: size.width, height: size.height),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 3)
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.isMovableByWindowBackground = true
        // Pour vous seulement : ni le partage d'écran ni les enregistrements ne le voient.
        panel.sharingType = .none
        panel.contentView = NSHostingView(rootView: LiveCoachView(coach: self).environment(\.colorScheme, .dark))
        panel.orderFrontRegardless()
        self.panel = panel
    }

    func stop() {
        guard isOn else { return }
        isOn = false
        LiveCaptions.shared.release("coach")
        panel?.orderOut(nil)
        panel = nil
    }

    struct Reading: Equatable {
        var wordsPerMinute: Int
        var fillers: Int
        var slideSeconds: Double
        var warning: String?
    }

    /// Débit sur les 30 dernières secondes, remplissage sur la dernière minute, temps de la diapo.
    static func reading(heard: [(time: Date, word: String)], now: Date, slideShownAt: Date?, budget: Double) -> Reading {
        let last30 = heard.filter { now.timeIntervalSince($0.time) <= 30 }
        let span = max(10, min(30, now.timeIntervalSince(last30.first?.time ?? now)))
        let wpm = last30.count >= 8 ? Int(Double(last30.count) / span * 60) : 0
        let lastMinute = heard.filter { now.timeIntervalSince($0.time) <= 60 }.map(\.word).joined(separator: " ")
        let fillers = RehearsalStats.compute(pieces: [TranscriptPiece(start: 0, end: 1, text: lastMinute)], duration: 60,
                                             marks: [], slideTitles: []).fillerTotal
        let slideSeconds = slideShownAt.map { now.timeIntervalSince($0) } ?? 0
        var warning: String?
        if wpm > 175 { warning = String(localized: "Ralentissez") }
        else if fillers >= 4 { warning = String(localized: "Moins de « euh » : faites une pause") }
        else if slideShownAt != nil, slideSeconds > budget { warning = String(localized: "Diapo longue : passez à la suite") }
        else if wpm > 0, wpm < 95 { warning = String(localized: "Un peu plus d'énergie") }
        return Reading(wordsPerMinute: wpm, fillers: fillers, slideSeconds: slideSeconds, warning: warning)
    }
}

struct LiveCoachView: View {
    @ObservedObject var coach: LiveCoach

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let show = SlideShow.shared
            let r = LiveCoach.reading(heard: LiveCaptions.shared.heard, now: context.date,
                                      slideShownAt: show.isOn ? show.shownAt : nil, budget: LiveCoach.slideBudget)
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 14) {
                    metric("speedometer", r.wordsPerMinute > 0 ? "\(r.wordsPerMinute)" : "—", String(localized: "mots/min"),
                           color: r.wordsPerMinute > 175 ? .orange : r.wordsPerMinute > 0 && r.wordsPerMinute < 95 ? .yellow : .green)
                    metric("ellipsis.bubble", "\(r.fillers)", String(localized: "« euh »/min"), color: r.fillers >= 4 ? .orange : .white)
                    if show.isOn {
                        metric("timer", PresentationTimer.format(Int(r.slideSeconds)), String(localized: "diapo"),
                               color: r.slideSeconds > LiveCoach.slideBudget ? .orange : .white)
                    }
                }
                Text(r.warning ?? String(localized: "Tout va bien"))
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(r.warning == nil ? Color.green.opacity(0.9) : .orange)
                    .animation(.easeOut, value: r.warning)
            }
            .padding(14)
            .frame(width: 250, height: 118, alignment: .topLeading)
            .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(Color.black.opacity(0.78)))
            .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(Color.white.opacity(0.1)))
        }
    }

    private func metric(_ symbol: String, _ value: String, _ label: String, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Image(systemName: symbol).font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
            Text(value).font(Nacre.display(20)).foregroundStyle(color).monospacedDigit()
            Text(label).font(.system(size: 9.5)).foregroundStyle(.secondary)
        }
    }
}
