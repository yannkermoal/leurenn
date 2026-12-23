import AVFoundation

/// Le micro de la montre. Le son est compressé, envoyé à l'iPhone, puis oublié : rien n'est enregistré.
@MainActor
final class WristMicrophone {
    private let engine = AVAudioEngine()
    private var tray: Tray?
    private var watches: [any NSObjectProtocol] = []
    private(set) var isOn = false

    var cookie: Data? { tray?.packer.cookie }

    /// Ce que le micro a entendu depuis la dernière fois.
    func take() -> Data { tray?.take() ?? Data() }

    func start() async throws {
        guard await AVAudioApplication.requestRecordPermission() else {
            throw Wrist.Problem(String(localized: "Le micro est refusé. Autorisez-le dans Réglages › Confidentialité, sur la montre."))
        }
        guard let packer = WristSound.Packer() else { throw Wrist.Problem(Self.unavailable) }
        let tray = Tray(packer)
        self.tray = tray
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.record, mode: .default)
            try? session.setAllowHapticsAndSystemSoundsDuringRecording(true)
            try session.setActive(true)
            try run(tray)
        } catch {
            stop()
            throw Wrist.Problem(Self.unavailable)
        }
        isOn = true
        watches = [
            // Écouteurs branchés ou retirés : on repart sur le nouveau micro.
            NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, self.isOn, let tray = self.tray else { return }
                    self.engine.inputNode.removeTap(onBus: 0)
                    try? self.run(tray)
                }
            },
        ]
    }

    func stop() {
        isOn = false
        watches.forEach(NotificationCenter.default.removeObserver)
        watches = []
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        tray = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    private func run(_ tray: Tray) throws {
        let input = engine.inputNode, format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else { throw Wrist.Problem(Self.unavailable) }
        Self.tap(input, format, tray)
        engine.prepare()
        try engine.start()
    }

    /// Hors du fil principal : le système livre le son sur sa propre file.
    private nonisolated static func tap(_ input: AVAudioInputNode, _ format: AVAudioFormat, _ tray: Tray) {
        input.installTap(onBus: 0, bufferSize: 4096, format: format) { buffer, _ in tray.hear(buffer) }
    }

    private static var unavailable: String { String(localized: "Le micro n'est pas disponible en ce moment.") }

    /// Le son compressé qui attend son départ.
    private final class Tray: @unchecked Sendable {
        let packer: WristSound.Packer
        private let lock = NSLock()
        private var waiting = Data()
        /// Un message ne dépasse pas 64 ko, soit une quinzaine de secondes. Lien coupé plus longtemps : le plus ancien se perd.
        private static let most = 56_000

        init(_ packer: WristSound.Packer) { self.packer = packer }

        func hear(_ buffer: AVAudioPCMBuffer) {
            let packets = packer.pack(buffer)
            lock.withLock { waiting = waiting.count + packets.count > Self.most ? packets : waiting + packets }
        }

        func take() -> Data {
            lock.withLock {
                defer { waiting = Data() }
                return waiting
            }
        }
    }
}
