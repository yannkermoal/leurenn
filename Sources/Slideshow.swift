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
        let bySeparator = lines.contains { isSeparator($0) }
        var chunks: [[String]] = [[]]
        var inCode = false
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
/// V : suivre ma voix · C : coach en direct · Q : QR des questions du public · Échap : quitter.
final class SlideShow: ObservableObject {
    static let shared = SlideShow()

    @Published private(set) var slides: [Slide] = []
    @Published private(set) var index = 0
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

    func next() { go(to: index + 1) }
    func previous() { go(to: index - 1) }

    func go(to newIndex: Int) {
        guard !slides.isEmpty else { return }
        let clamped = max(0, min(slides.count - 1, newIndex))
        guard clamped != index else { return }
        withAnimation(.easeInOut(duration: 0.28)) { index = clamped }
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
                    SlideView(slide: slide, unit: unit)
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
                ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                    blockView(block)
                }
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .minimumScaleFactor(0.5)
        }
    }

    enum Block {
        case text(String, indent: Int, marker: String?)
        case heading(String)
        case code([String])
        case gap
    }

    /// Lignes regroupées en blocs : puces, sous-titres, code, paragraphes.
    var blocks: [Block] {
        var result: [Block] = []
        var code: [String]?
        for line in slide.lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") {
                if let lines = code { result.append(.code(lines)); code = nil } else { code = [] }
                continue
            }
            if code != nil { code?.append(line); continue }
            if trimmed.isEmpty {
                if case .gap = result.last {} else if !result.isEmpty { result.append(.gap) }
                continue
            }
            let indent = (line.prefix { $0 == " " || $0 == "\t" }.reduce(0) { $0 + ($1 == "\t" ? 4 : 1) }) / 2
            if SlideParser.headingLevel(trimmed) != nil {
                result.append(.heading(String(trimmed.drop { $0 == "#" }).trimmingCharacters(in: .whitespaces)))
            } else if trimmed.hasPrefix("- [ ] ") || trimmed.hasPrefix("* [ ] ") {
                result.append(.text(String(trimmed.dropFirst(6)), indent: indent, marker: "○"))
            } else if trimmed.lowercased().hasPrefix("- [x] ") || trimmed.lowercased().hasPrefix("* [x] ") {
                result.append(.text(String(trimmed.dropFirst(6)), indent: indent, marker: "✓"))
            } else if let first = trimmed.first, "-*+•".contains(first), trimmed.dropFirst().first == " " {
                result.append(.text(String(trimmed.dropFirst(2)), indent: indent, marker: "•"))
            } else if let dot = trimmed.firstIndex(where: { $0 == "." || $0 == ")" }),
                      trimmed[..<dot].allSatisfy(\.isNumber), !trimmed[..<dot].isEmpty,
                      trimmed[trimmed.index(after: dot)...].first == " " {
                result.append(.text(String(trimmed[trimmed.index(dot, offsetBy: 2)...]), indent: indent,
                                    marker: String(trimmed[...dot])))
            } else if trimmed.hasPrefix("> ") {
                result.append(.text(String(trimmed.dropFirst(2)), indent: indent, marker: "❝"))
            } else {
                result.append(.text(trimmed, indent: indent, marker: nil))
            }
        }
        if let lines = code { result.append(.code(lines)) }
        return result
    }

    @ViewBuilder
    func blockView(_ block: Block) -> some View {
        switch block {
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

    static func request(for text: String) -> String {
        """
        Transforme ce contenu en diaporama Markdown :
        - une première diapo de titre : « # Titre » seul ;
        - puis une diapo par idée, chacune commence par « ## Titre court » ;
        - 3 à 5 puces courtes par diapo (« - »), 12 mots au plus par puce, sans phrase complète inutile ;
        - sous chaque diapo, une ligne « Note : … » avec ce que l'orateur dit à voix haute (2 phrases au plus) ;
        - 6 à 12 diapos au total, la dernière pour conclure (« ## Ce qu'il faut retenir » ou « ## Merci ») ;
        - n'invente aucun chiffre, nom ou fait absent du contenu.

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
                                                         maxTokens: 4000)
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
