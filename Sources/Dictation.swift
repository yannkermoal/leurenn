import AppKit
import ApplicationServices
import Carbon
import SwiftUI

extension Notification.Name {
    static let dictationChanged = Notification.Name("TouchPresent.dictationChanged")
}

// MARK: - Raccourci de dictée

/// Raccourcis proposés : maintenir pour parler, relâcher pour coller (comme Hex).
enum DictationShortcut: String, CaseIterable, Identifiable {
    case optionSpace, controlOptionSpace, rightOption, rightCommand, fn

    var id: String { rawValue }

    var title: String {
        switch self {
        case .optionSpace: return String(localized: "⌥ Espace")
        case .controlOptionSpace: return String(localized: "⌃⌥ Espace")
        case .rightOption: return String(localized: "⌥ droite seule")
        case .rightCommand: return String(localized: "⌘ droite seule")
        case .fn: return String(localized: "fn 🌐 seule")
        }
    }

    /// Touche de modification seule (nécessite la surveillance de l'entrée).
    /// La frappe est-elle le raccourci de la dictée ? Il déclenche la dictée, il ne s'affiche pas à l'écran.
    func matches(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection([.command, .control, .option, .shift])
        switch self {
        case .optionSpace: return event.keyCode == 49 && flags == .option
        case .controlOptionSpace: return event.keyCode == 49 && flags == [.control, .option]
        default: return false
        }
    }

    var modifierKeyCode: Int64? {
        switch self {
        case .rightOption: return 61
        case .rightCommand: return 54
        case .fn: return 63
        default: return nil
        }
    }

    var flag: CGEventFlags {
        switch self {
        case .rightOption: return .maskAlternate
        case .rightCommand: return .maskCommand
        case .fn: return .maskSecondaryFn
        default: return []
        }
    }

    static var current: DictationShortcut { DictationShortcut(rawValue: Settings.shared.dictationShortcut) ?? .optionSpace }
}

// MARK: - Historique des dictées

struct DictationEntry: Codable, Identifiable, Equatable {
    var id = UUID()
    var date: Date
    var text: String
    var app: String?
    var duration: Double
    var model: String
}

enum DictationHistory {
    static var file: URL {
        ActivityStore.folder.deletingLastPathComponent().appendingPathComponent("Dictées.json")
    }

    static func load() -> [DictationEntry] {
        guard let data = try? Data(contentsOf: file) else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? decoder.decode([DictationEntry].self, from: data)) ?? []
    }

    static func save(_ entries: [DictationEntry]) {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted]
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? encoder.encode(entries).write(to: file, options: .atomic)
    }
}

// MARK: - Traitement du texte dicté (⇥)

/// Ce que l'on fait du texte dicté : ⇥ pendant la dictée passe au suivant (⇧⇥ revient en arrière).
enum DictationTreatment: String, CaseIterable {
    case paste, correct, email, bullets, english, postIt, launcher

    var title: String {
        switch self {
        case .paste: return String(localized: "Coller tel quel")
        case .correct: return String(localized: "Corriger puis coller")
        case .email: return String(localized: "En e-mail")
        case .bullets: return String(localized: "En liste à puces")
        case .english: return String(localized: "Traduire en anglais")
        case .postIt: return String(localized: "Nouveau post-it")
        case .launcher: return String(localized: "Dans le lanceur")
        }
    }

    var icon: String {
        switch self {
        case .paste: return "doc.on.clipboard"
        case .correct: return "checkmark.seal"
        case .email: return "envelope"
        case .bullets: return "list.bullet"
        case .english: return "character.bubble"
        case .postIt: return "note.text"
        case .launcher: return "magnifyingglass"
        }
    }

    /// Consigne pour l'IA, ou nil si le texte n'a pas besoin d'elle.
    var instruction: String? {
        let rules = " Réponds uniquement avec le texte final, sans introduction, sans guillemets ni commentaire."
        switch self {
        case .correct:
            return "Corrige l'orthographe, la grammaire et la ponctuation de ce texte dicté. Retire les hésitations (euh, ben…) et les répétitions, sans changer le sens ni le ton. Garde la langue d'origine." + rules
        case .email:
            return "Transforme ce texte dicté en un e-mail clair et poli : formule d'appel, paragraphes courts, formule de politesse. Garde la langue d'origine et n'invente aucun fait." + rules
        case .bullets:
            return "Transforme ce texte dicté en liste à puces concise (« - » en début de ligne), une idée par puce. Garde la langue d'origine et n'invente rien." + rules
        case .english:
            return "Traduis ce texte dicté en anglais naturel, en corrigeant les hésitations et les répétitions." + rules
        default:
            return nil
        }
    }

    /// Les traitements possibles : ceux qui passent par l'IA seulement si une IA est réglée.
    static var available: [DictationTreatment] {
        allCases.filter { $0.instruction == nil || ClaudeConfig.enabled }
    }
}

// MARK: - Dictée

/// Maintenir le raccourci pour parler, relâcher pour coller le texte là où l'on écrit.
/// Un appui bref verrouille l'enregistrement (mains libres) ; un nouvel appui l'arrête. Échap annule.
final class DictationController: ObservableObject {
    static let shared = DictationController()

    enum Phase: Equatable { case idle, recording, transcribing }

    @Published private(set) var phase: Phase = .idle
    @Published private(set) var level: Float = 0
    @Published private(set) var locked = false
    @Published private(set) var history: [DictationEntry] = DictationHistory.load()
    @Published var message: String?
    /// Traitement choisi avec ⇥ pendant la dictée, et s'il faut l'afficher sous l'orbe.
    @Published private(set) var treatment: DictationTreatment = .paste
    @Published private(set) var treatmentShown = false
    @Published private(set) var stage: String?
    private var tabIDs: [UInt32] = []

    private let recorder = MicRecorder()
    private var pressedAt: Date?
    private var targetApp: NSRunningApplication?
    private var hotKeyID: UInt32?
    private var escapeID: UInt32?
    private var orb: OrbWindow?
    private var tap: CFMachPort?
    private var tapSource: CFRunLoopSource?
    private var modifierDown = false
    private var tapRetry: Timer?

    var isActive: Bool { phase != .idle }

    // MARK: Raccourci

    private var installedShortcut: DictationShortcut?

    /// À appeler quand les réglages changent : ne réinstalle que si le raccourci a changé.
    func refreshShortcut() {
        if installedShortcut != DictationShortcut.current { installShortcut() }
    }

    /// Au premier lancement : propose de télécharger le modèle choisi (Parakeet Ultra par défaut).
    func offerModelDownloadOnce() {
        let model = TranscriptionModel(rawValue: Settings.shared.dictationModel) ?? .parakeetUltra
        let key = "offeredModel-" + model.rawValue
        guard model.state == .needsDownload, !UserDefaults.standard.bool(forKey: key) else { return }
        UserDefaults.standard.set(true, forKey: key)
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) {
            Toast.show(icon: "arrow.down.circle", title: String(localized: "Modèle de dictée · \(model.title)"),
                       message: String(localized: "Télécharger \(model.title) (\(model.downloadSize)) pour une dictée rapide et précise sur ce Mac ? En attendant, la transcription d'Apple est utilisée."),
                       primary: (String(localized: "Télécharger"), { ModelDownloader.shared.download(model) }),
                       secondary: (String(localized: "Plus tard"), {}), autoHide: 25)
        }
    }

    func installShortcut() {
        installedShortcut = DictationShortcut.current
        HotKeyCenter.shared.unregister(hotKeyID)
        hotKeyID = nil
        removeModifierTap()
        let shortcut = DictationShortcut.current
        if shortcut.modifierKeyCode != nil {
            installModifierTap()
        } else {
            let mods = UInt32(shortcut == .optionSpace ? optionKey : (optionKey | controlKey))
            hotKeyID = HotKeyCenter.shared.register(keyCode: kVK_Space, modifiers: mods,
                                                    onPress: { [weak self] in self?.keyDown() },
                                                    onRelease: { [weak self] in self?.keyUp() })
            if hotKeyID == nil { message = String(localized: "\(shortcut.title) est déjà utilisé par une autre app.") }
        }
    }

    /// Touche de modification seule : on écoute le clavier (lecture seule, autorisation « Surveillance de l'entrée »).
    private func installModifierTap() {
        let mask = CGEventMask(1 << CGEventType.flagsChanged.rawValue) | CGEventMask(1 << CGEventType.keyDown.rawValue)
        let callback: CGEventTapCallBack = { _, type, event, refcon in
            if let refcon {
                let me = Unmanaged<DictationController>.fromOpaque(refcon).takeUnretainedValue()
                me.handleTap(type: type, event: event)
            }
            return Unmanaged.passUnretained(event)
        }
        guard let newTap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .listenOnly,
                                             eventsOfInterest: mask, callback: callback,
                                             userInfo: Unmanaged.passUnretained(self).toOpaque()) else {
            // Pas encore autorisé : on réessaie sans relancer l'app.
            tapRetry?.invalidate()
            tapRetry = Timer.scheduledTimer(withTimeInterval: 3, repeats: false) { [weak self] _ in
                guard let self, DictationShortcut.current.modifierKeyCode != nil, self.tap == nil else { return }
                self.installModifierTap()
            }
            return
        }
        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, newTap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: newTap, enable: true)
        tap = newTap
        tapSource = source
    }

    private func removeModifierTap() {
        tapRetry?.invalidate()
        if let tap { CGEvent.tapEnable(tap: tap, enable: false) }
        if let tapSource { CFRunLoopRemoveSource(CFRunLoopGetMain(), tapSource, .commonModes) }
        tap = nil
        tapSource = nil
        modifierDown = false
    }

    var needsInputMonitoring: Bool { DictationShortcut.current.modifierKeyCode != nil && tap == nil }

    private func handleTap(type: CGEventType, event: CGEvent) {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return
        }
        let shortcut = DictationShortcut.current
        guard let code = shortcut.modifierKeyCode else { return }
        if type == .keyDown {
            // La touche sert de modificateur (⌥ + lettre…) : ce n'est pas une dictée.
            if modifierDown, phase == .recording, !locked, event.getIntegerValueField(.keyboardEventKeycode) != 48,
               (pressedAt.map { Date().timeIntervalSince($0) } ?? 9) < 1 {
                DispatchQueue.main.async { self.cancel() }
            }
            return
        }
        guard event.getIntegerValueField(.keyboardEventKeycode) == code else { return }
        let down = event.flags.contains(shortcut.flag)
        guard down != modifierDown else { return }
        modifierDown = down
        DispatchQueue.main.async { down ? self.keyDown() : self.keyUp() }
    }

    // MARK: Appui / relâchement

    private func keyDown() {
        switch phase {
        case .idle:
            pressedAt = Date()
            start()
        case .recording where locked:
            finish()
        default:
            break
        }
    }

    private func keyUp() {
        guard phase == .recording, !locked, let pressedAt else { return }
        if Date().timeIntervalSince(pressedAt) < 0.3 {
            // Appui bref : mains libres jusqu'au prochain appui.
            locked = true
            playSound("Pop")
        } else {
            finish()
        }
    }

    /// Bouton du panneau : démarre une dictée mains libres, ou l'arrête.
    func toggleHandsFree() {
        if phase == .recording { finish(); return }
        guard phase == .idle else { return }
        start()
        locked = true
    }

    // MARK: Enregistrement

    private func start() {
        guard phase == .idle else { return }
        if MeetingRecorder.shared.isRecording {
            message = String(localized: "Une réunion est en cours d'enregistrement.")
            showMessageToast()
            return
        }
        targetApp = NSWorkspace.shared.frontmostApplication
        let model = TranscriptionModel.current
        if model.isGGUF, let file = model.modelFile { GGUFEngine.shared.preload(file.path) }
        locked = false
        phase = .recording
        level = 0
        treatment = .paste
        treatmentShown = false
        stage = nil
        registerTab()
        showOrb()
        changed()
        Task { @MainActor in
            guard await MicRecorder.permission() else {
                self.fail(String(localized: "Autorisez le micro pour Touch Present dans Réglages Système › Confidentialité."))
                return
            }
            guard self.phase == .recording else { return }
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("dictee-\(UUID().uuidString).wav")
            self.recorder.onLevel = { [weak self] in self?.level = $0 }
            do {
                try self.recorder.start(to: url)
                self.playSound("Tink")
                self.escapeID = HotKeyCenter.shared.register(keyCode: kVK_Escape, modifiers: 0,
                                                             onPress: { [weak self] in self?.cancel() })
            } catch {
                self.fail(error.localizedDescription)
            }
        }
    }

    /// ⇥ (avec ou sans ⌥, ⌃⌥, ⇧) pendant la dictée : choisir ce que l'on fait du texte.
    private func registerTab() {
        releaseTab()
        let base = [0, optionKey, optionKey | controlKey]
        for mods in base {
            if let id = HotKeyCenter.shared.register(keyCode: kVK_Tab, modifiers: UInt32(mods),
                                                     onPress: { [weak self] in self?.nextTreatment(1) }) { tabIDs.append(id) }
            if let id = HotKeyCenter.shared.register(keyCode: kVK_Tab, modifiers: UInt32(mods | shiftKey),
                                                     onPress: { [weak self] in self?.nextTreatment(-1) }) { tabIDs.append(id) }
        }
    }

    private func releaseTab() {
        tabIDs.forEach { HotKeyCenter.shared.unregister($0) }
        tabIDs = []
    }

    func nextTreatment(_ step: Int) {
        guard phase != .idle, stage == nil else { return }
        let list = DictationTreatment.available
        let i = list.firstIndex(of: treatment) ?? 0
        // Le premier ⇥ montre le choix actuel puis passe au suivant : on voit tout de suite que ça marche.
        treatment = list[(i + step + list.count) % list.count]
        treatmentShown = true
        playSound("Tink")
    }

    /// Échap : on jette l'enregistrement.
    func cancel() {
        guard phase == .recording else { return }
        releaseEscape()
        releaseTab()
        recorder.stop()
        if let url = recorder.url { try? FileManager.default.removeItem(at: url) }
        phase = .idle
        locked = false
        hideOrb()
        changed()
    }

    private func finish() {
        guard phase == .recording else { return }
        releaseEscape()
        let duration = recorder.stop()
        guard let url = recorder.url, duration > 0.35 else {
            if let url = recorder.url { try? FileManager.default.removeItem(at: url) }
            releaseTab()
            phase = .idle
            locked = false
            hideOrb()
            changed()
            return
        }
        phase = .transcribing
        locked = false
        playSound("Bottle")
        changed()
        let model = TranscriptionModel.current
        Task { @MainActor in
            defer { try? FileManager.default.removeItem(at: url) }
            do {
                let pieces = try await Transcriber.transcribe(url, model: model)
                let text = pieces.map(\.text).joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
                guard !text.isEmpty else { throw Transcriber.Failure.empty }
                self.deliver(text, duration: duration, model: model)
            } catch {
                self.fail(error.localizedDescription)
            }
        }
    }

    private func deliver(_ text: String, duration: Double, model: TranscriptionModel) {
        let chosen = treatment
        if let instruction = chosen.instruction {
            stage = chosen.title
            Task { @MainActor in
                var final = text
                do {
                    let answer = try await AnswerAI.complete(system: instruction, prompt: text, maxTokens: 2000)
                    let cleaned = answer.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !cleaned.isEmpty { final = cleaned }
                } catch {
                    Toast.show(icon: "exclamationmark.triangle", title: String(localized: "\(chosen.title) : impossible"),
                               message: String(localized: "Le texte dicté est collé tel quel. \(error.localizedDescription)"), autoHide: 6)
                }
                self.stage = nil
                self.output(final, as: .paste, duration: duration, model: model)
            }
            return
        }
        output(text, as: chosen, duration: duration, model: model)
    }

    private func output(_ text: String, as chosen: DictationTreatment, duration: Double, model: TranscriptionModel) {
        releaseTab()
        let entry = DictationEntry(date: Date(), text: text, app: targetApp?.localizedName, duration: duration,
                                   model: model.title)
        history.insert(entry, at: 0)
        if history.count > 500 { history.removeLast(history.count - 500) }
        DictationHistory.save(history)
        phase = .idle
        hideOrb()
        changed()
        switch chosen {
        case .postIt:
            PostItController.shared.addNote(text: text)
            return
        case .launcher:
            LauncherController.shared.show()
            LauncherController.shared.model.query = text
            return
        default:
            break
        }
        // On revient dans l'app où l'on dictait, puis on colle.
        if let app = targetApp, app != NSWorkspace.shared.frontmostApplication { app.activate() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
            if !Paster.paste(text) {
                self.message = String(localized: "Texte copié : appuyez sur ⌘V pour le coller. Autorisez l'accessibilité pour le coller automatiquement.")
                self.showMessageToast()
            }
        }
    }

    private func fail(_ why: String) {
        releaseEscape()
        releaseTab()
        stage = nil
        if phase == .recording { recorder.stop() }
        phase = .idle
        locked = false
        hideOrb()
        message = why
        changed()
        showMessageToast()
    }

    private func releaseEscape() {
        HotKeyCenter.shared.unregister(escapeID)
        escapeID = nil
    }

    func delete(_ entry: DictationEntry) {
        history.removeAll { $0.id == entry.id }
        DictationHistory.save(history)
    }

    func clearHistory() {
        history = []
        DictationHistory.save(history)
    }

    private func changed() { NotificationCenter.default.post(name: .dictationChanged, object: nil) }

    private func playSound(_ name: String) {
        guard Settings.shared.dictationSounds else { return }
        let sound = NSSound(named: NSSound.Name(name))
        sound?.volume = 0.25
        sound?.play()
    }

    private func showMessageToast() {
        guard let message else { return }
        Toast.show(icon: "waveform", title: String(localized: "Dictée"), message: message, autoHide: 6)
    }

    // MARK: Orbe

    private func showOrb() {
        if orb == nil { orb = OrbWindow(controller: self) }
        orb?.present()
    }

    private func hideOrb() { orb?.dismiss() }
}

// MARK: - Collage

enum Paster {
    /// Colle le texte dans l'app au premier plan (⌘V simulé). Renvoie false s'il reste seulement copié.
    static func paste(_ text: String) -> Bool {
        let board = NSPasteboard.general
        let saved: [NSPasteboardItem] = (board.pasteboardItems ?? []).map { item in
            let copy = NSPasteboardItem()
            for type in item.types { if let data = item.data(forType: type) { copy.setData(data, forType: type) } }
            return copy
        }
        board.clearContents()
        board.setString(text, forType: .string)
        guard sendCommandV() else { return false }
        if Settings.shared.restoreClipboard, !saved.isEmpty {
            let count = board.changeCount
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                guard board.changeCount == count else { return }
                board.clearContents()
                board.writeObjects(saved)
            }
        }
        return true
    }

    /// Simule ⌘V dans l'app au premier plan (autorisation « Accessibilité »).
    static func sendCommandV() -> Bool {
        guard AXIsProcessTrusted() else {
            askAccessibilityOnce()
            return false
        }
        SyntheticKey.post(9, flags: .maskCommand)
        return true
    }

    private static var asked = false

    /// Demande l'autorisation « Accessibilité » (pour simuler ⌘V), une fois par lancement.
    static func askAccessibilityOnce() {
        guard !asked else { return }
        asked = true
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
    }
}

// MARK: - Orbe à l'écran

/// Petite fenêtre transparente en bas de l'écran, qui laisse passer les clics.
final class OrbWindow: NSPanel {
    private static let size = NSSize(width: 220, height: 120)

    init(controller: DictationController) {
        super.init(contentRect: NSRect(origin: .zero, size: Self.size),
                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        level = .statusBar
        isFloatingPanel = true
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        backgroundColor = .clear
        isOpaque = false
        hasShadow = false
        ignoresMouseEvents = true
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        let hosting = NSHostingView(rootView: OrbView(controller: controller))
        hosting.frame = NSRect(origin: .zero, size: Self.size)
        contentView = hosting
    }

    override var canBecomeKey: Bool { false }

    func present() {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main
        let visible = screen?.visibleFrame ?? .zero
        setFrameOrigin(NSPoint(x: visible.midX - Self.size.width / 2, y: visible.minY + 8))
        alphaValue = 0
        orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { $0.duration = 0.18; animator().alphaValue = 1 }
    }

    func dismiss() {
        NSAnimationContext.runAnimationGroup({ $0.duration = 0.25; animator().alphaValue = 0 },
                                             completionHandler: { [weak self] in
            guard let self, self.alphaValue == 0 else { return }
            self.orderOut(nil)
        })
    }
}

/// L'orbe : elle respire avec la voix pendant l'enregistrement, tourne pendant la transcription.
struct OrbView: View {
    @ObservedObject var controller: DictationController

    var body: some View {
        TimelineView(.animation) { timeline in
            let t = timeline.date.timeIntervalSinceReferenceDate
            let transcribing = controller.phase == .transcribing
            let level = CGFloat(controller.level)
            let breathe = transcribing ? 0.92 + 0.05 * sin(t * 5) : 1 + level * 0.45 + 0.03 * sin(t * 2.4)
            let colors: [Color] = transcribing
                ? [.cyan, .blue, .purple, .cyan]
                : [Color(red: 0.55, green: 0.35, blue: 1), .pink, .orange, Color(red: 0.3, green: 0.6, blue: 1),
                   Color(red: 0.55, green: 0.35, blue: 1)]
            ZStack {
                // Halo
                Circle()
                    .fill(AngularGradient(colors: colors, center: .center, angle: .radians(t * 1.4)))
                    .frame(width: 46, height: 46)
                    .scaleEffect(breathe * 1.25)
                    .blur(radius: 14)
                    .opacity(0.45 + Double(level) * 0.5)
                // Corps
                Circle()
                    .fill(AngularGradient(colors: colors, center: .center,
                                          angle: .radians(transcribing ? t * 6 : t * 1.4)))
                    .overlay(
                        Circle().fill(RadialGradient(colors: [.white.opacity(0.75), .clear], center: .init(x: 0.35, y: 0.3),
                                                     startRadius: 0, endRadius: 22)))
                    .overlay(Circle().strokeBorder(.white.opacity(0.35), lineWidth: 0.8))
                    .frame(width: 40, height: 40)
                    .scaleEffect(breathe)
                    .shadow(color: .black.opacity(0.35), radius: 6, y: 2)
                if controller.locked {
                    Image(systemName: "lock.fill")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(.white)
                        .padding(4)
                        .background(Circle().fill(.black.opacity(0.55)))
                        .offset(x: 22, y: 18)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay(alignment: .bottom) {
                if controller.treatmentShown || controller.stage != nil {
                    HStack(spacing: 6) {
                        if controller.stage != nil {
                            Image(systemName: "sparkles").font(.system(size: 10, weight: .semibold))
                        } else {
                            Image(systemName: controller.treatment.icon).font(.system(size: 10, weight: .semibold))
                        }
                        Text(controller.stage.map { "\($0)…" } ?? controller.treatment.title)
                            .font(.system(size: 11, weight: .semibold))
                        if controller.stage == nil {
                            Text("⇥").font(.system(size: 10, weight: .bold)).opacity(0.6)
                        }
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 10).padding(.vertical, 4)
                    .background(Capsule().fill(.black.opacity(0.62)))
                    .overlay(Capsule().strokeBorder(.white.opacity(0.18), lineWidth: 0.6))
                    .padding(.bottom, 4)
                    .transition(.opacity)
                }
            }
            .animation(.easeOut(duration: 0.12), value: controller.level)
            .animation(.easeOut(duration: 0.15), value: controller.treatment)
        }
    }
}

// MARK: - Notifications en verre

/// Petite notification en haut à droite (réutilise le style des rappels de concentration).
enum Toast {
    private static var panel: OverlayPanel?

    static func show(icon: String, title: String, message: String,
                     primary: (String, () -> Void)? = nil, secondary: (String, () -> Void)? = nil,
                     autoHide: TimeInterval = 8) {
        hide()
        // Avec le dock, la notification sort de son îlot du haut au lieu de se poser sur les post-it.
        if Settings.shared.dockEnabled {
            DockController.shared.notify(icon: icon, title: title, message: message,
                                         primary: primary, secondary: secondary, autoHide: autoHide)
            return
        }
        let view = FocusToastView(icon: icon, title: title, message: message,
                                  primary: primary.map { p in (p.0, { hide(); p.1() }) },
                                  secondary: secondary.map { s in (s.0, { hide(); s.1() }) },
                                  close: { hide() })
        let screen = NSScreen.main?.visibleFrame ?? .zero
        let size = NSSize(width: 340, height: primary == nil ? 92 : 136)
        let window = OverlayPanel(rect: NSRect(x: screen.maxX - size.width - 16, y: screen.maxY - size.height - 12,
                                               width: size.width, height: size.height),
                                  content: view, cornerRadius: 22, level: .statusBar)
        window.alphaValue = 0
        window.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { $0.duration = 0.25; window.animator().alphaValue = 1 }
        panel = window
        DispatchQueue.main.asyncAfter(deadline: .now() + autoHide) { [weak window] in
            guard let window, panel === window else { return }
            hide()
        }
    }

    static func hide() {
        if DockController.shared.model.notice != nil { DockController.shared.dismissNotice() }
        guard let window = panel else { return }
        panel = nil
        NSAnimationContext.runAnimationGroup({ $0.duration = 0.2; window.animator().alphaValue = 0 },
                                             completionHandler: { window.orderOut(nil) })
    }
}

// MARK: - Fenêtre d'historique

final class DictationHistoryController {
    static let shared = DictationHistoryController()
    private var panel: FloatingPanel?
    private let model = DictationHistoryModel()

    func toggle() {
        if let panel, panel.isVisible { panel.orderOut(nil); return }
        show()
    }

    func show(tab: Int? = nil) {
        if let tab { model.tab = tab }
        if panel == nil {
            let p = FloatingPanel(contentRect: NSRect(x: 0, y: 0, width: 460, height: 560))
            p.setFrameAutosaveName("TouchPresentDictations")
            let glass = GlassView(cornerRadius: 26, fill: Nacre.smokeFill)
            let hosting = NSHostingView(rootView: DictationHistoryView(controller: .shared, meetings: .shared, model: model,
                                                                       close: { [weak self] in self?.panel?.orderOut(nil) })
                .environment(\.colorScheme, .dark))
            hosting.translatesAutoresizingMaskIntoConstraints = false
            glass.contentView.addSubview(hosting)
            NSLayoutConstraint.activate([
                hosting.leadingAnchor.constraint(equalTo: glass.contentView.leadingAnchor),
                hosting.trailingAnchor.constraint(equalTo: glass.contentView.trailingAnchor),
                hosting.topAnchor.constraint(equalTo: glass.contentView.topAnchor),
                hosting.bottomAnchor.constraint(equalTo: glass.contentView.bottomAnchor),
            ])
            p.contentView = glass
            p.minSize = NSSize(width: 380, height: 360)
            if !p.setFrameUsingName("TouchPresentDictations") { p.center() }
            panel = p
        }
        panel?.orderFrontRegardless()
        panel?.makeKey()
    }
}

final class DictationHistoryModel: ObservableObject {
    @Published var query = ""
    @Published var tab = 0
    @Published var copied: UUID?
}

struct DictationHistoryView: View {
    @ObservedObject var controller: DictationController
    @ObservedObject var meetings: MeetingRecorder
    @ObservedObject var model: DictationHistoryModel
    let close: () -> Void

    private var filtered: [DictationEntry] {
        let q = model.query.trimmingCharacters(in: .whitespaces).lowercased()
        return q.isEmpty ? controller.history : controller.history.filter { $0.text.lowercased().contains(q) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Image(systemName: "waveform").font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.white).frame(width: 30, height: 30)
                    .background(Circle().fill(Color.purple.gradient))
                Text(model.tab == 0 ? String(localized: "Dictées") : String(localized: "Réunions")).font(.system(size: 15, weight: .semibold))
                Spacer()
                Picker("", selection: $model.tab) {
                    Text("Dictées").tag(0)
                    Text("Réunions").tag(1)
                }
                .pickerStyle(.segmented).labelsHidden().frame(width: 170)
                Button(action: close) { Image(systemName: "xmark").font(.system(size: 11, weight: .bold)) }
                    .buttonStyle(.plain).foregroundStyle(.secondary)
            }
            .background(WindowDragArea())

            if model.tab == 0 { dictations } else { meetingList }
        }
        .padding(16)
        .ignoresSafeArea()
    }

    private var dictations: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Rechercher", text: $model.query).textFieldStyle(.plain)
            }
            .padding(8)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(.white.opacity(0.08)))

            if filtered.isEmpty {
                Text(controller.history.isEmpty
                     ? String(localized: "Maintenez \(DictationShortcut.current.title) et parlez : le texte est collé là où vous écrivez.")
                     : String(localized: "Aucun résultat."))
                    .font(.system(size: 12)).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 6) {
                        ForEach(filtered) { entry in row(entry) }
                    }
                }
            }
            HStack {
                Text("\(controller.history.count) dictées · \(TranscriptionModel.current.title)")
                    .font(.system(size: 11)).foregroundStyle(.secondary)
                Spacer()
                if !controller.history.isEmpty {
                    Button("Tout effacer") { controller.clearHistory() }
                        .buttonStyle(.borderless).font(.system(size: 11)).foregroundStyle(.secondary)
                }
            }
        }
    }

    private func row(_ entry: DictationEntry) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(entry.text).font(.system(size: 12.5)).textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 6) {
                Text(entry.date.formatted(date: .abbreviated, time: .shortened))
                if let app = entry.app { Text("· \(app)") }
                Text("· \(Int(entry.duration.rounded())) s")
                Spacer()
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(entry.text, forType: .string)
                    model.copied = entry.id
                } label: {
                    Image(systemName: model.copied == entry.id ? "checkmark" : "doc.on.doc")
                }
                .buttonStyle(.plain).help("Copier")
                Button { controller.delete(entry) } label: { Image(systemName: "trash") }
                    .buttonStyle(.plain).help("Supprimer")
            }
            .font(.system(size: 10.5)).foregroundStyle(.secondary)
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(.white.opacity(0.06)))
    }

    private var meetingList: some View {
        let notes = meetings.notes
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Button {
                    meetings.toggle()
                } label: {
                    Label(meetings.isRecording ? String(localized: "Arrêter l'enregistrement") : String(localized: "Enregistrer une réunion"),
                          systemImage: meetings.isRecording ? "stop.fill" : "record.circle")
                }
                .modifier(FocusButton(prominent: true))
                Spacer()
                Button("Ouvrir le dossier") { MeetingRecorder.revealFolder() }
                    .modifier(FocusButton(prominent: false))
            }
            if let status = meetings.status {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(status).font(.system(size: 12)).foregroundStyle(.secondary)
                }
            }
            if notes.isEmpty {
                Text("Les comptes rendus (résumé et transcription « Moi / Participants ») sont enregistrés en Markdown dans \(NotesStorage.cloudName) › Réunions.")
                    .font(.system(size: 12)).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 6) {
                        ForEach(notes, id: \.self) { url in
                            Button { NSWorkspace.shared.open(url) } label: {
                                HStack {
                                    Image(systemName: "doc.text").foregroundStyle(.purple)
                                    Text(url.deletingPathExtension().lastPathComponent).font(.system(size: 12.5))
                                        .lineLimit(1)
                                    Spacer()
                                    Image(systemName: "arrow.up.forward").foregroundStyle(.secondary)
                                }
                                .padding(10)
                                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(.white.opacity(0.06)))
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
    }
}
