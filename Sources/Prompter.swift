import AppKit
import Combine
import SwiftUI

// MARK: - Prompteur

/// Vos notes de présentation, qui défilent près de la caméra. La fenêtre est exclue des captures
/// (`sharingType = .none`) : vous la voyez, pas votre public. Certaines apps de visio récentes
/// capturent l'écran autrement et peuvent l'afficher quand même : un essai avant de présenter s'impose.
final class PrompterModel: ObservableObject {
    static let shared = PrompterModel()

    static var fileURL: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Touch Present", isDirectory: true)
            .appendingPathComponent("Prompteur.md")
    }
    static let sample = String(localized: """
    Bonjour à toutes et à tous.

    Écrivez ici vos notes : elles défilent toutes seules pendant que vous parlez.

    Espace : pause ou reprise. ↑ ↓ : plus vite, moins vite. Molette : avancer ou reculer à la main.

    ⌘E : modifier le texte. ✦ : l'IA prépare les questions probables du public. ⇥ : retrouver une réponse. Échap ou ⌃⌥E : fermer.
    """)
    /// Ligne qui sépare vos notes des questions préparées par l'IA (tout ce qui suit est remplacé à chaque préparation).
    static let questionsMarker = "──── Questions probables ────"
    /// Ligne qui donne le document à l'appui d'une réponse, sous « R : ».
    static let sourcePrefix = "Source : "

    @Published var text: String { didSet { scheduleSave() } }
    @Published var editing = false
    @Published var playing = false
    /// Défilement, en points (0 : début du texte).
    @Published var offset: CGFloat = 0
    @Published var contentHeight: CGFloat = 0
    @Published var viewportHeight: CGFloat = 0
    /// Vitesse de défilement, en points par seconde.
    @Published var speed: Double {
        didSet { UserDefaults.standard.set(speed, forKey: "prompterSpeed") }
    }
    @Published var fontSize: Double {
        didSet { UserDefaults.standard.set(fontSize, forKey: "prompterFontSize") }
    }

    /// L'IA prépare les questions probables.
    @Published var preparing = false
    /// Résultat de la dernière préparation (nombre de questions ou erreur), affiché quelques secondes.
    @Published var message: String?
    private var messageWork: DispatchWorkItem?

    /// Panneau des réponses (⇥) : la question tapée, la ligne choisie, la réponse en cours de rédaction.
    @Published var answersShown = false
    @Published var answerQuery = "" { didSet { if answerQuery != oldValue { entryIndex = 0 } } }
    @Published var entryIndex = 0
    @Published var answering = false
    @Published var answeringQuestion: String?
    /// Question demandée pendant qu'une autre réponse s'écrivait.
    var queuedQuestion: String?
    var audienceWatch: AnyCancellable?
    /// Questions du public dont la réponse a déjà été demandée d'avance.
    var audienceTried: Set<Int> = []
    var heardWatch: AnyCancellable?
    /// Réponses demandées d'office pour des questions entendues, depuis l'ouverture du prompteur.
    var heardAsked = 0

    private var ticker: Timer?
    private var lastTick: Date?
    private var saveWork: DispatchWorkItem?

    private init() {
        text = (try? String(contentsOf: Self.fileURL, encoding: .utf8)) ?? Self.sample
        let defaults = UserDefaults.standard
        speed = defaults.object(forKey: "prompterSpeed") as? Double ?? 28
        fontSize = defaults.object(forKey: "prompterFontSize") as? Double ?? 24
    }

    var maxOffset: CGFloat { max(0, contentHeight - viewportHeight * 0.35) }

    func togglePlay() { playing ? pause() : play() }

    func play() {
        guard !editing else { return }
        if offset >= maxOffset { offset = 0 }
        playing = true
        lastTick = Date()
        ticker?.invalidate()
        let timer = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(timer, forMode: .common)
        ticker = timer
    }

    func pause() {
        playing = false
        ticker?.invalidate()
        ticker = nil
    }

    private func tick() {
        let now = Date()
        let dt = now.timeIntervalSince(lastTick ?? now)
        lastTick = now
        offset = min(maxOffset, offset + CGFloat(speed * dt))
        if offset >= maxOffset { pause() }
    }

    func scroll(by delta: CGFloat) { offset = min(maxOffset, max(0, offset - delta)) }
    func faster() { speed = min(160, speed + 6) }
    func slower() { speed = max(6, speed - 6) }
    func restart() { offset = 0 }

    func toggleEditing() {
        pause()
        answersShown = false
        editing.toggle()
    }

    // MARK: Questions probables

    /// Vos notes, sans les questions déjà préparées.
    var notes: String {
        let notes = text.components(separatedBy: Self.questionsMarker)[0]
        return notes.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var hasQuestions: Bool { text.contains(Self.questionsMarker) }

    /// ⌘↓ : saute aux questions (position estimée d'après la part de texte qui les précède).
    func jumpToQuestions() {
        guard let range = text.range(of: Self.questionsMarker), !text.isEmpty else { return }
        pause()
        let ratio = CGFloat(text.distance(from: text.startIndex, to: range.lowerBound)) / CGFloat(text.count)
        offset = min(maxOffset, max(0, contentHeight * ratio - 10))
    }

    func prepareQuestions() {
        guard !preparing else { return }
        let notes = self.notes
        guard notes.count >= 40 else { show(String(localized: "Écrivez d'abord vos notes (⌘E), puis préparez les questions."), error: true); return }
        guard readyForAI() else { return }
        pause()
        editing = false
        answersShown = false
        preparing = true
        message = nil
        let count = UserDefaults.standard.object(forKey: "prompterQuestionCount") as? Int ?? 6
        let source = Self.effectiveSource
        Task { @MainActor [weak self] in
            do {
                let cards = try await PrompterKnowledge.prepare(notes: notes, count: count, source: source)
                guard let self else { return }
                self.preparing = false
                guard !cards.isEmpty else { self.show(String(localized: "L'IA n'a pas renvoyé de questions exploitables. Réessayez."), error: true); return }
                self.text = notes + "\n\n" + Self.questionsMarker + "\n\n" + Self.block(cards)
                let sourced = cards.filter { !$0.source.isEmpty }.count
                let detail = sourced == 0 ? "" : String(localized: ", dont \(sourced) appuyées sur vos bibliothèques")
                let ai = OnlineAI.title ?? String(localized: "l'IA")
                self.show(String(localized: "\(cards.count) questions préparées par \(ai)\(detail). ⇥ pour les réponses."), error: false)
                self.prepareAudienceAnswers()
            } catch {
                self?.preparing = false
                self?.show(error.localizedDescription, error: true)
            }
        }
    }

    func show(_ text: String, error: Bool) {
        message = text
        messageWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.message = nil }
        messageWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + (error ? 8 : 6), execute: work)
    }

    static let instructions = """
    Tu prépares un orateur juste avant sa présentation. À partir de ses notes, et des extraits de ses cours \
    quand il y en a, tu anticipes les questions que le public posera le plus probablement : points flous, \
    « pourquoi », « et si », comparaisons, limites, exemples concrets. Pour chacune, écris la réponse que \
    l'orateur peut dire à voix haute : deux ou trois phrases courtes, simples, en français. Appuie-toi d'abord \
    sur les notes et les extraits ; si la réponse n'y figure pas, donne la plus sûre possible et termine-la \
    par « \(PrompterKnowledge.unsure) ». Pas de titres, pas de listes, pas de Markdown. Réponds uniquement dans ce format, \
    une ligne vide entre deux questions :
    Q : la question
    R : la réponse
    """.inAppLanguage

    static func prompt(notes: String, passages: [String], count: Int) -> String {
        var prompt = "Prépare les \(count) questions les plus probables, de la plus probable à la moins probable.\n\n"
        prompt += "NOTES DE LA PRÉSENTATION :\n\(notes)"
        if !passages.isEmpty {
            prompt += "\n\nEXTRAITS DE SES COURS (pour appuyer les réponses) :\n\n" + passages.joined(separator: "\n\n")
        }
        return prompt
    }

    static let questionPattern = "^(?:Q|Question)\\s*\\d*\\s*[:.\\-–]\\s*"

    /// Réponse de l'IA, ou texte déjà enregistré → cartes (tolère « **Q :** », « Q. », « Question : »…).
    /// La ligne « S : [2] » de l'IA désigne le passage 2 de `sources` ; dans le texte enregistré,
    /// « Source : Tarifs.pdf, p. 3 » se relit telle quelle.
    static func cards(from raw: String, sources: [String] = []) -> [PrompterCard] {
        var cards: [PrompterCard] = []
        var question: String?
        var answer: String?
        var source = ""
        var afterSource = false
        func flush() {
            if let q = question, let a = answer, !q.isEmpty, !a.isEmpty { cards.append(PrompterCard(question: q, answer: a, source: source)) }
            question = nil
            answer = nil
            source = ""
            afterSource = false
        }
        let rPattern = "^(?:R|Réponse|A|Answer)\\s*\\d*\\s*[:.\\-–]\\s*"
        let sPattern = "^(?:S|Sources?)\\s*:\\s*"
        for rawLine in raw.components(separatedBy: .newlines) {
            let line = rawLine.replacingOccurrences(of: "*", with: "").trimmingCharacters(in: .whitespaces)
            if line == questionsMarker { continue }
            if let range = line.range(of: questionPattern, options: [.regularExpression, .caseInsensitive]) {
                flush()
                question = String(line[range.upperBound...])
            } else if let range = line.range(of: rPattern, options: [.regularExpression, .caseInsensitive]), question != nil, answer == nil {
                answer = String(line[range.upperBound...])
            } else if let range = line.range(of: sPattern, options: [.regularExpression, .caseInsensitive]), answer != nil {
                source = Self.source(String(line[range.upperBound...]), among: sources)
                afterSource = true
            } else if !line.isEmpty, answer != nil, !afterSource {
                answer! += " " + line
            }
        }
        flush()
        return cards
    }

    /// « [2] » → la source du passage 2 ; « aucune » → rien ; sans liste de passages, le texte lui-même.
    static func source(_ value: String, among sources: [String]) -> String {
        let text = value.trimmingCharacters(in: .whitespaces)
        if sources.isEmpty {
            let none = ["aucune", "aucun", "none", "-", "—", ""]
            return none.contains(text.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: ". "))) || text.hasPrefix("[") ? "" : text
        }
        guard let digits = text.range(of: "\\d+", options: .regularExpression), let number = Int(text[digits]),
              sources.indices.contains(number - 1) else { return "" }
        return sources[number - 1]
    }

    /// Les cartes telles qu'elles sont écrites à la suite de vos notes.
    static func block(_ cards: [PrompterCard]) -> String {
        cards.map { card in
            "Q : \(card.question)\nR : \(card.answer)" + (card.source.isEmpty ? "" : "\n" + sourcePrefix + card.source)
        }.joined(separator: "\n\n")
    }

    private func scheduleSave() {
        saveWork?.cancel()
        let work = DispatchWorkItem { [text] in
            let url = Self.fileURL
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? text.write(to: url, atomically: true, encoding: .utf8)
        }
        saveWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6, execute: work)
    }
}

private final class PrompterPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

final class PrompterController: NSObject, NSWindowDelegate {
    static let shared = PrompterController()

    private var panel: NSPanel?
    private var keyMonitor: Any?
    private var scrollMonitor: Any?
    private let model = PrompterModel.shared

    var isVisible: Bool { panel?.isVisible ?? false }
    /// Niveau imposé par le diaporama plein écran : le prompteur reste au-dessus des diapos.
    private var minimumLevel: NSWindow.Level?
    private static let normalLevel = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue + 2)

    /// Garde le prompteur au-dessus d'une fenêtre de ce niveau (nil : niveau habituel).
    func keepAbove(_ level: NSWindow.Level?) {
        minimumLevel = level.map { NSWindow.Level(rawValue: $0.rawValue + 1) }
        panel?.level = minimumLevel ?? Self.normalLevel
        if level != nil, isVisible { panel?.orderFrontRegardless() }
    }

    func toggle() { isVisible ? hide() : show() }

    func show() {
        if panel == nil { build() }
        guard let panel else { return }
        // Près de la caméra : en haut, au centre de l'écran de la souris, sous la barre des menus.
        let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
        if let visible = screen?.visibleFrame, !UserDefaults.standard.bool(forKey: "prompterMoved") {
            let size = panel.frame.size
            panel.setFrameOrigin(NSPoint(x: visible.midX - size.width / 2, y: visible.maxY - size.height - 8))
        }
        panel.orderFrontRegardless()
        panel.makeKey()
        installMonitors()
        model.watchAudience()
        model.watchHeard()
        if PrompterListener.startsWithPrompter { PrompterListener.shared.start() }
    }

    /// Ouvre le prompteur sur le panneau des réponses (commande du lanceur).
    func showAnswers() {
        show()
        model.openAnswers()
    }

    func hide() {
        model.pause()
        model.closeAnswers()
        model.stopWatchingAudience()
        model.stopWatchingHeard()
        PrompterListener.shared.stop()
        PrompterListener.shared.clear()
        removeMonitors()
        panel?.orderOut(nil)
    }

    private func build() {
        let frame = UserDefaults.standard.string(forKey: "prompterFrame").map(NSRectFromString)
            ?? NSRect(x: 0, y: 0, width: 660, height: 230)
        let panel = PrompterPanel(contentRect: frame, styleMask: [.borderless, .resizable, .nonactivatingPanel],
                                  backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = minimumLevel ?? Self.normalLevel
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.isMovableByWindowBackground = true
        panel.minSize = NSSize(width: 380, height: 140)
        // Invisible pour le partage d'écran et les captures.
        panel.sharingType = .none
        panel.delegate = self
        let hosting = NSHostingView(rootView: PrompterView(model: model, close: { [weak self] in self?.hide() })
            .environment(\.colorScheme, .dark))
        hosting.appearance = NSAppearance(named: .darkAqua)
        panel.contentView = hosting
        self.panel = panel
    }

    func windowDidMove(_ notification: Notification) { remember() }
    func windowDidResize(_ notification: Notification) { remember() }

    private func remember() {
        guard let panel, panel.isVisible else { return }
        UserDefaults.standard.set(NSStringFromRect(panel.frame), forKey: "prompterFrame")
        UserDefaults.standard.set(true, forKey: "prompterMoved")
    }

    private func installMonitors() {
        removeMonitors()
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, event.window === self.panel else { return event }
            return self.handle(event) ? nil : event
        }
        scrollMonitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
            guard let self, event.window === self.panel, !self.model.editing, !self.model.answersShown else { return event }
            self.model.scroll(by: event.scrollingDeltaY * (event.hasPreciseScrollingDeltas ? 1 : 12))
            return nil
        }
    }

    private func removeMonitors() {
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        if let scrollMonitor { NSEvent.removeMonitor(scrollMonitor) }
        keyMonitor = nil
        scrollMonitor = nil
    }

    /// Espace, ↑ ↓, ⌘E, ⌘L (écoute), ⌘↑ (début), ⇥ (réponses), Échap.
    private func handle(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection([.command, .shift, .option, .control])
        if flags == .command, event.keyCode == 14 { model.toggleEditing(); return true }
        if flags == .command, event.keyCode == 37 { model.toggleListening(); return true }
        if model.editing {
            if event.keyCode == 53 { model.toggleEditing(); return true }
            return false
        }
        if model.answersShown {
            // Le reste des touches va au champ de recherche.
            switch Int(event.keyCode) {
            case 53, 48: model.closeAnswers(); return true
            case 126: model.moveEntry(-1); return true
            case 125: model.moveEntry(1); return true
            case 36, 76: flags == .command ? model.refineEntry() : model.confirmEntry(); return true
            default: return false
            }
        }
        switch Int(event.keyCode) {
        case 48 where flags.isEmpty: model.openAnswers(); panel?.makeKey(); return true
        case 49: model.togglePlay(); return true
        case 126 where flags == .command: model.restart(); return true
        case 125 where flags == .command: model.jumpToQuestions(); return true
        case 126: model.faster(); return true
        case 125: model.slower(); return true
        case 53: hide(); return true
        default: return false
        }
    }
}

struct PrompterView: View {
    @ObservedObject var model: PrompterModel
    @ObservedObject private var listener = PrompterListener.shared
    let close: () -> Void
    @StateObject private var hover = PrompterHover()

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 26, style: .continuous)
        ZStack(alignment: .top) {
            if model.editing {
                editor
            } else if model.answersShown {
                PrompterAnswersView(model: model)
            } else {
                reader
            }
            if hover.on || model.editing || !model.playing { controls.transition(.opacity) }
            if let message = model.message {
                Text(message)
                    .font(.system(size: 11.5, weight: .medium)).foregroundStyle(.white)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 14).padding(.vertical, 7)
                    .background(Capsule().fill(Color.black.opacity(0.75)))
                    .overlay(Capsule().strokeBorder(Color.white.opacity(0.12)))
                    .padding(.horizontal, 20)
                    .frame(maxHeight: .infinity, alignment: .bottom).padding(.bottom, 12)
                    .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.2), value: model.message)
        .clipShape(shape)
        .background(shape.fill(Color.black.opacity(0.55)))
        .nacreGlass(shape)
        .onHover { inside in withAnimation(.easeOut(duration: 0.15)) { hover.on = inside } }
    }

    /// Le texte qui défile, avec une ligne de lecture au premier tiers et des bords estompés.
    private var reader: some View {
        GeometryReader { proxy in
            Text(styled)
                .font(.system(size: model.fontSize, weight: .semibold, design: .rounded))
                .lineSpacing(model.fontSize * 0.35)
                .foregroundStyle(.white)
                .multilineTextAlignment(.center)
                .frame(width: proxy.size.width - 56)
                .fixedSize(horizontal: false, vertical: true)
                .background(GeometryReader { text in
                    Color.clear.preference(key: PrompterHeightKey.self, value: text.size.height)
                })
                .offset(y: proxy.size.height * 0.33 - model.offset)
                .frame(width: proxy.size.width, height: proxy.size.height, alignment: .top)
                .onPreferenceChange(PrompterHeightKey.self) { model.contentHeight = $0 }
                .onAppear { model.viewportHeight = proxy.size.height }
                .onChange(of: proxy.size.height) { model.viewportHeight = $0 }
        }
        .mask(LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.22),
                                     .init(color: .black, location: 0.78), .init(color: .clear, location: 1)],
                             startPoint: .top, endPoint: .bottom))
        .overlay(alignment: .top) {
            GeometryReader { proxy in
                Capsule().fill(Nacre.glow.opacity(0.55)).frame(width: 4, height: model.fontSize * 1.3)
                    .offset(x: 14, y: proxy.size.height * 0.33)
            }
            .allowsHitTesting(false)
        }
    }

    /// Les questions préparées ressortent en violet, la ligne de séparation en petit.
    private var styled: AttributedString {
        var out = AttributedString()
        for (i, line) in model.text.components(separatedBy: "\n").enumerated() {
            var part = AttributedString((i > 0 ? "\n" : "") + line)
            if line.hasPrefix("Q : ") {
                part.foregroundColor = Color(red: 0.78, green: 0.72, blue: 1.0)
            } else if line.hasPrefix(PrompterModel.sourcePrefix) {
                part.foregroundColor = Color.green.opacity(0.7)
                part.font = .system(size: model.fontSize * 0.55, weight: .medium, design: .rounded)
            } else if line == PrompterModel.questionsMarker {
                part.foregroundColor = Color.white.opacity(0.45)
                part.font = .system(size: model.fontSize * 0.6, weight: .medium, design: .rounded)
            }
            out += part
        }
        return out
    }

    private var editor: some View {
        TextEditor(text: $model.text)
            .font(.system(size: 15, design: .rounded))
            .scrollContentBackground(.hidden)
            .padding(.horizontal, 18).padding(.top, 46).padding(.bottom, 14)
    }

    private var controls: some View {
        HStack(spacing: 8) {
            if !model.editing, !model.answersShown {
                control(model.playing ? "pause.fill" : "play.fill", help: "Lecture ou pause (Espace)") { model.togglePlay() }
                control("backward.end.fill", help: "Revenir au début (⌘↑)") { model.restart() }
                Text("\(Int(model.speed))").font(.system(size: 11, weight: .semibold).monospacedDigit())
                    .foregroundStyle(.secondary).frame(minWidth: 22)
                control("tortoise.fill", help: "Moins vite (↓)") { model.slower() }
                control("hare.fill", help: "Plus vite (↑)") { model.faster() }
                control("textformat.size.smaller", help: "Texte plus petit") { model.fontSize = max(14, model.fontSize - 2) }
                control("textformat.size.larger", help: "Texte plus grand") { model.fontSize = min(48, model.fontSize + 2) }
            }
            Spacer()
            if model.preparing {
                ProgressView().controlSize(.small)
                Text("\(OnlineAI.title ?? String(localized: "L'IA")) prépare les questions…").font(.system(size: 10.5)).foregroundStyle(.secondary)
            } else {
                control("sparkles", help: "Préparer les questions probables du public avec \(OnlineAI.title ?? String(localized: "l'IA"))") {
                    model.prepareQuestions()
                }
                if !model.editing {
                    control(listener.state == .off ? "ear" : "ear.fill", active: listener.isOn,
                            help: listener.state == .off
                                ? "Écouter le son de l'ordinateur : chaque question entendue affiche sa réponse (⌘L)"
                                : "Arrêter l'écoute du son de l'ordinateur (⌘L)") {
                        model.toggleListening()
                    }
                    control(model.answersShown ? "text.alignleft" : "questionmark.bubble",
                            help: model.answersShown ? "Revenir aux notes (⇥ ou Échap)" : "Réponses anticipées : retrouver ou demander une réponse (⇥)") {
                        model.toggleAnswers()
                    }
                }
            }
            Label("Invisible au partage d'écran", systemImage: "eye.slash")
                .font(.system(size: 10.5, weight: .medium)).foregroundStyle(.secondary)
            control(model.editing ? "checkmark" : "pencil", help: model.editing ? "Terminer (⌘E)" : "Modifier le texte (⌘E)") {
                model.toggleEditing()
            }
            control("xmark", help: Shortcut.prompter.keys.isEmpty ? "Fermer (Échap)" : "Fermer (Échap ou \(Shortcut.prompter.keys))", action: close)
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .background(LinearGradient(colors: [.black.opacity(0.65), .clear], startPoint: .top, endPoint: .bottom))
    }

    private func control(_ symbol: String, active: Bool = false, help: LocalizedStringKey, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(active ? Nacre.glow : Color.primary)
                .frame(width: 26, height: 26)
                .background(Circle().fill(active ? Nacre.glow.opacity(0.22) : Color.white.opacity(0.08)))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .nacreHover(Circle(), fill: false)
        .named(help)
    }
}

private final class PrompterHover: ObservableObject {
    @Published var on = false
}

private struct PrompterHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}
