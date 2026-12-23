import AVFoundation
import Speech

// Transcrire en continu, sur l'appareil. Fichier commun au Mac et à l'iPhone.

/// Un morceau de transcription. Tant que `isFinal` est faux, le prochain le remplace.
struct EarText {
    var text: String
    var isFinal: Bool
    /// Début et fin dans le son, en secondes.
    var start = 0.0
    var end = 0.0
}

/// Transcrit au fil de l'eau le son qu'on lui donne.
protocol Ear: AnyObject {
    /// Depuis n'importe quelle file, celle du son en général.
    func hear(_ buffer: AVAudioPCMBuffer)
    /// Tout de suite, sans attendre la fin de la transcription.
    func stop()
}

/// La reconnaissance d'Apple faite pour l'écoute longue : sur l'appareil, sans limite de durée.
@available(macOS 26.0, iOS 26.0, *)
final class StreamingEar: Ear, @unchecked Sendable {
    enum Failure: LocalizedError {
        case language(String)
        var errorDescription: String? {
            switch self {
            case .language(let id): return String(localized: "La reconnaissance vocale d'Apple n'est pas disponible pour \(id).")
            }
        }
    }

    private let analyzer: SpeechAnalyzer
    private let input: AsyncStream<AnalyzerInput>.Continuation
    private let format: AVAudioFormat
    private var reader: Task<Void, Never>?
    /// Refait quand le format du son change (casque branché, autre micro). Touché par la seule file du son.
    private var converter: AVAudioConverter?

    /// Prépare l'écoute. `onDownload` : le modèle de la langue n'est pas encore sur l'appareil, le système le télécharge.
    /// `onText` et `onEnd` (arrêt inattendu) sont appelés sur le fil principal.
    static func open(_ wanted: Locale, onDownload: @escaping @MainActor () -> Void = {},
                     onText: @escaping @MainActor (EarText) -> Void, onEnd: @escaping @MainActor (Error?) -> Void = { _ in }) async throws -> StreamingEar {
        if SpeechTranscriber.isAvailable, let locale = await SpeechTranscriber.supportedLocale(equivalentTo: wanted) {
            let module = SpeechTranscriber(locale: locale, transcriptionOptions: [], reportingOptions: [.volatileResults, .fastResults],
                                           attributeOptions: [])
            let ear = try await StreamingEar(module, onDownload: onDownload)
            ear.read(module.results.map { EarText($0.text, $0.isFinal, $0.range) }, onText, onEnd)
            return ear
        }
        // Appareils sans le modèle récent : celui de la dictée.
        guard let locale = await DictationTranscriber.supportedLocale(equivalentTo: wanted) else { throw Failure.language(wanted.identifier) }
        let module = DictationTranscriber(locale: locale, preset: .progressiveLongDictation)
        let ear = try await StreamingEar(module, onDownload: onDownload)
        ear.read(module.results.map { EarText($0.text, $0.isFinal, $0.range) }, onText, onEnd)
        return ear
    }

    private init(_ module: any SpeechModule, onDownload: @escaping @MainActor () -> Void) async throws {
        if let request = try await AssetInventory.assetInstallationRequest(supporting: [module]) {
            await onDownload()
            try await request.downloadAndInstall()
        }
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [module]) else { throw Failure.language("") }
        self.format = format
        analyzer = SpeechAnalyzer(modules: [module])
        let stream: AsyncStream<AnalyzerInput>
        (stream, input) = AsyncStream<AnalyzerInput>.makeStream()
        try await analyzer.start(inputSequence: stream)
    }

    private func read<S: AsyncSequence & Sendable>(_ results: S, _ onText: @escaping @MainActor (EarText) -> Void,
                                                   _ onEnd: @escaping @MainActor (Error?) -> Void) where S.Element == EarText {
        reader = Task {
            do {
                for try await text in results { await onText(text) }
                if !Task.isCancelled { await onEnd(nil) }
            } catch {
                if !Task.isCancelled { await onEnd(error) }
            }
        }
    }

    func hear(_ buffer: AVAudioPCMBuffer) {
        guard buffer.frameLength > 0 else { return }
        if converter?.inputFormat != buffer.format {
            converter = AVAudioConverter(from: buffer.format, to: format)
            converter?.downmix = true
            converter?.primeMethod = .none
        }
        let ratio = format.sampleRate / buffer.format.sampleRate
        guard let converter, let out = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(Double(buffer.frameLength) * ratio) + 64)
        else { return }
        var given = false
        converter.convert(to: out, error: nil) { _, status in
            status.pointee = given ? .noDataNow : .haveData
            defer { given = true }
            return given ? nil : buffer
        }
        if out.frameLength > 0 { input.yield(AnalyzerInput(buffer: out)) }
    }

    func stop() {
        reader?.cancel()
        input.finish()
        Task { [analyzer] in await analyzer.cancelAndFinishNow() }
    }

    /// Laisse arriver les derniers mots, puis s'arrête.
    func finish() async {
        input.finish()
        try? await analyzer.finalizeAndFinishThroughEndOfInput()
        await reader?.value
    }
}

private extension EarText {
    init(_ text: AttributedString, _ isFinal: Bool, _ range: CMTimeRange) {
        let start = range.start.seconds, end = range.end.seconds
        self.init(text: String(text.characters).trimmingCharacters(in: .whitespacesAndNewlines), isFinal: isFinal,
                  start: start.isFinite ? start : 0, end: end.isFinite ? end : 0)
    }
}
