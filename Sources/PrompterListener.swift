import AVFoundation
import Combine
import ScreenCaptureKit
import Speech

// MARK: - Écouter une conversation

/// Ce que le Mac écoute.
enum ListeningSource: String, CaseIterable {
    /// La salle, et votre voix.
    case microphone
    /// Une vidéo, les participants d'une visio.
    case computer
}

/// Écoute le micro ou le son de l'ordinateur, le transcrit avec la reconnaissance vocale d'Apple (sur le Mac quand la
/// langue le permet) et retient les questions. Rien n'est enregistré. Sert au prompteur, qui n'écoute que l'ordinateur
/// (votre propre voix reprendrait les mots de vos notes), et au mode écoute.
final class PrompterListener: NSObject, ObservableObject {
    static let shared = PrompterListener()

    enum State: Equatable { case off, starting, on }

    @Published private(set) var state: State = .off
    /// Questions entendues, de la plus ancienne à la plus récente (30 au plus).
    @Published private(set) var questions: [HeardQuestion] = []
    /// Les derniers mots transcrits : la preuve que l'écoute fonctionne.
    @Published private(set) var lastWords = ""
    /// Une attente à expliquer : le modèle de la langue se télécharge.
    @Published private(set) var status: String?
    /// Chaque nouvelle question, au moment où elle est retenue.
    let heard = PassthroughSubject<HeardQuestion, Never>()
    /// Une écoute qui n'a pas pu démarrer, ou qui s'est arrêtée seule.
    let trouble = PassthroughSubject<String, Never>()

    var isOn: Bool { state == .on }

    /// Réglage « Écouter le son de l'ordinateur à l'ouverture du prompteur ».
    static var startsWithPrompter: Bool { UserDefaults.standard.bool(forKey: "prompterListen") }

    /// Qui écoute quoi : « prompter », « mode ».
    private var clients: [String: Set<ListeningSource>] = [:]
    private var lines: [ListeningSource: Line] = [:]
    private var timer: Timer?
    private var nextID = 1

    /// Une source, sa transcription et ses questions. Le micro et l'ordinateur ne se mélangent pas.
    private final class Line {
        var ear: Ear?
        var spotter = QuestionSpotter()
        var lastText = Date()
        var capture: SoundCapture?
        func close() {
            capture?.stop()
            ear?.stop()
        }
    }

    // MARK: Démarrage et arrêt

    func uses(_ client: String) -> Bool { clients[client] != nil }

    func toggle() { uses("prompter") ? release("prompter") : listen("prompter", to: [.computer]) }

    func listen(_ client: String, to sources: Set<ListeningSource>) {
        clients[client] = sources
        adjust()
    }

    func release(_ client: String) {
        guard clients.removeValue(forKey: client) != nil else { return }
        adjust()
    }

    /// Ouvre ce qui est demandé, ferme ce qui ne l'est plus.
    private func adjust() {
        let wanted = clients.values.reduce(into: Set<ListeningSource>()) { $0.formUnion($1) }
        for (source, line) in lines where !wanted.contains(source) {
            lines[source] = nil
            line.close()
        }
        for source in wanted where lines[source] == nil { open(source) }
        refreshState()
        if wanted.isEmpty {
            timer?.invalidate()
            timer = nil
            lastWords = ""
            status = nil
        } else if timer == nil {
            let timer = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in self?.tick() }
            RunLoop.main.add(timer, forMode: .common)
            self.timer = timer
        }
    }

    private func refreshState() {
        let new: State = lines.isEmpty ? .off : lines.values.contains { $0.capture != nil } ? .on : .starting
        if new != state { state = new }
    }

    private func open(_ source: ListeningSource) {
        let line = Line(), locale = Transcriber.locale
        line.spotter.french = locale.identifier.lowercased().hasPrefix("fr")
        lines[source] = line
        Task { @MainActor in
            do {
                if source == .microphone, await !MicRecorder.permission() {
                    throw Transcriber.Failure.unavailable(String(localized: "Autorisez le micro pour Leurenn dans Réglages Système › Confidentialité."))
                }
                let ear = try await self.ear(for: line, locale)
                self.status = nil
                // Arrêtée pendant la préparation : on n'ouvre pas le son.
                guard self.lines[source] === line else { ear.stop(); return }
                line.ear = ear
                let capture: SoundCapture = source == .microphone ? MicCapture() : ScreenSoundCapture()
                try await capture.start({ [weak ear] in ear?.hear($0) }, onEnd: { [weak self, weak line] in
                    guard let self, let line, self.lines[source] === line else { return }
                    self.drop(source, String(localized: "L'écoute s'est arrêtée."))
                })
                guard self.lines[source] === line else { capture.stop(); return }
                line.capture = capture
                self.refreshState()
            } catch {
                self.status = nil
                if self.lines[source] === line { self.drop(source, error.localizedDescription) }
            }
        }
    }

    @MainActor private func ear(for line: Line, _ locale: Locale) async throws -> Ear {
        let onText: @MainActor (EarText) -> Void = { [weak self, weak line] in
            if let self, let line { self.ingest($0.text, final: $0.isFinal, line) }
        }
        if #available(macOS 26.0, *), let ear = try? await StreamingEar.open(locale, onDownload: { [weak self] in
            self?.status = String(localized: "macOS télécharge le modèle de votre langue…")
        }, onText: onText) { return ear }
        return try await ClassicEar.open(locale, onText: onText)
    }

    /// Une source en panne : les autres continuent, et ceux qui n'écoutaient qu'elle s'arrêtent.
    private func drop(_ source: ListeningSource, _ message: String) {
        for (client, sources) in clients {
            let rest = sources.subtracting([source])
            clients[client] = rest.isEmpty ? nil : rest
        }
        adjust()
        trouble.send(message)
    }

    /// Oublie les questions entendues (à la fermeture du prompteur).
    func clear() { questions = [] }

    /// Retire une question de la liste, une fois la réponse donnée.
    func dismiss(_ id: Int) { questions.removeAll { $0.id == id } }

    // MARK: Questions

    private func tick() {
        for line in lines.values where Date().timeIntervalSince(line.lastText) >= 1 {
            add(line.spotter.pause(), line.spotter.context)
        }
    }

    private func ingest(_ text: String, final: Bool, _ line: Line) {
        line.lastText = Date()
        if !text.isEmpty { lastWords = String(text.suffix(90)) }
        let found = line.spotter.hear(text, final: final)
        add(found, line.spotter.context)
    }

    private func add(_ texts: [String], _ context: String) {
        for text in texts {
            let question = HeardQuestion(id: nextID, text: text, time: Date(), context: context)
            nextID += 1
            questions = Array((questions + [question]).suffix(30))
            heard.send(question)
        }
    }

    /// Ce qui vient de se dire, toutes sources confondues : pour répondre sans attendre qu'une question soit repérée.
    var context: String {
        lines.values.sorted { $0.lastText < $1.lastText }.map(\.spotter.context).filter { !$0.isEmpty }.joined(separator: "\n")
    }

    /// Met l'écoute dans un état donné sans capter de son (essais).
    func simulate(listening: Bool, client: String = "prompter") {
        clients[client] = listening ? [.computer] : nil
        state = listening ? .on : .off
    }

    /// Fait entendre un texte sans capter de son (essais).
    func simulate(_ text: String, final: Bool = true) {
        let line = lines[.computer] ?? Line()
        lines[.computer] = line
        ingest(text, final: final, line)
    }
}

// MARK: - Capter le son

protocol SoundCapture: AnyObject {
    /// `onBuffer` est appelé sur une file du son, `onEnd` (arrêt inattendu) sur le fil principal.
    func start(_ onBuffer: @escaping (AVAudioPCMBuffer) -> Void, onEnd: @escaping () -> Void) async throws
    func stop()
}

/// Le micro choisi dans les réglages du Mac.
private final class MicCapture: SoundCapture {
    private let engine = AVAudioEngine()
    private var observer: Any?

    func start(_ onBuffer: @escaping (AVAudioPCMBuffer) -> Void, onEnd: @escaping () -> Void) async throws {
        try run(onBuffer)
        // Casque branché ou retiré : le moteur s'arrête, on le relance sur le nouveau micro.
        observer = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main) { [weak self] _ in
            guard let self else { return }
            self.engine.inputNode.removeTap(onBus: 0)
            do { try self.run(onBuffer) } catch { onEnd() }
        }
    }

    private func run(_ onBuffer: @escaping (AVAudioPCMBuffer) -> Void) throws {
        let input = engine.inputNode, format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else { throw Transcriber.Failure.unavailable(String(localized: "Aucun micro disponible.")) }
        input.installTap(onBus: 0, bufferSize: 2048, format: format) { buffer, _ in onBuffer(buffer) }
        engine.prepare()
        do { try engine.start() } catch {
            input.removeTap(onBus: 0)
            throw error
        }
    }

    func stop() {
        observer.map(NotificationCenter.default.removeObserver)
        observer = nil
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
    }
}

/// Le son que joue l'ordinateur, sauf celui de Leurenn.
private final class ScreenSoundCapture: NSObject, SoundCapture, SCStreamOutput, SCStreamDelegate {
    private var stream: SCStream?
    private var onBuffer: ((AVAudioPCMBuffer) -> Void)?
    private var onEnd: (() -> Void)?
    private let queue = DispatchQueue(label: "prompter.listener.audio")

    func start(_ onBuffer: @escaping (AVAudioPCMBuffer) -> Void, onEnd: @escaping () -> Void) async throws {
        self.onBuffer = onBuffer
        self.onEnd = onEnd
        do {
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            guard let display = content.displays.first else { throw Transcriber.Failure.empty }
            let config = SCStreamConfiguration()
            config.capturesAudio = true
            config.excludesCurrentProcessAudio = true
            config.sampleRate = 48000
            config.channelCount = 1
            config.width = 2
            config.height = 2
            config.minimumFrameInterval = CMTime(value: 1, timescale: 1)
            let stream = SCStream(filter: SCContentFilter(display: display, excludingApplications: [], exceptingWindows: []),
                                  configuration: config, delegate: self)
            try stream.addStreamOutput(self, type: .audio, sampleHandlerQueue: queue)
            try await stream.startCapture()
            self.stream = stream
        } catch {
            throw Transcriber.Failure.unavailable(String(localized: "Pour écouter le son de l'ordinateur, autorisez « Enregistrement de l'écran » dans Réglages Système › Confidentialité."))
        }
    }

    func stop() {
        guard let stream else { return }
        self.stream = nil
        Task { try? await stream.stopCapture() }
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .audio, let buffer = MeetingRecorder.pcmBuffer(from: sampleBuffer) else { return }
        onBuffer?(buffer)
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        DispatchQueue.main.async { if self.stream === stream { self.onEnd?() } }
    }
}

// MARK: - Avant macOS 26

/// L'ancienne reconnaissance d'Apple, limitée à environ une minute : la suivante démarre après un silence, à la fin
/// d'une phrase passé 40 s, ou d'office à 55 s.
private final class ClassicEar: Ear {
    private let recognizer: SFSpeechRecognizer
    private let onText: @MainActor (EarText) -> Void
    private var task: SFSpeechRecognitionTask?
    private let lock = NSLock()
    private var lockedRequest: SFSpeechAudioBufferRecognitionRequest?
    /// Lue par la file du son, changée par le fil principal.
    private var request: SFSpeechAudioBufferRecognitionRequest? {
        get { lock.lock(); defer { lock.unlock() }; return lockedRequest }
        set { lock.lock(); lockedRequest = newValue; lock.unlock() }
    }
    private var timer: Timer?
    private var started = Date()
    private var lastResult = Date()
    private var needsRestart = false
    private var current = ""

    @MainActor static func open(_ locale: Locale, onText: @escaping @MainActor (EarText) -> Void) async throws -> ClassicEar {
        let status = await withCheckedContinuation { cont in
            SFSpeechRecognizer.requestAuthorization { cont.resume(returning: $0) }
        }
        guard status == .authorized else {
            throw Transcriber.Failure.unavailable(String(localized: "Autorisez la reconnaissance vocale dans Réglages Système › Confidentialité."))
        }
        guard let recognizer = SFSpeechRecognizer(locale: locale), recognizer.isAvailable else {
            throw Transcriber.Failure.unavailable(String(localized: "La reconnaissance vocale d'Apple n'est pas disponible pour \(locale.identifier)."))
        }
        return ClassicEar(recognizer, onText)
    }

    @MainActor private init(_ recognizer: SFSpeechRecognizer, _ onText: @escaping @MainActor (EarText) -> Void) {
        self.recognizer = recognizer
        self.onText = onText
        begin()
        let timer = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.tick() } }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func hear(_ buffer: AVAudioPCMBuffer) { request?.append(buffer) }

    func stop() {
        timer?.invalidate()
        timer = nil
        task?.cancel()
        task = nil
        request?.endAudio()
        request = nil
    }

    @MainActor private func begin() {
        if !current.isEmpty { onText(EarText(text: current, isFinal: true)) }
        current = ""
        task?.finish()
        request?.endAudio()
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        request.addsPunctuation = true
        if recognizer.supportsOnDeviceRecognition { request.requiresOnDeviceRecognition = true }
        self.request = request
        started = Date()
        lastResult = Date()
        needsRestart = false
        task = recognizer.recognitionTask(with: request) { [weak self] result, error in
            let text = result?.bestTranscription.formattedString, final = result?.isFinal ?? false
            DispatchQueue.main.async {
                guard let self, self.request === request else { return }
                if let text {
                    self.current = final ? "" : text
                    self.lastResult = Date()
                    self.onText(EarText(text: text, isFinal: final))
                }
                // Une reconnaissance close ou en erreur (silence prolongé) est relancée par le minuteur.
                if error != nil || final { self.needsRestart = true }
            }
        }
    }

    @MainActor private func tick() {
        let now = Date(), age = now.timeIntervalSince(started), quiet = now.timeIntervalSince(lastResult)
        let ended = current.last.map { ".!?…".contains($0) } ?? true
        if (needsRestart && age >= 1) || (!current.isEmpty && quiet >= 2) || (age >= 40 && ended) || age >= 55 { begin() }
    }
}
