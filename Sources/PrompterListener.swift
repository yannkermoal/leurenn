import AVFoundation
import Combine
import ScreenCaptureKit
import Speech
import SwiftUI

// MARK: - Questions entendues par le prompteur

/// Une question entendue dans le son de l'ordinateur (vidéo, visio).
struct HeardQuestion: Equatable, Identifiable {
    let id: Int
    var text: String
    var time: Date
}

/// Reconnaître une question dans un texte transcrit, sans réseau.
enum HeardQuestions {
    /// Débuts de phrase qui annoncent une question même quand la reconnaissance a mis un point.
    static let strongOpeners = [
        "est ce que", "est ce qu", "qu est ce", "pourquoi", "combien", "pouvez vous", "pourriez vous", "peux tu",
        "peut on", "avez vous", "as tu", "etes vous", "y a t il", "comment faites", "comment fait", "que pensez",
        "why", "how much", "how many", "how do", "how does", "how can", "how would", "can you", "could you",
        "do you", "does it", "did you", "is there", "are there", "are you", "would you", "what is", "what are",
        "what about", "what do", "what does",
    ]
    /// Débuts de phrase moins sûrs : retenus seulement quand la phrase n'a pas de ponctuation finale.
    static let weakOpeners = [
        "comment", "quel", "quelle", "quels", "quelles", "ou est", "ou sont", "qui est", "qui a", "quand est ce",
        "what", "how", "which", "where is", "where are", "where do", "who is", "who are", "when is", "when will",
        "when do", "when does", "should we", "will you",
    ]

    /// Les phrases terminées (avec leur ponctuation) et la fin encore en cours. « 29.90 » n'est pas coupé.
    static func sentences(_ text: String) -> (done: [String], rest: String) {
        var done: [String] = []
        var current = ""
        let characters = Array(text)
        for (index, character) in characters.enumerated() {
            current.append(character)
            guard ".!?…".contains(character) else { continue }
            guard index + 1 == characters.count || characters[index + 1].isWhitespace else { continue }
            let sentence = current.trimmingCharacters(in: .whitespacesAndNewlines)
            if !sentence.isEmpty { done.append(sentence) }
            current = ""
        }
        return (done, current.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    private static func starts(_ folded: String, with openers: [String]) -> Bool {
        openers.contains { folded == $0 || folded.hasPrefix($0 + " ") }
    }

    /// Une phrase est une question si elle finit par « ? », ou si elle commence comme une question.
    /// Il lui faut un sujet : « Pourquoi ? » ou « N'est-ce pas ? » ne sont pas retenues.
    static func isQuestion(_ sentence: String) -> Bool {
        let trimmed = sentence.trimmingCharacters(in: .whitespacesAndNewlines)
        guard SpeechText.words(trimmed).count >= 3, !PrompterMatch.keywords(trimmed).isEmpty else { return false }
        guard let last = trimmed.last else { return false }
        if last == "?" { return true }
        let folded = PrompterMatch.fold(trimmed)
        if starts(folded, with: strongOpeners) { return true }
        return !".!…".contains(last) && starts(folded, with: weakOpeners)
    }

    /// La question telle qu'elle s'affiche : une majuscule, un point d'interrogation, 240 caractères au plus.
    static func clean(_ sentence: String, french: Bool) -> String {
        var text = sentence.trimmingCharacters(in: .whitespacesAndNewlines)
        while let last = text.last, ".!…?,;: \u{00A0}\u{202F}".contains(last) { text.removeLast() }
        if text.count > 240, let cut = text.prefix(240).lastIndex(of: " ") { text = String(text[..<cut]) }
        guard let first = text.first else { return "" }
        return first.uppercased() + text.dropFirst() + (french ? "\u{202F}?" : "?")
    }

    /// Deux transcriptions de la même question : mêmes mots, ou les mots de la plus courte presque tous dans l'autre.
    static func same(_ a: String, _ b: String) -> Bool {
        if PrompterMatch.fold(a) == PrompterMatch.fold(b) { return true }
        let x = Set(PrompterMatch.keywords(a)), y = Set(PrompterMatch.keywords(b))
        let small = min(x.count, y.count)
        guard small >= 2 else { return false }
        return Double(x.intersection(y).count) / Double(small) >= 0.8
    }
}

/// Écoute le son de l'ordinateur pendant que le prompteur est ouvert, le transcrit avec la reconnaissance
/// vocale d'Apple (sur le Mac quand la langue le permet) et retient les questions. Rien n'est enregistré.
/// Le micro n'est pas écouté : votre propre voix reprendrait les mots de vos notes.
final class PrompterListener: NSObject, ObservableObject, SCStreamOutput, SCStreamDelegate {
    static let shared = PrompterListener()

    enum State: Equatable { case off, starting, on }

    @Published private(set) var state: State = .off
    /// Questions entendues, de la plus ancienne à la plus récente (30 au plus).
    @Published private(set) var questions: [HeardQuestion] = []
    /// Les derniers mots transcrits : la preuve que l'écoute fonctionne.
    @Published private(set) var lastWords = ""
    /// Chaque nouvelle question, au moment où elle est retenue.
    let heard = PassthroughSubject<HeardQuestion, Never>()

    var isOn: Bool { state == .on }

    /// Réglage « Écouter le son de l'ordinateur à l'ouverture du prompteur ».
    static var startsWithPrompter: Bool { UserDefaults.standard.bool(forKey: "prompterListen") }

    private var stream: SCStream?
    private let audioQueue = DispatchQueue(label: "prompter.listener.audio")
    private var recognizer: SFSpeechRecognizer?
    private var task: SFSpeechRecognitionTask?
    private let lock = NSLock()
    private var lockedRequest: SFSpeechAudioBufferRecognitionRequest?
    /// Lue par la file audio, changée par le fil principal.
    private var request: SFSpeechAudioBufferRecognitionRequest? {
        get { lock.lock(); defer { lock.unlock() }; return lockedRequest }
        set { lock.lock(); lockedRequest = newValue; lock.unlock() }
    }
    private var timer: Timer?
    private var requestStarted = Date()
    private var lastResult = Date()
    private var needsRestart = false
    /// Texte de la reconnaissance en cours et phrases déjà examinées.
    private var current = ""
    private var handled = Set<String>()
    private var nextID = 1
    /// Change à chaque démarrage : un démarrage interrompu ne va pas au bout.
    private var generation = 0
    /// Langue de la transcription : « ? » précédé d'une espace fine en français.
    var french = true

    // MARK: Démarrage et arrêt

    func toggle() { state == .off ? start() : stop() }

    func start() {
        guard state == .off else { return }
        state = .starting
        generation += 1
        let generation = self.generation
        Task { @MainActor in
            let status = await withCheckedContinuation { cont in
                SFSpeechRecognizer.requestAuthorization { cont.resume(returning: $0) }
            }
            guard self.state == .starting, self.generation == generation else { return }
            guard status == .authorized else {
                self.fail(String(localized: "Autorisez la reconnaissance vocale dans Réglages Système › Confidentialité."))
                return
            }
            let locale = Transcriber.locale
            guard let recognizer = SFSpeechRecognizer(locale: locale), recognizer.isAvailable else {
                self.fail(String(localized: "La reconnaissance vocale d'Apple n'est pas disponible pour \(locale.identifier)."))
                return
            }
            let stream: SCStream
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
                stream = SCStream(filter: SCContentFilter(display: display, excludingApplications: [], exceptingWindows: []),
                                  configuration: config, delegate: self)
                try stream.addStreamOutput(self, type: .audio, sampleHandlerQueue: self.audioQueue)
                try await stream.startCapture()
            } catch {
                self.fail(String(localized: "Pour écouter le son de l'ordinateur, autorisez « Enregistrement de l'écran » dans Réglages Système › Confidentialité."))
                return
            }
            guard self.state == .starting, self.generation == generation else { try? await stream.stopCapture(); return }
            self.stream = stream
            self.recognizer = recognizer
            self.french = locale.identifier.lowercased().hasPrefix("fr")
            self.state = .on
            self.beginRequest()
            let timer = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in self?.tick() }
            RunLoop.main.add(timer, forMode: .common)
            self.timer = timer
        }
    }

    func stop() {
        guard state != .off else { return }
        state = .off
        timer?.invalidate()
        timer = nil
        task?.cancel()
        task = nil
        request?.endAudio()
        request = nil
        let stream = self.stream
        self.stream = nil
        if let stream { Task { try? await stream.stopCapture() } }
        current = ""
        handled = []
        lastWords = ""
    }

    /// Oublie les questions entendues (à la fermeture du prompteur).
    func clear() { questions = [] }

    /// Retire une question de la liste, une fois la réponse donnée.
    func dismiss(_ id: Int) { questions.removeAll { $0.id == id } }

    private func fail(_ message: String) {
        state = .off
        PrompterModel.shared.show(message, error: true)
    }

    // MARK: Son

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .audio, let request, let buffer = MeetingRecorder.pcmBuffer(from: sampleBuffer) else { return }
        request.append(buffer)
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        DispatchQueue.main.async {
            guard self.stream === stream else { return }
            self.stop()
            PrompterModel.shared.show(String(localized: "L'écoute du son de l'ordinateur s'est arrêtée."), error: true)
        }
    }

    // MARK: Reconnaissance

    private func beginRequest() {
        guard state == .on, let recognizer else { return }
        commit()
        task?.finish()
        request?.endAudio()
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        request.addsPunctuation = true
        if recognizer.supportsOnDeviceRecognition { request.requiresOnDeviceRecognition = true }
        self.request = request
        requestStarted = Date()
        lastResult = Date()
        needsRestart = false
        task = recognizer.recognitionTask(with: request) { [weak self] result, error in
            guard let self else { return }
            let text = result?.bestTranscription.formattedString
            let final = result?.isFinal ?? false
            DispatchQueue.main.async {
                guard self.request === request else { return }
                if let text { self.ingest(text, final: final) }
                // Une reconnaissance close ou en erreur (silence prolongé) est relancée par le minuteur.
                if error != nil || final { self.needsRestart = true }
            }
        }
    }

    /// Apple limite une reconnaissance à environ une minute : la suivante démarre après un silence, à la fin
    /// d'une phrase passé 40 s, ou d'office à 55 s.
    private func tick() {
        guard state == .on else { return }
        let now = Date()
        let age = now.timeIntervalSince(requestStarted)
        let quiet = now.timeIntervalSince(lastResult)
        let ended = current.last.map { ".!?…".contains($0) } ?? true
        if (needsRestart && age >= 1) || (!current.isEmpty && quiet >= 2) || (age >= 40 && ended) || age >= 55 {
            beginRequest()
        }
    }

    /// Le texte de la reconnaissance en cours (elle renvoie tout depuis son début à chaque fois).
    /// Une phrase est examinée quand elle ne peut plus changer : suivie d'au moins deux mots, ou reconnaissance close.
    func ingest(_ text: String, final: Bool) {
        current = final ? "" : text
        lastResult = Date()
        if !text.isEmpty { lastWords = String(text.suffix(90)) }
        let split = HeardQuestions.sentences(text)
        var candidates = split.done
        if final {
            if !split.rest.isEmpty { candidates.append(split.rest) }
        } else if split.rest.split(separator: " ").count < 2, !candidates.isEmpty {
            candidates.removeLast()
        }
        for sentence in candidates where handled.insert(PrompterMatch.fold(sentence)).inserted {
            if HeardQuestions.isQuestion(sentence) { add(HeardQuestions.clean(sentence, french: french)) }
        }
        if final { handled = [] }
    }

    private func commit() {
        guard !current.isEmpty else { handled = []; return }
        ingest(current, final: true)
    }

    private func add(_ text: String) {
        guard !text.isEmpty, !questions.suffix(8).contains(where: { HeardQuestions.same($0.text, text) }) else { return }
        let question = HeardQuestion(id: nextID, text: text, time: Date())
        nextID += 1
        questions = Array((questions + [question]).suffix(30))
        heard.send(question)
    }

    /// Met l'écoute dans un état donné sans capter de son (essais).
    func simulate(listening: Bool) { state = listening ? .on : .off }
}
