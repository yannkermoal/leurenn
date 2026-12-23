import AppKit
import AVFoundation
import Speech
import SwiftUI

/// Sous-titres en direct : ce que vous dites s'affiche en bas de l'écran, pour le public (et le partage d'écran).
/// Reconnaissance vocale d'Apple, sur le Mac quand la langue le permet ; rien n'est enregistré.
final class LiveCaptions: ObservableObject {
    static let shared = LiveCaptions()

    @Published private(set) var isOn = false
    /// Phrases déjà terminées (les deux dernières restent affichées) et phrase en cours.
    @Published private(set) var done: [String] = []
    @Published private(set) var current = ""
    /// Mots entendus avec leur heure (les 400 derniers) : diapos qui suivent la voix, coach en direct.
    private(set) var heard: [(time: Date, word: String)] = []
    @Published private(set) var heardCount = 0
    /// Qui a besoin de la reconnaissance : « captions » (sous-titres visibles), « voice », « coach ».
    private var clients: Set<String> = []
    private var wordsInRequest = 0

    private let engine = AVAudioEngine()
    private var recognizer: SFSpeechRecognizer?
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var restartTimer: Timer?
    private var silenceTimer: Timer?
    private var eraseTimer: Timer?
    private var window: NSPanel?
    private var mouseMonitors: [Any] = []
    /// La souris est sur le sous-titre : son bouton × apparaît.
    @Published var hovered = false
    /// Cadre du texte dans la fenêtre (origine en haut à gauche), pour savoir si la souris est dessus.
    fileprivate var textFrame = CGRect.zero

    /// Secondes sans un mot avant que le texte s'efface de l'écran ; la traduction arrive un peu après la voix.
    static var eraseDelay: TimeInterval { CaptionTranslation.isOn ? 5.5 : 4 }

    /// Traduction en cours, quand une langue est choisie.
    private(set) var translation: CaptionTranslation?
    /// Change à chaque traduction reçue.
    @Published private var translated = 0

    /// Sous-titres visibles affichés.
    var showsCaptions: Bool { clients.contains("captions") }

    func toggle() { showsCaptions ? release("captions") : require("captions") }
    func start() { require("captions") }
    func stop() { release("captions") }

    /// Démarre la reconnaissance pour `client` (sous-titres affichés seulement pour « captions »).
    func require(_ client: String) {
        clients.insert(client)
        if isOn { updateWindow(); NotificationCenter.default.post(name: .captionsChanged, object: nil); return }
        begin()
    }

    func release(_ client: String) {
        clients.remove(client)
        if clients.isEmpty { shutdown() } else { updateWindow() }
        NotificationCenter.default.post(name: .captionsChanged, object: nil)
    }

    func uses(_ client: String) -> Bool { clients.contains(client) }

    private func updateWindow() {
        if showsCaptions, isOn { if window == nil { showWindow() } } else { closeWindow() }
    }

    private func begin() {
        guard !isOn else { return }
        Task { @MainActor in
            let status = await withCheckedContinuation { cont in
                SFSpeechRecognizer.requestAuthorization { cont.resume(returning: $0) }
            }
            guard status == .authorized, await MicRecorder.permission() else {
                self.giveUp()
                Toast.show(icon: "captions.bubble", title: String(localized: "Sous-titres"),
                           message: String(localized: "Autorisez le micro et la reconnaissance vocale dans Réglages Système › Confidentialité."),
                           autoHide: 6)
                return
            }
            // Arrêtés pendant la demande d'autorisation : le micro ne s'ouvre pas.
            guard !self.clients.isEmpty, !self.isOn else { return }
            guard let recognizer = SFSpeechRecognizer(locale: Transcriber.locale), recognizer.isAvailable else {
                self.giveUp()
                Toast.show(icon: "captions.bubble", title: String(localized: "Sous-titres"),
                           message: String(localized: "La reconnaissance vocale d'Apple n'est pas disponible pour \(Transcriber.locale.identifier)."),
                           autoHide: 6)
                return
            }
            self.recognizer = recognizer
            let input = self.engine.inputNode
            let format = input.outputFormat(forBus: 0)
            guard format.sampleRate > 0 else {
                self.giveUp()
                Toast.show(icon: "mic.slash", title: String(localized: "Sous-titres"), message: String(localized: "Aucun micro disponible."), autoHide: 4)
                return
            }
            input.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] buffer, _ in
                self?.request?.append(buffer)
            }
            self.engine.prepare()
            do { try self.engine.start() } catch {
                input.removeTap(onBus: 0)
                self.giveUp()
                Toast.show(icon: "mic.slash", title: String(localized: "Sous-titres"), message: error.localizedDescription, autoHide: 5)
                return
            }
            self.isOn = true
            self.done = []
            self.current = ""
            self.translationChanged()
            self.beginRequest()
            // Apple limite une reconnaissance à environ une minute : une nouvelle prend le relais.
            let timer = Timer(timeInterval: 50, repeats: true) { [weak self] _ in self?.beginRequest() }
            RunLoop.main.add(timer, forMode: .common)
            self.restartTimer = timer
            self.heard = []
            self.updateWindow()
            NotificationCenter.default.post(name: .captionsChanged, object: nil)
        }
    }

    /// Démarrage impossible : plus personne n'est servi, et l'affichage le dit.
    private func giveUp() {
        clients.removeAll()
        NotificationCenter.default.post(name: .captionsChanged, object: nil)
    }

    private func shutdown() {
        guard isOn else { return }
        isOn = false
        translation = nil
        restartTimer?.invalidate()
        restartTimer = nil
        silenceTimer?.invalidate()
        eraseTimer?.invalidate()
        task?.cancel()
        task = nil
        request?.endAudio()
        request = nil
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        closeWindow()
        NotificationCenter.default.post(name: .captionsChanged, object: nil)
    }

    private func beginRequest() {
        guard isOn, let recognizer else { return }
        if !current.isEmpty { commit(current) }
        task?.finish()
        request?.endAudio()
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        request.addsPunctuation = true
        if recognizer.supportsOnDeviceRecognition { request.requiresOnDeviceRecognition = true }
        self.request = request
        wordsInRequest = 0
        task = recognizer.recognitionTask(with: request) { [weak self] result, _ in
            guard let self, let result else { return }
            DispatchQueue.main.async {
                guard self.request === request else { return }
                self.show(result.bestTranscription.formattedString)
                self.record(result.bestTranscription.segments.map(\.substring))
                if result.isFinal { self.commit(self.current) }
                self.scheduleSilence()
            }
        }
    }

    /// Ajoute les nouveaux mots de la reconnaissance en cours (elle renvoie toute la phrase à chaque fois).
    private func record(_ words: [String]) {
        guard words.count > wordsInRequest else { return }
        let now = Date()
        heard += words[wordsInRequest...].map { (now, $0) }
        if heard.count > 400 { heard.removeFirst(heard.count - 400) }
        wordsInRequest = words.count
        heardCount += 1
    }

    /// Ajoute des mots comme s'ils venaient d'être entendus (essais).
    func simulate(_ text: String, at time: Date = Date()) {
        heard += text.split(separator: " ").map { (time, String($0)) }
        heardCount += 1
    }

    private func commit(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        if !trimmed.isEmpty { done = Array((done + [trimmed]).suffix(2)) }
        current = ""
        translation?.update(done: done, current: current)
    }

    /// Une autre langue est choisie, ou les sous-titres démarrent. Si elle n'est pas sur le Mac, les mots prononcés restent affichés.
    func translationChanged() {
        translation = nil
        guard isOn, CaptionTranslation.isOn else { return }
        let target = CaptionTranslation.target
        Task { @MainActor in
            let ready = await CaptionTranslation.readiness(of: target)
            guard self.isOn, CaptionTranslation.isOn, CaptionTranslation.target == target else { return }
            guard ready == .ready else {
                Toast.show(icon: "captions.bubble", title: String(localized: "Sous-titres non traduits"),
                           message: String(localized: "Cette langue se télécharge une fois : Langue et région › Langues de traduction."),
                           primary: (String(localized: "Ouvrir les réglages du Mac"), { CaptionTranslation.openDownloads() }), autoHide: 8)
                return
            }
            self.translate(with: nil)
        }
    }

    /// `engine` : remplace la traduction d'Apple dans les essais.
    func translate(with engine: ((String) async -> String?)?) {
        translation = CaptionTranslation(translate: engine) { [weak self] in self?.translated += 1 }
        translation?.update(done: done, current: current)
    }

    /// Affiche la phrase en cours. Sans mot nouveau pendant quelques secondes, le texte s'efface.
    func show(_ text: String) {
        guard text != current else { return }
        current = text
        translation?.update(done: done, current: current)
        eraseTimer?.invalidate()
        let timer = Timer(timeInterval: Self.eraseDelay, repeats: false) { [weak self] _ in self?.erase() }
        RunLoop.main.add(timer, forMode: .common)
        eraseTimer = timer
    }

    private func erase() {
        // La reconnaissance repart de zéro : la phrase effacée ne revient pas avec le mot suivant.
        if !current.isEmpty { beginRequest() }
        current = ""
        done = []
        translation?.update(done: [], current: "")
        followMouse(NSEvent.mouseLocation)
    }

    /// Après 2,5 s sans parole, la phrase est close et une nouvelle reconnaissance démarre (texte plus court à l'écran).
    private func scheduleSilence() {
        silenceTimer?.invalidate()
        silenceTimer = Timer.scheduledTimer(withTimeInterval: 2.5, repeats: false) { [weak self] _ in
            guard let self, self.isOn, !self.current.isEmpty else { return }
            self.beginRequest()
        }
    }

    /// Les derniers mots, sur deux lignes au plus.
    static func visibleText(done: [String], current: String, limit: Int = 140) -> String {
        let all = (done + [current]).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.joined(separator: " ")
        guard all.count > limit else { return all }
        let tail = all.suffix(limit)
        if let space = tail.firstIndex(of: " ") { return "…" + tail[tail.index(after: space)...] }
        return "…" + tail
    }

    private func showWindow() {
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }) ?? NSScreen.main else { return }
        let width = min(screen.frame.width - 120, 1100)
        let frame = NSRect(x: screen.frame.midX - width / 2, y: screen.frame.minY + 60, width: width, height: 140)
        let panel = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 2)
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        panel.ignoresMouseEvents = true
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.contentView = NSHostingView(rootView: CaptionView(captions: self).environment(\.colorScheme, .dark))
        panel.orderFrontRegardless()
        window = panel
        // La fenêtre laisse passer les clics, sauf quand la souris est sur le texte : le bouton × répond alors.
        let moved: (NSEvent) -> Void = { [weak self] _ in self?.followMouse(NSEvent.mouseLocation) }
        if let monitor = NSEvent.addGlobalMonitorForEvents(matching: .mouseMoved, handler: moved) { mouseMonitors.append(monitor) }
        if let monitor = NSEvent.addLocalMonitorForEvents(matching: .mouseMoved, handler: { moved($0); return $0 }) { mouseMonitors.append(monitor) }
    }

    private func closeWindow() {
        mouseMonitors.forEach { NSEvent.removeMonitor($0) }
        mouseMonitors = []
        hovered = false
        window?.orderOut(nil)
        window = nil
    }

    private func followMouse(_ point: NSPoint) {
        guard let window else { return }
        let inside = !visibleText.isEmpty && Self.isOver(point, window: window.frame, text: textFrame)
        guard inside != hovered else { return }
        hovered = inside
        window.ignoresMouseEvents = !inside
    }

    /// `point` et `window` sont en coordonnées d'écran (origine en bas) ; `text` est compté depuis le haut de la fenêtre.
    static func isOver(_ point: NSPoint, window: NSRect, text: CGRect) -> Bool {
        // Le bouton × déborde un peu du coin.
        text.insetBy(dx: -12, dy: -12).contains(CGPoint(x: point.x - window.minX, y: window.maxY - point.y))
    }

    /// Ce que le public lit : la traduction si elle est en route, sinon les mots prononcés.
    var visibleText: String {
        guard let shown = translation?.shown(done: done, current: current) else { return Self.visibleText(done: done, current: current) }
        return Self.visibleText(done: shown.done, current: shown.current)
    }

    /// Les mots prononcés, sous la traduction.
    var originalText: String { translation != nil && CaptionTranslation.showsOriginal ? Self.visibleText(done: [], current: current.isEmpty ? done.last ?? "" : current, limit: 90) : "" }
}

extension Notification.Name {
    static let captionsChanged = Notification.Name("captionsChanged")
}

struct CaptionView: View {
    @ObservedObject var captions: LiveCaptions

    var body: some View {
        let text = captions.visibleText
        VStack {
            Spacer(minLength: 0)
            if !text.isEmpty {
                VStack(spacing: 4) {
                    Text(text)
                        .font(.system(size: 28, weight: .semibold, design: .rounded))
                        .foregroundStyle(.white)
                        .lineLimit(2)
                    if !captions.originalText.isEmpty {
                        Text(captions.originalText).font(.system(size: 16, weight: .medium, design: .rounded))
                            .foregroundStyle(.white.opacity(0.72)).lineLimit(1)
                    }
                }
                    .multilineTextAlignment(.center)
                    .shadow(color: .black.opacity(0.6), radius: 2, y: 1)
                    .padding(.horizontal, 22)
                    .padding(.vertical, 12)
                    .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Color.black.opacity(0.62)))
                    .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Color.white.opacity(0.08)))
                    .overlay(alignment: .topTrailing) {
                        if captions.hovered {
                            Button { captions.stop() } label: {
                                Image(systemName: "xmark").font(.system(size: 11, weight: .bold)).foregroundStyle(.white)
                                    .frame(width: 26, height: 26)
                                    .background(Circle().fill(Color(white: 0.12)))
                                    .overlay(Circle().strokeBorder(Color.white.opacity(0.35), lineWidth: 1))
                                    .contentShape(Circle())
                            }
                            .buttonStyle(.plain)
                            .help("Arrêter les sous-titres en direct")
                            .accessibilityLabel(Text("Arrêter les sous-titres en direct"))
                            .offset(x: 10, y: -10)
                        }
                    }
                    .background(GeometryReader { box in
                        let frame = box.frame(in: .named("captions"))
                        Color.clear.onAppear { captions.textFrame = frame }.onChange(of: frame) { captions.textFrame = $0 }
                    })
                    .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: text.isEmpty ? 0.5 : 0.15), value: text)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .coordinateSpace(name: "captions")
    }
}
