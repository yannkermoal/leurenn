import AppKit
import SwiftUI

/// Une diapo : un titre, des lignes Markdown, et les notes de l'orateur (lignes « Note : … », jamais affichées).
struct Slide: Equatable {
    var title: String?
    var lines: [String]
    var notes: [String]

    var isTitleOnly: Bool { lines.allSatisfy { $0.trimmingCharacters(in: .whitespaces).isEmpty } }
}

enum SlideParser {
    /// Découpe un texte Markdown en diapos : à chaque ligne « --- » s'il y en a, sinon à chaque titre « # » ou « ## ».
    static func parse(_ markdown: String) -> [Slide] {
        let lines = markdown.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        // Un « --- » dans un bloc de code (l'en-tête d'un schéma) ne coupe pas les diapos.
        var inCode = false
        let bySeparator = lines.contains {
            if $0.trimmingCharacters(in: .whitespaces).hasPrefix("```") { inCode.toggle() }
            return !inCode && isSeparator($0)
        }
        inCode = false
        var chunks: [[String]] = [[]]
        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") { inCode.toggle() }
            if !inCode {
                if bySeparator, isSeparator(line) { chunks.append([]); continue }
                if !bySeparator, headingLevel(trimmed).map({ $0 <= 2 }) == true, chunks[chunks.count - 1].contains(where: hasText) {
                    chunks.append([])
                }
            }
            chunks[chunks.count - 1].append(line)
        }
        return chunks.compactMap { slide(from: $0) }
    }

    private static func slide(from chunk: [String]) -> Slide? {
        var title: String?
        var body: [String] = []
        var notes: [String] = []
        var inCode = false
        for line in chunk {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") { inCode.toggle() }
            if !inCode, title == nil, body.allSatisfy({ !hasText($0) }), let level = headingLevel(trimmed), level <= 2 {
                title = String(trimmed.drop { $0 == "#" }).trimmingCharacters(in: .whitespaces)
                continue
            }
            if !inCode, let note = speakerNote(trimmed) { notes.append(note); continue }
            body.append(line)
        }
        // Lignes vides en tête et en fin retirées.
        while let first = body.first, !hasText(first) { body.removeFirst() }
        while let last = body.last, !hasText(last) { body.removeLast() }
        guard title != nil || !body.isEmpty else { return nil }
        return Slide(title: title, lines: body, notes: notes)
    }

    static func isSeparator(_ line: String) -> Bool {
        let t = line.trimmingCharacters(in: .whitespaces)
        return t.count >= 3 && t.allSatisfy { $0 == "-" }
    }

    static func headingLevel(_ trimmed: String) -> Int? {
        let hashes = trimmed.prefix { $0 == "#" }.count
        guard hashes > 0, hashes <= 6, trimmed.dropFirst(hashes).first == " " else { return nil }
        return hashes
    }

    /// « Note : texte », « Notes: texte » ou « % texte » : pour l'orateur seulement.
    static func speakerNote(_ trimmed: String) -> String? {
        if trimmed.hasPrefix("% ") { return String(trimmed.dropFirst(2)) }
        let lower = trimmed.lowercased()
        for prefix in ["notes :", "notes:", "note :", "note:"] where lower.hasPrefix(prefix) {
            return trimmed.dropFirst(prefix.count).trimmingCharacters(in: .whitespaces)
        }
        return nil
    }

    private static func hasText(_ line: String) -> Bool { !line.trimmingCharacters(in: .whitespaces).isEmpty }
}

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
                background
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

    private var background: some View {
        ZStack {
            Color(red: 0.035, green: 0.035, blue: 0.06)
            RadialGradient(colors: [Color(nsColor: Nacre.spectrum[1]).opacity(0.16), .clear],
                           center: .topLeading, startRadius: 0, endRadius: 900)
            RadialGradient(colors: [Color(nsColor: Nacre.spectrum[0]).opacity(0.08), .clear],
                           center: .bottomTrailing, startRadius: 0, endRadius: 800)
        }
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

private struct SlideView: View {
    let slide: Slide
    let unit: CGFloat
    let step: Int
    private let blocks: [SlideBlock]

    init(slide: Slide, unit: CGFloat, step: Int) {
        self.slide = slide
        self.unit = unit
        self.step = step
        blocks = slide.blocks
    }

    var body: some View {
        if slide.isTitleOnly {
            VStack(spacing: unit * 0.8) {
                Text(inline(slide.title ?? ""))
                    .font(.system(size: unit * 3.2, weight: .bold, design: .rounded))
                    .multilineTextAlignment(.center)
                Capsule().fill(LinearGradient(colors: Nacre.spectrumColors, startPoint: .leading, endPoint: .trailing))
                    .frame(width: unit * 5, height: unit * 0.18)
            }
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            VStack(alignment: .leading, spacing: unit * 0.55) {
                if let title = slide.title {
                    Text(inline(title))
                        .font(.system(size: unit * 2.1, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                        .padding(.bottom, unit * 0.6)
                }
                if let beside {
                    HStack(alignment: .top, spacing: unit * 1.6) {
                        VStack(alignment: .leading, spacing: unit * 0.55) { list(beside.text) }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        blockView(beside.figure).frame(maxWidth: .infinity)
                    }
                } else {
                    list(blocks)
                    if !blocks.contains(where: \.isFigure) { Spacer(minLength: 0) }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .minimumScaleFactor(0.5)
        }
    }

    private func list(_ blocks: [SlideBlock]) -> some View {
        ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in blockView(block) }
    }

    /// Un seul schéma, plus haut que large, avec du texte : ils se mettent côte à côte.
    private var beside: (text: [SlideBlock], figure: SlideBlock)? {
        guard blocks.filter(\.isFigure).count == 1, let place = blocks.firstIndex(where: \.isFigure),
              case .visual(let visual, _) = blocks[place], visual.standsUp else { return nil }
        var text = blocks
        text.remove(at: place)
        guard text.contains(where: { if case .gap = $0 { return false } else { return true } }) else { return nil }
        return (text, blocks[place])
    }

    /// Plusieurs schémas se dévoilent l'un après l'autre.
    private func reveal(of code: String) -> Int {
        var left = step
        for case .visual(let visual, let other) in blocks {
            if other == code { return max(1, left) }
            left -= visual.steps - 1
        }
        return .max
    }

    @ViewBuilder
    func blockView(_ block: SlideBlock) -> some View {
        switch block {
        case .visual(let visual, let code):
            SlideFigure(content: .visual(visual, code: code), unit: unit, step: reveal(of: code))
        case .table(let table):
            SlideFigure(content: .table(table), unit: unit)
        case .gap:
            Color.clear.frame(height: unit * 0.4)
        case .heading(let text):
            Text(inline(text))
                .font(.system(size: unit * 1.35, weight: .semibold, design: .rounded))
                .foregroundStyle(Color(nsColor: Nacre.spectrum[0]).opacity(0.9))
                .padding(.top, unit * 0.3)
        case .code(let lines):
            Text(lines.joined(separator: "\n"))
                .font(.system(size: unit * 0.95, design: .monospaced))
                .foregroundStyle(Color.white.opacity(0.88))
                .padding(unit * 0.8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: unit * 0.5, style: .continuous).fill(Color.white.opacity(0.06)))
                .overlay(RoundedRectangle(cornerRadius: unit * 0.5, style: .continuous).stroke(Color.white.opacity(0.08)))
        case .text(let text, let indent, let marker):
            HStack(alignment: .firstTextBaseline, spacing: unit * 0.55) {
                if let marker {
                    Text(marker)
                        .font(.system(size: unit * (marker.count > 1 ? 1.1 : 1.2), weight: .semibold, design: .rounded))
                        .foregroundStyle(Color(nsColor: Nacre.spectrum[1]))
                        .frame(minWidth: unit * 0.9, alignment: .leading)
                }
                Text(inline(text))
                    .font(.system(size: unit * (indent > 0 ? 1.1 : 1.3), weight: .regular))
                    .foregroundStyle(Color.white.opacity(indent > 0 ? 0.72 : 0.9))
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.leading, CGFloat(indent) * unit * 1.6)
        }
    }

    /// Gras, italique, code et liens Markdown dans une ligne.
    func inline(_ text: String) -> AttributedString {
        (try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
            ?? AttributedString(text)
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
