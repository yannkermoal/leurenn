import AVFoundation

/// Le micro de l'iPhone, transcrit au fil de l'eau par l'iPhone lui-même. Rien n'est enregistré ni envoyé.
@MainActor
final class Microphone {
    enum Failure: LocalizedError {
        case refused, unavailable

        var errorDescription: String? {
            switch self {
            case .refused: String(localized: "Le micro est refusé. Autorisez-le dans l'app Réglages › Leurenn.")
            case .unavailable: String(localized: "Le micro n'est pas disponible en ce moment.")
            }
        }
    }

    private let engine = AVAudioEngine()
    private var ear: StreamingEar?
    private var watches: [any NSObjectProtocol] = []
    private var onEnd: ((String?) -> Void)?

    static var locale: Locale { Locale(identifier: Locale.preferredLanguages.first ?? "fr-FR") }

    /// `onEnd` : l'écoute s'est arrêtée seule (appel, autre app, panne), avec la raison à montrer.
    func start(onDownload: @escaping @MainActor () -> Void, onText: @escaping @MainActor (EarText) -> Void,
               onEnd: @escaping (String?) -> Void) async throws {
        #if DEBUG
        if let script = ProcessInfo.processInfo.environment["PAROLES"] { return recite(script, onText) }
        #endif
        guard await AVAudioApplication.requestRecordPermission() else { throw Failure.refused }
        let ear = try await StreamingEar.open(Self.locale, onDownload: onDownload, onText: onText)
        try Task.checkCancellation()
        self.ear = ear
        self.onEnd = onEnd
        do {
            let session = AVAudioSession.sharedInstance()
            // La voix de la salle, de loin : le réglage normal du micro l'amplifie.
            try session.setCategory(.record, mode: .default)
            // Une vibration annonce chaque question, même pendant l'écoute.
            try? session.setAllowHapticsAndSystemSoundsDuringRecording(true)
            try session.setActive(true)
            try run()
        } catch {
            stop()
            throw Failure.unavailable
        }
        let center = NotificationCenter.default
        watches = [
            center.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] note in
                let began = (note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt) == AVAudioSession.InterruptionType.began.rawValue
                if began { MainActor.assumeIsolated { self?.fail(String(localized: "Écoute arrêtée : une autre app a pris le micro.")) } }
            },
            // Écouteurs branchés ou retirés : on repart sur le nouveau micro.
            center.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, self.ear != nil else { return }
                    self.engine.inputNode.removeTap(onBus: 0)
                    do { try self.run() } catch { self.fail(Failure.unavailable.localizedDescription) }
                }
            },
        ]
    }

    #if DEBUG
    private var recital: Task<Void, Never>?

    /// Essais dans le simulateur, sans ouvrir de micro : dit les lignes de la variable `PAROLES`, mot à mot.
    private func recite(_ script: String, _ onText: @escaping @MainActor (EarText) -> Void) {
        recital = Task {
            let start = Date.now
            for line in script.split(separator: "\n") {
                let began = Date.now.timeIntervalSince(start), words = line.split(separator: " ")
                for count in 1...words.count {
                    try? await Task.sleep(for: .milliseconds(180))
                    if Task.isCancelled { return }
                    onText(EarText(text: words.prefix(count).joined(separator: " "), isFinal: count == words.count, start: began, end: Date.now.timeIntervalSince(start)))
                }
                try? await Task.sleep(for: .seconds(1.5))
            }
        }
    }
    #endif

    private func run() throws {
        guard let ear else { return }
        let input = engine.inputNode, format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else { throw Failure.unavailable }
        Self.tap(input, format, ear)
        engine.prepare()
        try engine.start()
    }

    /// Hors du fil principal : iOS livre le son sur sa propre file.
    private nonisolated static func tap(_ input: AVAudioInputNode, _ format: AVAudioFormat, _ ear: StreamingEar) {
        input.installTap(onBus: 0, bufferSize: 2048, format: format) { buffer, _ in ear.hear(buffer) }
    }

    private func fail(_ message: String) {
        let report = onEnd
        stop()
        report?(message)
    }

    /// Arrête le micro et attend les derniers mots.
    func finish() async {
        silence()
        await ear?.finish()
        ear = nil
        release()
    }

    func stop() {
        silence()
        ear?.stop()
        ear = nil
        release()
    }

    private func silence() {
        #if DEBUG
        recital?.cancel()
        #endif
        onEnd = nil
        watches.forEach(NotificationCenter.default.removeObserver)
        watches = []
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
    }

    private func release() { try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation) }
}
