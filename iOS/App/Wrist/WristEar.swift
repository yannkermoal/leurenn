import AVFoundation

/// Le micro de la montre, transcrit par l'iPhone. Rien n'est enregistré.
@MainActor
final class WristEar: SpeechSource {
    private var ear: (any Ear)?
    private var unpacker: WristSound.Unpacker?
    private var onEnd: ((String?) -> Void)?
    private var heard = Date.now
    private var watchdog: Task<Void, Never>?
    /// Les premiers mots, gardés le temps que la transcription s'ouvre : une minute au plus.
    private var early: [AVAudioPCMBuffer] = []
    private var isOpening = false
    private let open: (@escaping @MainActor () -> Void, @escaping @MainActor (EarText) -> Void) async throws -> any Ear
    /// Sans son depuis ce temps, la montre est partie ou éteinte.
    static let silence = 20.0

    init(open: @escaping (@escaping @MainActor () -> Void, @escaping @MainActor (EarText) -> Void) async throws -> any Ear) { self.open = open }

    func prepare(_ cookie: Data?) {
        unpacker = WristSound.Unpacker(cookie: cookie)
        heard = .now
        isOpening = ear == nil
    }

    func hear(_ packets: Data) {
        heard = .now
        guard let buffer = unpacker?.unpack(packets) else { return }
        if let ear { ear.hear(buffer) } else if isOpening, early.count < 120 { early.append(buffer) }
    }

    func start(onDownload: @escaping @MainActor () -> Void, onText: @escaping @MainActor (EarText) -> Void,
               onEnd: @escaping (String?) -> Void) async throws {
        self.onEnd = onEnd
        isOpening = true
        heard = .now
        do {
            let ear = try await open(onDownload, onText)
            if Task.isCancelled { ear.stop() }
            try Task.checkCancellation()
            self.ear = ear
            early.forEach(ear.hear)
        } catch {
            stop()
            throw error
        }
        early = []
        isOpening = false
        watchdog = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard let self, !Task.isCancelled else { return }
                if Date.now.timeIntervalSince(self.heard) > Self.silence {
                    let report = self.onEnd
                    self.stop()
                    report?(String(localized: "La montre n'envoie plus de son."))
                }
            }
        }
    }

    func stop() {
        watchdog?.cancel()
        watchdog = nil
        onEnd = nil
        ear?.stop()
        ear = nil
        early = []
        isOpening = false
    }
}
