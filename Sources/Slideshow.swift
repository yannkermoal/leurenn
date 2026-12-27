import AppKit
import SwiftUI

/// Diaporama plein écran à partir d'un post-it (ou de tout texte Markdown).
/// → Espace ↓ clic : suivante · ← ↑ clic droit : précédente · Début / Fin · D : dessiner · R : répétition · S : sous-titres ·
/// V : suivre ma voix · C : coach en direct · Q : QR des questions du public · E : schémas pas à pas · Échap : quitter.
final class SlideShow: ObservableObject {
    static let shared = SlideShow()

    @Published private(set) var slides: [Slide] = []
    @Published private(set) var index = 0
    /// Étape du dévoilement des schémas sur la diapo en cours ; `Int.max` : tout est affiché.
    @Published private(set) var step = Int.max
    /// Dévoiler les schémas pas à pas (E, ou Réglages › Effets).
    static var reveals: Bool {
        get { UserDefaults.standard.bool(forKey: "slideReveals") }
        set { UserDefaults.standard.set(newValue, forKey: "slideReveals") }
    }
    @Published private(set) var started = Date()
    /// QR code des questions du public affiché sur les diapos (Q).
    @Published private(set) var showsAudienceQR = false
    /// Dernier diaporama présenté (pour la page de partage).
    private(set) var lastMarkdown: String?
    /// Heure d'affichage de la diapo en cours.
    @Published private(set) var shownAt = Date()
    private var window: NSWindow?
    private var keyMonitor: Any?
    private var mouseMonitor: Any?

    var isOn: Bool { window != nil }
    var current: Slide? { slides.indices.contains(index) ? slides[index] : nil }

    /// Prépare les diapos sans rien afficher ; faux si le texte est vide.
    @discardableResult
    func load(_ markdown: String) -> Bool {
        let parsed = SlideParser.parse(markdown)
        guard !parsed.isEmpty else { return false }
        slides = parsed
        lastMarkdown = markdown
        index = 0
        step = Self.reveals ? 1 : .max
        started = Date()
        shownAt = started
        return true
    }

    func present(_ markdown: String) {
        stop()
        guard load(markdown) else {
            Toast.show(icon: "play.rectangle", title: String(localized: "Diaporama"), message: String(localized: "Ce post-it est vide."), autoHide: 2.5)
            return
        }
        let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
        guard let screen else { return }
        let window = SlideWindow(contentRect: screen.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        // Au-dessus de la barre des menus et du Dock ; le dessin et les touches restent par-dessus.
        window.level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 1)
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        window.isOpaque = true
        window.backgroundColor = .black
        window.hasShadow = false
        let hosting = NSHostingView(rootView: SlideShowView(show: self).environment(\.colorScheme, .dark))
        hosting.appearance = NSAppearance(named: .darkAqua)
        window.contentView = hosting
        window.setFrame(screen.frame, display: true)
        AppFront.show(window)
        self.window = window
        Awake.show("slides", true)
        PrompterController.shared.keepAbove(window.level)
        installMonitors()
        NotificationCenter.default.post(name: .slideShowChanged, object: nil)
    }

    func toggleAudienceQR() {
        if !RemoteControl.shared.isOn { RemoteControl.shared.start(audience: true, window: false) }
        withAnimation(.easeOut(duration: 0.2)) { showsAudienceQR.toggle() }
    }

    /// Le morceau suivant du schéma, sinon la diapo suivante.
    func next() {
        if let steps = current?.steps, step < steps { reveal(step + 1) } else { go(to: index + 1) }
    }

    /// Revient d'une étape, sinon à la diapo d'avant, tout affichée.
    func previous() {
        if step > 1, step != .max { reveal(min(step, current?.steps ?? 1) - 1) } else { go(to: index - 1) }
    }

    private func reveal(_ newStep: Int) {
        withAnimation(.easeOut(duration: 0.3)) { step = max(1, newStep) }
    }

    func toggleReveals() {
        Self.reveals.toggle()
        reveal(Self.reveals ? 1 : .max)
        Toast.show(icon: "square.stack.3d.up", title: String(localized: "Schémas pas à pas"),
                   message: Self.reveals ? String(localized: "Chaque clic dévoile la suite du schéma.") : String(localized: "Les schémas s'affichent d'un coup."), autoHide: 2.5)
    }

    func go(to newIndex: Int) {
        guard !slides.isEmpty else { return }
        let clamped = max(0, min(slides.count - 1, newIndex))
        guard clamped != index else { return }
        let forward = clamped > index
        withAnimation(.easeInOut(duration: 0.28)) {
            index = clamped
            step = Self.reveals ? (forward ? 1 : slides[clamped].steps) : .max
        }
        shownAt = Date()
        NotificationCenter.default.post(name: .slideShowChanged, object: nil)
    }

    func stop() {
        guard let window else { return }
        if VoiceFollow.shared.isOn { VoiceFollow.shared.toggle() }
        if OverlayManager.shared.isDrawing { OverlayManager.shared.toggleDrawing() }
        removeMonitors()
        window.orderOut(nil)
        self.window = nil
        Awake.show("slides", false)
        PrompterController.shared.keepAbove(nil)
        NotificationCenter.default.post(name: .slideShowChanged, object: nil)
    }

    private func installMonitors() {
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, self.isOn else { return event }
            // Pendant le dessin, les touches vont aux outils (Échap termine le dessin, pas le diaporama).
            if OverlayManager.shared.isDrawing { return event }
            return self.handle(event) ? nil : event
        }
        mouseMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseUp, .rightMouseUp]) { [weak self] event in
            guard let self, self.isOn, event.window === self.window, !OverlayManager.shared.isDrawing else { return event }
            event.type == .rightMouseUp ? self.previous() : self.next()
            return event
        }
    }

    private func removeMonitors() {
        [keyMonitor, mouseMonitor].compactMap { $0 }.forEach(NSEvent.removeMonitor)
        keyMonitor = nil
        mouseMonitor = nil
    }

    func handle(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection([.command, .control, .option])
        guard flags.isEmpty else { return false }
        switch event.keyCode {
        case 124, 125, 121, 49, 36, 76: next()          // → ↓ Page suivante, Espace, ↩
        case 123, 126, 116, 51: previous()              // ← ↑ Page précédente, ⌫
        case 115: go(to: 0)                             // Début
        case 119: go(to: slides.count - 1)              // Fin
        case 53: stop()                                 // Échap
        default:
            switch event.charactersIgnoringModifiers?.lowercased() {
            case "d": OverlayManager.shared.toggleDrawing()
            case "r": RehearsalCoach.shared.toggle()
            case "s": LiveCaptions.shared.toggle()
            case "v": VoiceFollow.shared.toggle()
            case "c": LiveCoach.shared.toggle()
            case "q": toggleAudienceQR()
            case "e": toggleReveals()
            case "n": next()
            case "p": previous()
            default: return false
            }
        }
        return true
    }
}

private final class SlideWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

extension Notification.Name {
    static let slideShowChanged = Notification.Name("slideShowChanged")
}

// MARK: Vue

struct SlideShowView: View {
    @ObservedObject var show: SlideShow
    @ObservedObject var remote = RemoteControl.shared

    var body: some View {
        GeometryReader { geo in
            let unit = min(geo.size.height / 30, geo.size.width / 48)
            ZStack {
                SlideBackground()
                if let slide = show.current {
                    SlideView(slide: slide, unit: unit, step: show.step)
                        .id(show.index)
                        .transition(.asymmetric(insertion: .opacity.combined(with: .offset(x: unit * 2)),
                                                removal: .opacity))
                        .padding(.horizontal, unit * 4.5)
                        .padding(.vertical, unit * 3)
                }
                VStack {
                    Spacer()
                    HStack(alignment: .bottom) {
                        Spacer()
                        Text("\(show.index + 1) / \(show.slides.count)")
                            .font(.system(size: unit * 0.7, weight: .medium, design: .rounded).monospacedDigit())
                            .foregroundStyle(Color.white.opacity(0.35))
                    }
                    .padding(.horizontal, unit * 1.6)
                    .padding(.bottom, unit * 1.1)
                    progress(width: geo.size.width)
                }
                if show.showsAudienceQR, let address = remote.publicAddress, let qr = RemoteControl.qrImage(address) {
                    VStack(spacing: unit * 0.4) {
                        Image(nsImage: qr).interpolation(.none).resizable().frame(width: unit * 6, height: unit * 6)
                        Text("Vos questions").font(.system(size: unit * 0.75, weight: .bold, design: .rounded)).foregroundStyle(.black)
                        if !remote.questions.isEmpty {
                            (remote.questions.count > 1 ? Text("\(remote.questions.count) posées") : Text("\(remote.questions.count) posée"))
                                .font(.system(size: unit * 0.55)).foregroundStyle(.black.opacity(0.6))
                        }
                    }
                    .padding(unit * 0.6)
                    .background(RoundedRectangle(cornerRadius: unit * 0.6, style: .continuous).fill(.white))
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
                    .padding(unit * 1.4)
                    .transition(.opacity.combined(with: .scale(scale: 0.9, anchor: .bottomLeading)))
                }
            }
        }
        .ignoresSafeArea()
    }

    private func progress(width: CGFloat) -> some View {
        let fraction = show.slides.count > 1 ? CGFloat(show.index) / CGFloat(show.slides.count - 1) : 1
        return ZStack(alignment: .leading) {
            Rectangle().fill(Color.white.opacity(0.06))
            Rectangle().fill(LinearGradient(colors: Nacre.spectrumColors, startPoint: .leading, endPoint: .trailing))
                .frame(width: width * fraction)
        }
        .frame(height: 3)
        .animation(.easeInOut(duration: 0.3), value: show.index)
    }
}

// MARK: Diapos par l'IA

/// Transforme un texte brut (notes, plan, article) en diaporama Markdown prêt à présenter, dans un nouveau post-it.
/// Passe par Claude, ou Gemini à défaut (Réglages › IA) ; seul le texte du post-it est envoyé.
enum SlideAI {
    static let instructions = """
        Tu prépares des présentations claires et percutantes, en français sauf si le texte est dans une autre langue.
        Tu réponds uniquement avec du Markdown, sans phrase d'introduction ni bloc de code autour.
        """.inAppLanguage

    /// Une ou deux diapos illustrées, si les dessins sont permis dans Réglages › IA.
    private static var visuals: String {
        guard ClaudeConfig.drawsVisuals else { return "" }
        return """

            - quand un dessin se comprend mieux que des puces (étapes, architecture, échanges, dates, chiffres), la diapo \
            contient son titre, deux puces au plus, puis un dessin ; 3 diapos dessinées au plus, aucune si rien ne s'y prête ;
            - \(ClaudeAnswer.mermaidRule.replacingOccurrences(of: "en français", with: "dans la langue du contenu"))
            """
    }

    static func request(for text: String) -> String {
        """
        Transforme ce contenu en diaporama Markdown :
        - une première diapo de titre : « # Titre » seul ;
        - puis une diapo par idée, chacune commence par « ## Titre court » ;
        - 3 à 5 puces courtes par diapo (« - »), 12 mots au plus par puce, sans phrase complète inutile ;
        - sous chaque diapo, une ligne « Note : … » avec ce que l'orateur dit à voix haute (2 phrases au plus) ;
        - 6 à 12 diapos au total, la dernière pour conclure (« ## Ce qu'il faut retenir » ou « ## Merci ») ;
        - n'invente aucun chiffre, nom ou fait absent du contenu.\(visuals)

        Contenu :
        \(text)
        """
    }

    /// Garde seulement le Markdown (retire un éventuel bloc ```markdown autour).
    static func clean(_ answer: String) -> String {
        var text = answer.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("```") {
            text = text.components(separatedBy: "\n").dropFirst().joined(separator: "\n")
            if text.hasSuffix("```") { text = String(text.dropLast(3)) }
        }
        return text.trimmingCharacters(in: .whitespacesAndNewlines) + "\n"
    }

    static func generate(from note: PostIt) {
        guard !note.isEmpty else {
            Toast.show(icon: "sparkles", title: String(localized: "Diapos par l'IA"), message: String(localized: "Écrivez d'abord vos idées dans le post-it."), autoHide: 3)
            return
        }
        guard let provider = OnlineAI.title else {
            Toast.show(icon: "sparkles", title: String(localized: "Diapos par l'IA"),
                       message: String(localized: "Ajoutez une clé Claude ou Gemini dans Réglages › IA."), autoHide: 5)
            return
        }
        Toast.show(icon: "sparkles", title: String(localized: "Diapos par l'IA"), message: String(localized: "\(provider) prépare vos diapos…"), autoHide: 4)
        Task { @MainActor in
            do {
                let answer = try await OnlineAI.complete(system: instructions, prompt: request(for: String(note.text.prefix(60_000))),
                                                         maxTokens: 6000)
                let markdown = clean(answer)
                let slides = SlideParser.parse(markdown)
                guard slides.count >= 2 else { throw OnlineAI.Failure(message: String(localized: "La réponse ne ressemble pas à un diaporama.")) }
                PostItController.shared.addNote(text: markdown)
                Toast.show(icon: "play.rectangle.fill", title: String(localized: "Diaporama prêt"), message: String(localized: "\(slides.count) diapos dans un nouveau post-it."),
                           primary: (String(localized: "Présenter"), { SlideShow.shared.present(markdown) }), autoHide: 10)
            } catch {
                Toast.show(icon: "exclamationmark.triangle", title: String(localized: "Diapos par l'IA"), message: error.localizedDescription, autoHide: 8)
            }
        }
    }
}
