import AppKit
import SwiftUI

/// Répétition : enregistre votre voix pendant que vous présentez, puis affiche le bilan.
/// Tout reste sur ce Mac (transcription locale) ; le bilan est rangé dans le dossier des notes, sous « Répétitions ».
final class RehearsalCoach: ObservableObject {
    static let shared = RehearsalCoach()

    @Published private(set) var isRecording = false
    @Published private(set) var status: String?
    private let mic = MicRecorder()
    private var folder: URL?
    private var startedAt = Date()
    private var marks: [(time: Double, index: Int)] = []
    private var slideTitles: [String] = []
    private var observer: Any?
    private var panel: NSPanel?

    static var folder: URL { NotesStorage.folder.appendingPathComponent("Répétitions", isDirectory: true) }

    func toggle() { isRecording ? stop() : start() }

    func start() {
        guard !isRecording, status == nil else { return }
        if MeetingRecorder.shared.isRecording {
            Toast.show(icon: "mic.slash", title: String(localized: "Répétition"), message: String(localized: "Une réunion est déjà enregistrée."), autoHide: 3)
            return
        }
        if DictationController.shared.isActive { DictationController.shared.cancel() }
        Task { @MainActor in
            guard await MicRecorder.permission() else {
                Toast.show(icon: "mic.slash", title: String(localized: "Micro non autorisé"),
                           message: String(localized: "Autorisez le micro pour Leurenn dans Réglages Système › Confidentialité."))
                return
            }
            let dir = FileManager.default.temporaryDirectory.appendingPathComponent("repetition-\(UUID().uuidString)")
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            do {
                try self.mic.start(to: dir.appendingPathComponent("voix.wav"))
            } catch {
                Toast.show(icon: "mic.slash", title: String(localized: "Enregistrement impossible"), message: error.localizedDescription)
                return
            }
            self.folder = dir
            self.startedAt = Date()
            self.marks = []
            self.slideTitles = SlideShow.shared.slides.enumerated().map { $1.title ?? String(localized: "Diapo \($0 + 1)") }
            if SlideShow.shared.isOn { self.marks.append((0, SlideShow.shared.index)) }
            self.observer = NotificationCenter.default.addObserver(forName: .slideShowChanged, object: nil, queue: .main) {
                [weak self] _ in self?.slideChanged()
            }
            self.isRecording = true
            Toast.show(icon: "waveform.badge.mic", title: String(localized: "Répétition en cours"),
                       message: String(localized: "Présentez comme devant votre public. R dans le diaporama, ou le lanceur, pour arrêter et voir le bilan."),
                       primary: (String(localized: "Arrêter"), { [weak self] in self?.stop() }), autoHide: 5)
        }
    }

    private func slideChanged() {
        let show = SlideShow.shared
        guard isRecording, show.isOn else { return }
        if slideTitles.isEmpty || slideTitles.count != show.slides.count {
            slideTitles = show.slides.enumerated().map { $1.title ?? String(localized: "Diapo \($0 + 1)") }
        }
        if marks.last?.index != show.index { marks.append((Date().timeIntervalSince(startedAt), show.index)) }
    }

    func stop() {
        guard isRecording, let folder else { return }
        let duration = mic.stop()
        isRecording = false
        observer.map(NotificationCenter.default.removeObserver)
        observer = nil
        status = String(localized: "Analyse de la répétition…")
        let marks = self.marks, titles = slideTitles, started = startedAt
        Toast.show(icon: "waveform", title: String(localized: "Répétition terminée"), message: String(localized: "Transcription sur ce Mac…"), autoHide: 3)
        Task { @MainActor in
            defer { try? FileManager.default.removeItem(at: folder); self.status = nil }
            do {
                let pieces = try await Transcriber.transcribe(folder.appendingPathComponent("voix.wav"), timestamps: true)
                guard !pieces.isEmpty else { throw Transcriber.Failure.empty }
                let stats = RehearsalStats.compute(pieces: pieces, duration: duration, marks: marks, slideTitles: titles)
                let url = try? Self.save(stats, started: started)
                self.showReport(stats, file: url)
            } catch {
                Toast.show(icon: "exclamationmark.triangle", title: String(localized: "Bilan impossible"), message: error.localizedDescription, autoHide: 8)
            }
        }
    }

    static func save(_ stats: RehearsalStats, started: Date) throws -> URL {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "fr_FR")
        formatter.dateFormat = "yyyy-MM-dd HH'h'mm"
        let stamp = formatter.string(from: started)
        let md = stats.markdown(started, locale: Locale(identifier: AppLanguage.isEnglish ? "en_US" : "fr_FR"))
        let url = folder.appendingPathComponent("Répétition \(stamp).md")
        try md.write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    private func showReport(_ stats: RehearsalStats, file: URL?) {
        panel?.close()
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 560, height: 520),
                            styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
        panel.title = String(localized: "Bilan de la répétition")
        panel.titlebarAppearsTransparent = true
        panel.isFloatingPanel = true
        panel.level = SlideShow.shared.isOn ? NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 2) : .floating
        panel.appearance = NSAppearance(named: .darkAqua)
        panel.isReleasedWhenClosed = false
        let view = RehearsalReportView(stats: stats, open: file.map { url in { NSWorkspace.shared.open(url) } },
                                       close: { [weak panel] in panel?.close() })
        panel.contentView = NSHostingView(rootView: view.environment(\.colorScheme, .dark))
        panel.center()
        AppFront.show(panel)
        self.panel = panel
    }
}

struct RehearsalReportView: View {
    let stats: RehearsalStats
    let open: (() -> Void)?
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                tile("timer", "Durée", PresentationTimer.format(Int(stats.duration)), nil)
                tile("speedometer", "Débit", "\(stats.wordsPerMinute)", String(localized: "mots/min"), color: paceColor)
                tile("ellipsis.bubble", "Remplissage", "\(stats.fillerTotal)", stats.fillerTotal == 1 ? String(localized: "mot") : String(localized: "mots"),
                     color: stats.fillerTotal > 5 ? .orange : .green)
                tile("pause.circle", "Pauses (voix)", "\(stats.pauses)", stats.longestPause > 0 ? String(localized: "max \(Int(stats.longestPause)) s") : nil)
            }
            if !stats.fillers.isEmpty {
                HStack(spacing: 6) {
                    ForEach(stats.fillers.prefix(6), id: \.word) { filler in
                        Text("« \(filler.word) » × \(filler.count)")
                            .font(.system(size: 12, weight: .medium))
                            .padding(.horizontal, 9).padding(.vertical, 4)
                            .background(Capsule().fill(Color.white.opacity(0.07)))
                    }
                }
            }
            if !stats.slides.isEmpty {
                section("Temps par diapo") {
                    let longest = max(stats.slides.map(\.seconds).max() ?? 1, 1)
                    ForEach(stats.slides, id: \.index) { slide in
                        HStack(spacing: 10) {
                            Text("\(slide.index + 1). \(slide.title)").font(.system(size: 12.5)).lineLimit(1)
                                .frame(width: 190, alignment: .leading)
                            GeometryReader { geo in
                                Capsule().fill(LinearGradient(colors: Nacre.spectrumColors, startPoint: .leading, endPoint: .trailing))
                                    .frame(width: max(4, geo.size.width * slide.seconds / longest))
                            }
                            .frame(height: 6)
                            Text(PresentationTimer.format(Int(slide.seconds))).font(.system(size: 12, weight: .medium).monospacedDigit())
                                .foregroundStyle(.secondary).frame(width: 48, alignment: .trailing)
                        }
                    }
                }
            }
            section("Conseils") {
                ForEach(stats.advice, id: \.self) { tip in
                    Label(tip, systemImage: "sparkle").font(.system(size: 12.5)).fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
            HStack {
                Text("Analysé sur ce Mac").font(.system(size: 11)).foregroundStyle(.secondary)
                Spacer()
                if let open { Button("Ouvrir le bilan et la transcription", action: open) }
                Button("Fermer", action: close).keyboardShortcut(.defaultAction)
            }
            .controlSize(.small)
        }
        .padding(.horizontal, 20)
        .padding(.top, 34)
        .padding(.bottom, 16)
        .frame(width: 560, height: 520, alignment: .top)
    }

    private var paceColor: Color {
        switch stats.pace { case .good: return .green; case .slow: return .yellow; case .fast: return .orange }
    }

    private func tile(_ symbol: String, _ title: LocalizedStringKey, _ value: String, _ unit: String?, color: Color = .white) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Label(title, systemImage: symbol).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(.secondary)
            Text(value).font(Nacre.display(26)).foregroundStyle(color).monospacedDigit()
            Text(unit ?? " ").font(.system(size: 11)).foregroundStyle(.secondary)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.white.opacity(0.05)))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Color.white.opacity(0.08), lineWidth: 0.75))
    }

    private func section<Content: View>(_ title: LocalizedStringKey, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(title).font(.system(size: 12.5, weight: .semibold, design: .rounded)).foregroundStyle(.secondary)
            content()
        }
    }
}
