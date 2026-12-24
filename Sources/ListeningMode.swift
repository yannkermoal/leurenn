import AppKit
import Combine
import SwiftUI

/// Le mode écoute : le Mac entend la salle ou la visio, repère les questions et propose pour chacune une réponse à dire.
@MainActor
final class ListeningMode: ObservableObject {
    static let shared = ListeningMode()

    enum Hearing: String, CaseIterable {
        case microphone, computer, both

        var sources: Set<ListeningSource> {
            switch self {
            case .microphone: return [.microphone]
            case .computer: return [.computer]
            case .both: return [.microphone, .computer]
            }
        }
        var title: String {
            switch self {
            case .microphone: return String(localized: "La salle (micro)")
            case .computer: return String(localized: "Une visio ou une vidéo (son du Mac)")
            case .both: return String(localized: "Les deux")
            }
        }
        var short: String {
            switch self {
            case .microphone: return String(localized: "Micro")
            case .computer: return String(localized: "Son du Mac")
            case .both: return String(localized: "Micro et son du Mac")
            }
        }
        var symbol: String {
            switch self {
            case .microphone: return "mic.fill"
            case .computer: return "laptopcomputer"
            case .both: return "person.wave.2.fill"
            }
        }
    }

    @Published private(set) var isOn = false
    /// De la plus ancienne à la plus récente.
    @Published private(set) var suggestions: [Suggestion] = []
    @Published var problem: String?
    @Published var hearing = Hearing(rawValue: UserDefaults.standard.string(forKey: "listenSource") ?? "") ?? .microphone {
        didSet {
            UserDefaults.standard.set(hearing.rawValue, forKey: "listenSource")
            if isOn, hearing != oldValue { PrompterListener.shared.listen(Self.client, to: hearing.sources) }
        }
    }
    /// Demander la réponse dès qu'une question est entendue ; sinon, un clic la demande.
    @Published var automatic = UserDefaults.standard.object(forKey: "listenAutomatic") as? Bool ?? true {
        didSet { UserDefaults.standard.set(automatic, forKey: "listenAutomatic") }
    }
    /// Bibliothèque consultée (nil : celle du prompteur, sinon toutes).
    @Published var library = UserDefaults.standard.string(forKey: "listenLibrary").flatMap(UUID.init) {
        didSet { UserDefaults.standard.set(library?.uuidString, forKey: "listenLibrary") }
    }

    private static let client = "mode"
    /// Réponses demandées toutes seules pendant une écoute : au-delà, un clic. Une écoute oubliée ne vide pas un crédit.
    static let budget = 60
    private var spent = 0
    /// Demandées toutes seules, et comptées tant que l'IA est susceptible de les rédiger.
    private var charged: Set<UUID> = []
    private var contexts: [UUID: String] = [:]
    private var watches: [AnyCancellable] = []

    func toggle() { isOn ? stop() : start() }

    func start() {
        guard !isOn else { return }
        isOn = true
        problem = nil
        spent = 0
        let listener = PrompterListener.shared
        watches = [
            listener.heard.sink { [weak self] question in self?.heard(question.text, question.context) },
            listener.trouble.sink { [weak self] message in self?.problem = message },
            // Plus aucune source : l'écoute n'a pas pu démarrer, ou s'est arrêtée seule.
            listener.$state.dropFirst().receive(on: RunLoop.main).sink { [weak self] _ in
                if let self, self.isOn, !listener.uses(Self.client) { self.stop() }
            },
        ]
        listener.listen(Self.client, to: hearing.sources)
    }

    /// Arrête d'écouter. Les réponses restent à l'écran.
    func stop() {
        guard isOn else { return }
        isOn = false
        watches = []
        PrompterListener.shared.release(Self.client)
    }

    func clear() {
        suggestions = []
        contexts = [:]
    }

    // MARK: Questions

    func heard(_ text: String, _ context: String) {
        let suggestion = Suggestion(question: text)
        add(suggestion, context)
        guard automatic, spent < Self.budget else { return }
        spent += 1
        charged.insert(suggestion.id)
        answer(suggestion.id)
    }

    /// « Répondre à ce qui vient d'être dit » : quand aucune question n'a été repérée.
    func answerNow() {
        let context = PrompterListener.shared.context
        guard !context.isEmpty else { return }
        let suggestion = Suggestion(question: "")
        add(suggestion, context)
        answer(suggestion.id)
    }

    private func add(_ suggestion: Suggestion, _ context: String) {
        suggestions = (suggestions + [suggestion]).suffix(40)
        contexts[suggestion.id] = context
        contexts = contexts.filter { entry in suggestions.contains { $0.id == entry.key } }
    }

    /// Demande la réponse. `fresh` : une autre que celle préparée d'avance.
    func answer(_ id: UUID, fresh: Bool = false) {
        guard let suggestion = suggestions.first(where: { $0.id == id }) else { return }
        let request = SuggestionRequest(id: id, question: suggestion.question, context: contexts[id] ?? "", library: library, fresh: fresh)
        Task {
            await SuggestionDesk.shared.prepare(request) { [weak self] value in
                guard let self else { return }
                if value.isOver, self.charged.remove(id) != nil, value.saved != nil { self.spent -= 1 }
                guard let index = self.suggestions.firstIndex(where: { $0.id == id }) else { return }
                if value.state == .dismissed { self.dismiss(id); return }
                var value = value
                value.date = self.suggestions[index].date
                self.suggestions[index] = value
            }
        }
    }

    func dismiss(_ id: UUID) {
        suggestions.removeAll { $0.id == id }
        contexts[id] = nil
    }

    /// L'écoute, telle que l'iPhone la montre.
    var forPhone: MacListening {
        MacListening(isOn: isOn, words: isOn ? PrompterListener.shared.lastWords : "", suggestions: Array(suggestions.suffix(20)))
    }

    /// Remplit le mode sans rien entendre (essais).
    func simulate(isOn: Bool, _ suggestions: [Suggestion]) {
        self.isOn = isOn
        self.suggestions = suggestions
    }
}

// MARK: - Fenêtre

@MainActor
final class ListeningPanelController: NSObject, NSWindowDelegate {
    static let shared = ListeningPanelController()

    private var panel: FloatingPanel?
    private var keyMonitor: Any?

    var isVisible: Bool { panel?.isVisible ?? false }

    /// Ouvre la fenêtre et commence à écouter, ou arrête tout.
    func toggle() { isVisible ? close() : show(listening: true) }

    func show(listening: Bool) {
        let panel = self.panel ?? make()
        self.panel = panel
        // Devant les diapos en plein écran.
        panel.level = SlideShow.shared.isOn ? NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 3) : .floating
        panel.orderFrontRegardless()
        if listening { ListeningMode.shared.start() }
        guard keyMonitor == nil else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, event.window === self.panel, event.modifierFlags.intersection([.command, .option, .control]).isEmpty else { return event }
            switch Int(event.keyCode) {
            case 53: self.close(); return nil
            case 49: ListeningMode.shared.toggle(); return nil
            case 36, 76: ListeningMode.shared.answerNow(); return nil
            default: return event
            }
        }
    }

    func close() {
        ListeningMode.shared.stop()
        ListeningMode.shared.clear()
        keyMonitor.map(NSEvent.removeMonitor)
        keyMonitor = nil
        panel?.orderOut(nil)
    }

    private func make() -> FloatingPanel {
        let screen = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let size = NSSize(width: 440, height: min(600, screen.height - 80))
        let panel = FloatingPanel(contentRect: NSRect(x: screen.maxX - size.width - 24, y: screen.maxY - size.height - 24, width: size.width, height: size.height))
        panel.minSize = NSSize(width: 360, height: 300)
        // Vos réponses ne regardent que vous : absentes du partage d'écran et des captures, comme le prompteur.
        panel.sharingType = .none
        panel.setFrameAutosaveName("TouchPresentListening")
        let hosting = NSHostingView(rootView: ListeningView(mode: .shared, close: { [weak self] in self?.close() }).environment(\.colorScheme, .dark))
        hosting.appearance = NSAppearance(named: .darkAqua)
        hosting.sizingOptions = []
        panel.contentView = hosting
        return panel
    }
}

struct ListeningView: View {
    @ObservedObject var mode: ListeningMode
    @ObservedObject private var listener = PrompterListener.shared
    @ObservedObject private var libraries = LibraryStore.shared
    @AppStorage(AnswerThrift.key) private var thrift = AnswerThrift.off.rawValue
    @AppStorage(ListeningModel.key) private var model = ""
    let close: () -> Void
    @ViewState private var opened: Set<UUID> = []

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 26, style: .continuous)
        VStack(spacing: 0) {
            header
            if mode.suggestions.isEmpty { empty } else { list }
            footer
        }
        .background(shape.fill(Color.black.opacity(0.55)))
        .clipShape(shape)
        .nacreGlass(shape)
    }

    private var header: some View {
        HStack(spacing: 10) {
            Image(systemName: mode.isOn ? "ear.fill" : "ear").font(.system(size: 15, weight: .semibold))
                .foregroundStyle(mode.isOn ? Nacre.glow : .secondary).frame(width: 20)
            VStack(alignment: .leading, spacing: 1) {
                Text("Écoute").font(.system(size: 14, weight: .semibold, design: .rounded))
                Text(status).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 8)
            options
            round(mode.isOn ? "pause.fill" : "play.fill", mode.isOn ? "Arrêter d'écouter (Espace)" : "Écouter (Espace)") { mode.toggle() }
            round("xmark", "Fermer et oublier les réponses (Échap)", close)
        }
        .padding(.horizontal, 16).padding(.top, 14).padding(.bottom, 10)
        .background(WindowDragArea())
    }

    private var status: String {
        guard mode.isOn else { return String(localized: "En pause") }
        if let status = listener.status { return status }
        return listener.isOn ? mode.hearing.short : String(localized: "Démarrage…")
    }

    private var options: some View {
        Menu {
            Picker("Écouter", selection: $mode.hearing) {
                ForEach(ListeningMode.Hearing.allCases, id: \.rawValue) { Label($0.title, systemImage: $0.symbol).tag($0) }
            }
            .pickerStyle(.inline)
            if libraries.enabled.count > 1 {
                Picker("Chercher dans", selection: $mode.library) {
                    Text("Toutes les bibliothèques").tag(UUID?.none)
                    ForEach(libraries.enabled) { Text($0.name).tag(Optional($0.id)) }
                }
            }
            Divider()
            Toggle("Répondre dès qu'une question est entendue", isOn: $mode.automatic)
            Picker("Économiser l'IA", selection: $thrift) {
                ForEach(AnswerThrift.allCases, id: \.rawValue) { Text($0.title).tag($0.rawValue) }
            }
            .pickerStyle(.menu)
            if SuggestionDesk.usesClaude {
                Picker("Modèle de l'écoute", selection: $model) { ListeningModelChoices() }.pickerStyle(.menu)
            }
            Divider()
            Button("Effacer les réponses") { mode.clear() }.disabled(mode.suggestions.isEmpty)
        } label: {
            Image(systemName: mode.hearing.symbol).font(.system(size: 11.5, weight: .semibold))
        }
        .menuStyle(.borderlessButton).menuIndicator(.hidden)
        .frame(width: 26, height: 26)
        .background(Circle().fill(Color.white.opacity(0.08)))
        .help("Ce qui est écouté, et où chercher les réponses")
    }

    private var empty: some View {
        VStack(spacing: 10) {
            Spacer()
            Image(systemName: mode.isOn ? "waveform" : "ear").font(.system(size: 30, weight: .light)).foregroundStyle(Nacre.glow)
            Text(mode.isOn ? "En attente d'une question" : "L'écoute est en pause").font(.system(size: 15, weight: .semibold, design: .rounded))
            Text(thrift == AnswerThrift.off.rawValue
                 ? "Chaque question entendue s'affiche ici avec une réponse à dire, tirée de vos bibliothèques. Rien n'est enregistré : seules la question et les dernières phrases partent à votre IA."
                 : "Chaque question entendue s'affiche ici avec une réponse à dire, tirée de vos bibliothèques. La conversation n'est pas enregistrée. Seules les réponses appuyées sur vos documents restent en mémoire sur ce Mac.")
                .font(.system(size: 12)).foregroundStyle(.secondary).multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            Spacer()
        }
        .padding(.horizontal, 36)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var list: some View {
        ScrollView {
            LazyVStack(spacing: 10) {
                ForEach(mode.suggestions.reversed()) { suggestion in
                    let isLast = suggestion.id == mode.suggestions.last?.id
                    SuggestionRow(suggestion: suggestion, isLast: isLast, isOpen: isLast || opened.contains(suggestion.id), mode: mode) {
                        withAnimation(.easeOut(duration: 0.18)) { opened.formSymmetricDifference([suggestion.id]) }
                    }
                    .transition(.opacity.combined(with: .move(edge: .top)))
                }
            }
            .padding(.horizontal, 14).padding(.vertical, 4)
            .animation(.easeOut(duration: 0.22), value: mode.suggestions.map(\.id))
        }
        .frame(maxHeight: .infinity)
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let problem = mode.problem {
                Label(problem, systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 11.5)).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 10) {
                Text(listener.lastWords.isEmpty || !mode.isOn ? "" : "… " + listener.lastWords)
                    .font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.head)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Button { mode.answerNow() } label: {
                    HStack(spacing: 7) {
                        Text("Répondre à ce qui vient d'être dit")
                        KeyCap(text: "↩")
                    }
                }
                .buttonStyle(NacreButtonStyle())
                .fixedSize()
                .disabled(!mode.isOn || listener.lastWords.isEmpty)
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
    }

    private func round(_ symbol: String, _ help: LocalizedStringKey, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 11.5, weight: .semibold))
                .frame(width: 26, height: 26)
                .background(Circle().fill(Color.white.opacity(0.08)))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .nacreHover(Circle(), fill: false)
        .help(help)
    }
}

/// Une question et sa réponse. La dernière est grande et ouverte, les précédentes se replient.
private struct SuggestionRow: View {
    let suggestion: Suggestion
    let isLast: Bool
    let isOpen: Bool
    let mode: ListeningMode
    let toggle: () -> Void
    @ViewState private var isKept = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(suggestion.question.isEmpty ? String(localized: "Ce qui vient d'être dit") : suggestion.question)
                    .font(.system(size: isLast ? 13.5 : 12.5, weight: .semibold, design: .rounded))
                    .foregroundStyle(Color(red: 0.78, green: 0.72, blue: 1.0))
                    .lineLimit(isOpen ? nil : 1)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Text(suggestion.date, style: .time).font(.system(size: 10.5).monospacedDigit()).foregroundStyle(.secondary)
            }
            .contentShape(Rectangle())
            .onTapGesture { if !isLast { toggle() } }
            if isOpen { detail } else if !suggestion.answer.isEmpty {
                Text(suggestion.answer).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1)
            } else if suggestion.state == .heard {
                // Repliée, elle garde son bouton : sans lui, rien ne dirait qu'elle attend.
                Button("Proposer une réponse") { mode.answer(suggestion.id) }.buttonStyle(NacreButtonStyle()).controlSize(.small)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(shape.fill(Color.white.opacity(isLast ? 0.08 : 0.04)))
        .overlay(shape.strokeBorder(Color.white.opacity(0.10), lineWidth: 0.75))
        .overlay { if isLast, suggestion.state != .failed { IridescentRim(shape: shape, strength: Nacre.full, period: Nacre.spinPeriod) } }
    }

    @ViewBuilder private var detail: some View {
        if !suggestion.answer.isEmpty {
            Text(suggestion.answer)
                .font(.system(size: isLast ? 18 : 14.5, weight: .semibold, design: .rounded))
                .lineSpacing(isLast ? 4 : 2).foregroundStyle(.white)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
        }
        switch suggestion.state {
        case .heard:
            Button("Proposer une réponse") { mode.answer(suggestion.id) }.buttonStyle(NacreButtonStyle())
        case .searching, .writing:
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text(suggestion.state == .searching ? "Recherche dans vos bibliothèques…" : "Rédaction de la réponse…")
                    .font(.system(size: 12)).foregroundStyle(.secondary)
            }
        case .done, .failed, .dismissed:
            if let message = suggestion.message {
                Text(message).font(.system(size: 12)).foregroundStyle(suggestion.state == .failed ? .orange : .secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            origin
            actions
        }
    }

    @ViewBuilder private var origin: some View {
        if suggestion.prepared {
            Label("Préparée dans le prompteur", systemImage: "checkmark.seal").modifier(Origin(color: .green))
        } else if suggestion.answer.isEmpty {
            ForEach(suggestion.sources) { source in
                VStack(alignment: .leading, spacing: 3) {
                    Label(source.place, systemImage: "doc.text").modifier(Origin(color: .green))
                    Text(MarkdownText.plain(source.text)).font(.system(size: 12)).foregroundStyle(.white.opacity(0.85)).lineLimit(4)
                }
            }
        } else if let source = suggestion.sources.first {
            Label(source.place, systemImage: "doc.text").modifier(Origin(color: .green)).help(MarkdownText.plain(source.text))
        } else {
            Label("Réponse de l'IA, sans document à l'appui", systemImage: "sparkles").modifier(Origin(color: .orange))
        }
    }

    private struct Origin: ViewModifier {
        let color: Color
        func body(content: Content) -> some View {
            content.font(.system(size: 11, weight: .medium)).foregroundStyle(color.opacity(0.85)).lineLimit(1)
        }
    }

    private var actions: some View {
        HStack(spacing: 8) {
            if !suggestion.answer.isEmpty {
                Button(isKept ? "Dans les post-it" : "Garder en post-it") {
                    PostItController.shared.addNote(text: "# \(suggestion.question)\n\n\(suggestion.answer)")
                    isKept = true
                }
                .disabled(isKept)
            }
            if suggestion.saved == .extract {
                Button("Rédiger la réponse") { mode.answer(suggestion.id, fresh: true) }
            } else if suggestion.prepared || suggestion.saved != nil || suggestion.state == .failed {
                Button(suggestion.state == .failed ? "Réessayer" : "Autre réponse") { mode.answer(suggestion.id, fresh: true) }
            }
            Button("Retirer") { mode.dismiss(suggestion.id) }
        }
        .buttonStyle(NacreButtonStyle())
        .controlSize(.small)
    }
}

/// Les modèles Claude proposés pour l'écoute.
struct ListeningModelChoices: View {
    var body: some View {
        Text("Le même que pour les autres réponses").tag("")
        ForEach(ClaudeConfig.models) { model in Text(verbatim: "\(model.name) — \(model.note)").tag(model.id) }
    }
}
