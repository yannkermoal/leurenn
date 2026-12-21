import AVFoundation
import AppKit
import Speech

// MARK: - Modèles de transcription

/// Les moteurs de transcription proposés, tous sur l'appareil (rien ne quitte le Mac).
enum TranscriptionModel: String, CaseIterable, Identifiable {
    // GGUF, avec le moteur transcribe.cpp intégré à l'app
    case parakeetUltra, cohere2, cohere2Nano, parakeetV3
    // Apple
    case apple             // SpeechAnalyzer, macOS 26 et plus
    case appleClassic      // SFSpeechRecognizer, toutes versions
    // whisper.cpp (Homebrew)
    case whisperTiny, whisperBase, whisperSmall, whisperTurbo, whisperLarge

    var id: String { rawValue }

    static let recommended: [TranscriptionModel] = [.parakeetUltra, .cohere2, .cohere2Nano, .parakeetV3]
    static let appleModels: [TranscriptionModel] = [.apple, .appleClassic]
    static let whisperModels: [TranscriptionModel] = [.whisperTiny, .whisperBase, .whisperSmall, .whisperTurbo, .whisperLarge]

    var title: String {
        switch self {
        case .parakeetUltra: return "Parakeet Ultra"
        case .cohere2: return "Cohere Transcribe 2"
        case .cohere2Nano: return "Cohere Transcribe 2 Nano"
        case .parakeetV3: return "Parakeet v3"
        case .apple: return "Apple · Transcription"
        case .appleClassic: return String(localized: "Apple · Dictée")
        case .whisperTiny: return "Whisper Tiny"
        case .whisperBase: return "Whisper Base"
        case .whisperSmall: return "Whisper Small"
        case .whisperTurbo: return "Whisper Large v3 Turbo"
        case .whisperLarge: return "Whisper Large v3"
        }
    }

    var detail: String {
        switch self {
        case .parakeetUltra: return String(localized: "740 Mo · très rapide et précis, 25 langues européennes (Moondream, d'après NVIDIA Parakeet, CC BY 4.0)")
        case .cohere2: return String(localized: "2,35 Go · le plus précis, 14 langues, un peu plus lent (Cohere, Apache 2.0)")
        case .cohere2Nano: return String(localized: "528 Mo · précis et léger, 14 langues (Cohere, Apache 2.0)")
        case .parakeetV3: return String(localized: "740 Mo · le Parakeet d'origine, 25 langues européennes (NVIDIA, CC BY 4.0)")
        case .apple: return String(localized: "Rapide, sans téléchargement, géré par macOS (macOS 26)")
        case .appleClassic: return String(localized: "Compatible avec tous les Mac, plus simple")
        case .whisperTiny: return String(localized: "75 Mo · très rapide, moins précis")
        case .whisperBase: return String(localized: "142 Mo · rapide")
        case .whisperSmall: return String(localized: "466 Mo · bon équilibre")
        case .whisperTurbo: return String(localized: "574 Mo · précis")
        case .whisperLarge: return String(localized: "1,1 Go · précis, plus lent")
        }
    }

    /// Taille du téléchargement, pour les boutons.
    var downloadSize: String {
        switch self {
        case .parakeetUltra, .parakeetV3: return String(localized: "740 Mo")
        case .cohere2: return String(localized: "2,35 Go")
        case .cohere2Nano: return String(localized: "528 Mo")
        case .whisperTiny: return String(localized: "75 Mo")
        case .whisperBase: return String(localized: "142 Mo")
        case .whisperSmall: return String(localized: "466 Mo")
        case .whisperTurbo: return String(localized: "574 Mo")
        case .whisperLarge: return String(localized: "1,1 Go")
        default: return ""
        }
    }

    var isWhisper: Bool { Self.whisperModels.contains(self) }
    var isGGUF: Bool { Self.recommended.contains(self) }
    /// Le modèle sait reconnaître la langue tout seul.
    var detectsLanguage: Bool { isWhisper || isGGUF }

    /// Fichier du modèle (GGUF pour transcribe.cpp, ggml pour whisper.cpp).
    var fileName: String? {
        switch self {
        case .parakeetUltra: return "parakeet-ultra-Q8_0.gguf"
        case .cohere2: return "cohere-transcribe-2.0-Q8_0.gguf"
        case .cohere2Nano: return "cohere-transcribe-2.0-nano-Q8_0.gguf"
        case .parakeetV3: return "parakeet-tdt-0.6b-v3-Q8_0.gguf"
        case .whisperTiny: return "ggml-tiny.bin"
        case .whisperBase: return "ggml-base.bin"
        case .whisperSmall: return "ggml-small.bin"
        case .whisperTurbo: return "ggml-large-v3-turbo-q5_0.bin"
        case .whisperLarge: return "ggml-large-v3-q5_0.bin"
        default: return nil
        }
    }

    /// Téléchargement sur Hugging Face. Les GGUF sont figés sur une version vérifiée avec transcribe.cpp.
    var downloadURL: URL? {
        guard let name = fileName else { return nil }
        let pinned: (repo: String, commit: String)?
        switch self {
        case .parakeetUltra: pinned = ("handy-computer/parakeet-ultra-gguf", "a1539be1b849ea7463b88343e5277b373d0c4ea9")
        case .cohere2: pinned = ("handy-computer/cohere-transcribe-2.0-gguf", "c5ee570b152bafdede71a08da15a10526d889209")
        case .cohere2Nano: pinned = ("handy-computer/cohere-transcribe-2.0-nano-gguf", "e964315c3683c5c767418452ccce0819f455ac11")
        case .parakeetV3: pinned = ("handy-computer/parakeet-tdt-0.6b-v3-gguf", "85ac09ea12fc4b1112fa76810059364bc6adc9de")
        default: pinned = nil
        }
        if let pinned { return URL(string: "https://huggingface.co/\(pinned.repo)/resolve/\(pinned.commit)/\(name)") }
        return URL(string: "https://huggingface.co/ggerganov/whisper.cpp/resolve/main/\(name)")
    }

    static var modelsFolder: URL {
        ActivityStore.folder.deletingLastPathComponent().appendingPathComponent("Modèles", isDirectory: true)
    }

    /// Fichier du modèle : dans le dossier de Touch Present, ou choisi par l'utilisateur.
    var modelFile: URL? {
        guard let name = fileName else { return nil }
        if let custom = Settings.shared.modelPaths[rawValue], FileManager.default.fileExists(atPath: custom) {
            return URL(fileURLWithPath: custom)
        }
        let local = Self.modelsFolder.appendingPathComponent(name)
        if FileManager.default.fileExists(atPath: local.path) { return local }
        return Self.foundElsewhere[name]
    }

    /// Modèles déjà présents dans le dossier d'une autre app de dictée (Hex, BetterDictation, MacWhisper…) :
    /// pas besoin de les télécharger une deuxième fois.
    static let foundElsewhere: [String: URL] = {
        let fm = FileManager.default
        let support = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let wanted = Set(allCases.compactMap(\.fileName))
        var found: [String: URL] = [:]
        for app in (try? fm.contentsOfDirectory(at: support, includingPropertiesForKeys: nil)) ?? [] {
            for sub in ["Models", "models", "Whisper", "whisper-models"] {
                let dir = app.appendingPathComponent(sub)
                for file in (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
                where wanted.contains(file.lastPathComponent) {
                    found[file.lastPathComponent] = found[file.lastPathComponent] ?? file
                }
            }
        }
        return found
    }()

    enum State: Equatable { case ready, needsDownload, needsWhisper, unsupported }

    var state: State {
        switch self {
        case .apple:
            if #available(macOS 26.0, *) { return SpeechTranscriber.isAvailable ? .ready : .unsupported }
            return .unsupported
        case .appleClassic:
            return .ready
        default:
            if isWhisper, WhisperCLI.path == nil { return .needsWhisper }
            return modelFile == nil ? .needsDownload : .ready
        }
    }

    /// Modèle utilisé : celui choisi s'il est prêt, sinon le meilleur disponible.
    static var current: TranscriptionModel {
        let chosen = TranscriptionModel(rawValue: Settings.shared.dictationModel) ?? .parakeetUltra
        if chosen.state == .ready { return chosen }
        return (recommended + [.apple, .whisperTurbo, .whisperSmall, .appleClassic]).first { $0.state == .ready } ?? .appleClassic
    }
}

/// whisper.cpp installé avec Homebrew (`brew install whisper-cpp`).
enum WhisperCLI {
    static var path: String? {
        ["/opt/homebrew/bin/whisper-cli", "/usr/local/bin/whisper-cli", "/opt/homebrew/bin/whisper-cpp"]
            .first { FileManager.default.isExecutableFile(atPath: $0) }
    }
}

/// Un morceau de transcription avec son horodatage (en secondes depuis le début).
struct TranscriptPiece {
    var start: Double
    var end: Double
    var text: String
}

// MARK: - Transcription d'un fichier audio

enum Transcriber {
    enum Failure: LocalizedError {
        case unavailable(String)
        case empty
        var errorDescription: String? {
            switch self {
            case .unavailable(let why): return why
            case .empty: return String(localized: "Aucune parole reconnue.")
            }
        }
    }

    /// Langue choisie (« fr-FR »), ou celle du Mac.
    static var locale: Locale {
        let id = Settings.shared.dictationLanguage
        return id == "auto" ? Locale.current : Locale(identifier: id)
    }

    /// Transcrit un fichier audio (WAV 16 kHz mono) avec le modèle choisi.
    static func transcribe(_ url: URL, model: TranscriptionModel = .current, timestamps: Bool = false) async throws -> [TranscriptPiece] {
        let pieces: [TranscriptPiece]
        switch model {
        case .apple:
            if #available(macOS 26.0, *) {
                pieces = try await appleAnalyzer(url, timestamps: timestamps)
            } else {
                pieces = try await appleClassic(url)
            }
        case .appleClassic:
            pieces = try await appleClassic(url)
        case _ where model.isGGUF:
            guard let file = model.modelFile else {
                throw Failure.unavailable(String(localized: "Téléchargez d'abord le modèle \(model.title) dans les réglages."))
            }
            let id = Settings.shared.dictationLanguage
            pieces = try await GGUFEngine.shared.transcribe(file: url, modelPath: file.path,
                                                           language: id == "auto" ? nil : String(id.prefix(2)),
                                                           timestamps: timestamps)
        default:
            pieces = try await whisper(url, model: model, timestamps: timestamps)
        }
        let cleaned = pieces.map { TranscriptPiece(start: $0.start, end: $0.end, text: clean($0.text)) }
            .filter { !$0.text.isEmpty }
        return cleaned
    }

    /// Retire les marqueurs que Whisper ajoute parfois sur les silences.
    static func clean(_ text: String) -> String {
        var t = text
        for noise in ["[BLANK_AUDIO]", "[Musique]", "[MUSIQUE]", "(musique)", "[Music]", "[ Silence ]", "[silence]",
                      "Sous-titres réalisés para la communauté d'Amara.org", "Sous-titrage ST' 501"] {
            t = t.replacingOccurrences(of: noise, with: "")
        }
        return t.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: Apple SpeechAnalyzer (macOS 26)

    @available(macOS 26.0, *)
    private static func appleAnalyzer(_ url: URL, timestamps: Bool) async throws -> [TranscriptPiece] {
        guard let locale = await SpeechTranscriber.supportedLocale(equivalentTo: Self.locale) else {
            throw Failure.unavailable(String(localized: "La langue \(Self.locale.identifier) n'est pas prise en charge par Apple."))
        }
        let transcriber = SpeechTranscriber(locale: locale, transcriptionOptions: [], reportingOptions: [],
                                            attributeOptions: timestamps ? [.audioTimeRange] : [])
        // Le modèle de la langue est téléchargé par macOS la première fois.
        if let request = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
            try await request.downloadAndInstall()
        }
        let analyzer = SpeechAnalyzer(modules: [transcriber])
        let collector = Task { () -> [TranscriptPiece] in
            var pieces: [TranscriptPiece] = []
            for try await result in transcriber.results {
                let range = result.range
                let start = range.start.seconds.isFinite ? range.start.seconds : 0
                let end = range.end.seconds.isFinite ? range.end.seconds : start
                pieces.append(TranscriptPiece(start: start, end: end, text: String(result.text.characters)))
            }
            return pieces
        }
        let file = try AVAudioFile(forReading: url)
        if let last = try await analyzer.analyzeSequence(from: file) {
            try await analyzer.finalizeAndFinish(through: last)
        } else {
            await analyzer.cancelAndFinishNow()
        }
        return try await collector.value
    }

    // MARK: Apple SFSpeechRecognizer (toutes versions)

    private static func appleClassic(_ url: URL) async throws -> [TranscriptPiece] {
        let status = await withCheckedContinuation { cont in
            SFSpeechRecognizer.requestAuthorization { cont.resume(returning: $0) }
        }
        guard status == .authorized else {
            throw Failure.unavailable(String(localized: "Autorisez la reconnaissance vocale dans Réglages Système › Confidentialité."))
        }
        guard let recognizer = SFSpeechRecognizer(locale: Self.locale), recognizer.isAvailable else {
            throw Failure.unavailable(String(localized: "La dictée Apple n'est pas disponible pour \(Self.locale.identifier)."))
        }
        let request = SFSpeechURLRecognitionRequest(url: url)
        if recognizer.supportsOnDeviceRecognition { request.requiresOnDeviceRecognition = true }
        request.addsPunctuation = true
        return try await withCheckedThrowingContinuation { cont in
            var done = false
            recognizer.recognitionTask(with: request) { result, error in
                guard !done else { return }
                if let result, result.isFinal {
                    done = true
                    let pieces = result.bestTranscription.segments.isEmpty
                        ? [TranscriptPiece(start: 0, end: 0, text: result.bestTranscription.formattedString)]
                        : Self.sentences(result.bestTranscription)
                    cont.resume(returning: pieces)
                } else if let error {
                    done = true
                    cont.resume(throwing: error)
                }
            }
        }
    }

    /// Regroupe les mots reconnus en phrases horodatées (coupure aux pauses de plus d'une seconde).
    private static func sentences(_ t: SFTranscription) -> [TranscriptPiece] {
        var pieces: [TranscriptPiece] = []
        var current: TranscriptPiece?
        for seg in t.segments {
            if var c = current, seg.timestamp - c.end < 1.0 {
                c.text += " " + seg.substring
                c.end = seg.timestamp + seg.duration
                current = c
            } else {
                if let c = current { pieces.append(c) }
                current = TranscriptPiece(start: seg.timestamp, end: seg.timestamp + seg.duration, text: seg.substring)
            }
        }
        if let c = current { pieces.append(c) }
        // Ponctuation : le texte formaté complet est plus juste pour une dictée courte.
        if pieces.count == 1 { pieces[0].text = t.formattedString }
        return pieces
    }

    // MARK: Whisper (whisper.cpp)

    private static func whisper(_ url: URL, model: TranscriptionModel, timestamps: Bool) async throws -> [TranscriptPiece] {
        guard let cli = WhisperCLI.path else {
            throw Failure.unavailable(String(localized: "Installez whisper.cpp : brew install whisper-cpp"))
        }
        guard let modelFile = model.modelFile else {
            throw Failure.unavailable(String(localized: "Téléchargez d'abord le modèle \(model.title) dans les réglages."))
        }
        let language = Settings.shared.dictationLanguage == "auto"
            ? "auto" : String(Self.locale.identifier.prefix(2))
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("tp-\(UUID().uuidString)")
        let process = Process()
        process.executableURL = URL(fileURLWithPath: cli)
        process.arguments = ["-m", modelFile.path, "-f", url.path, "-l", language, "-np", "-ocsv", "-of", base.path,
                             "-t", "\(max(4, ProcessInfo.processInfo.activeProcessorCount - 2))"]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            process.terminationHandler = { _ in cont.resume() }
            do { try process.run() } catch { cont.resume(throwing: error) }
        }
        let csvURL = base.appendingPathExtension("csv")
        defer { try? FileManager.default.removeItem(at: csvURL) }
        guard let csv = try? String(contentsOf: csvURL, encoding: .utf8) else { throw Failure.empty }
        // start,end,"text" (millisecondes)
        var pieces: [TranscriptPiece] = []
        for line in csv.components(separatedBy: .newlines).dropFirst() where !line.isEmpty {
            let parts = line.split(separator: ",", maxSplits: 2, omittingEmptySubsequences: false)
            guard parts.count == 3, let s = Double(parts[0]), let e = Double(parts[1]) else { continue }
            var text = String(parts[2]).trimmingCharacters(in: .whitespaces)
            if text.hasPrefix("\""), text.hasSuffix("\""), text.count >= 2 { text = String(text.dropFirst().dropLast()) }
            text = text.replacingOccurrences(of: "\"\"", with: "\"")
            pieces.append(TranscriptPiece(start: s / 1000, end: e / 1000, text: text))
        }
        if !timestamps {
            return [TranscriptPiece(start: 0, end: pieces.last?.end ?? 0,
                                    text: pieces.map { $0.text.trimmingCharacters(in: .whitespaces) }.joined(separator: " "))]
        }
        return pieces
    }
}

// MARK: - Téléchargement des modèles Whisper

/// Télécharge un modèle Whisper à la demande (bouton dans les réglages).
final class ModelDownloader: NSObject, ObservableObject, URLSessionDownloadDelegate {
    static let shared = ModelDownloader()

    @Published private(set) var progress: [String: Double] = [:]
    @Published private(set) var errors: [String: String] = [:]
    private var tasks: [Int: TranscriptionModel] = [:]
    private lazy var session = URLSession(configuration: .default, delegate: self, delegateQueue: .main)

    func download(_ model: TranscriptionModel) {
        guard let url = model.downloadURL, progress[model.rawValue] == nil else { return }
        errors[model.rawValue] = nil
        progress[model.rawValue] = 0
        let task = session.downloadTask(with: url)
        tasks[task.taskIdentifier] = model
        task.resume()
    }

    func cancel(_ model: TranscriptionModel) {
        session.getAllTasks { tasks in tasks.forEach { task in
            if self.tasks[task.taskIdentifier] == model { task.cancel() }
        } }
        progress[model.rawValue] = nil
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData _: Int64,
                    totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        guard let model = tasks[downloadTask.taskIdentifier], totalBytesExpectedToWrite > 0 else { return }
        progress[model.rawValue] = Double(totalBytesWritten) / Double(totalBytesExpectedToWrite)
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        guard let model = tasks[downloadTask.taskIdentifier], let name = model.fileName else { return }
        let status = (downloadTask.response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else {
            errors[model.rawValue] = String(localized: "Échec du téléchargement (\(status))")
            return
        }
        let folder = TranscriptionModel.modelsFolder
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let dest = folder.appendingPathComponent(name)
        try? FileManager.default.removeItem(at: dest)
        do { try FileManager.default.moveItem(at: location, to: dest) } catch {
            errors[model.rawValue] = error.localizedDescription
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let model = tasks.removeValue(forKey: task.taskIdentifier) else { return }
        progress[model.rawValue] = nil
        if let error, (error as NSError).code != NSURLErrorCancelled { errors[model.rawValue] = error.localizedDescription }
        if error == nil, errors[model.rawValue] == nil, model.modelFile != nil {
            Settings.shared.dictationModel = model.rawValue
            Toast.show(icon: "checkmark.circle", title: String(localized: "\(model.title) est prêt"),
                       message: String(localized: "La dictée et les réunions l'utilisent maintenant."), autoHide: 6)
        }
        NotificationCenter.default.post(name: .settingsChanged, object: nil)
    }
}

// MARK: - Écriture audio

/// Convertit n'importe quel flux audio en WAV 16 kHz mono (format de Whisper et d'Apple) et mesure le niveau.
final class AudioSink {
    private var file: AVAudioFile?
    private var converter: AVAudioConverter?
    private var sourceFormat: AVAudioFormat?
    private var smoothed: Float = 0
    private let lock = NSLock()
    let url: URL
    /// Niveau sonore lissé (0…1), appelé sur le fil principal.
    var onLevel: ((Float) -> Void)?

    static let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16000, channels: 1, interleaved: false)!

    init(url: URL) throws {
        self.url = url
        file = try AVAudioFile(forWriting: url, settings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 16000, AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false,
        ], commonFormat: .pcmFormatFloat32, interleaved: false)
    }

    func write(_ buffer: AVAudioPCMBuffer) {
        lock.lock(); defer { lock.unlock() }
        guard let file, buffer.frameLength > 0 else { return }
        if onLevel != nil, let data = buffer.floatChannelData?[0] {
            let n = Int(buffer.frameLength)
            var sum: Float = 0
            for i in 0..<n { sum += data[i] * data[i] }
            let rms = sqrt(sum / Float(max(n, 1)))
            let level = min(1, max(0, (20 * log10(max(rms, 1e-6)) + 50) / 40))
            smoothed = smoothed * 0.6 + level * 0.4
            let value = smoothed
            DispatchQueue.main.async { self.onLevel?(value) }
        }
        if converter == nil || sourceFormat != buffer.format {
            sourceFormat = buffer.format
            converter = AVAudioConverter(from: buffer.format, to: Self.format)
            converter?.downmix = true
        }
        guard let converter else { return }
        let ratio = Self.format.sampleRate / buffer.format.sampleRate
        let capacity = AVAudioFrameCount(Double(buffer.frameLength) * ratio + 64)
        guard let out = AVAudioPCMBuffer(pcmFormat: Self.format, frameCapacity: capacity) else { return }
        var consumed = false
        var error: NSError?
        converter.convert(to: out, error: &error) { _, status in
            if consumed { status.pointee = .noDataNow; return nil }
            consumed = true
            status.pointee = .haveData
            return buffer
        }
        if out.frameLength > 0 { try? file.write(from: out) }
    }

    /// Ferme le fichier.
    func close() {
        lock.lock(); defer { lock.unlock() }
        file = nil
        converter = nil
    }
}

// MARK: - Enregistrement du micro

/// Capte le micro en 16 kHz mono, et mesure le niveau pour l'orbe.
final class MicRecorder {
    private let engine = AVAudioEngine()
    private var sink: AudioSink?
    private(set) var url: URL?
    private(set) var startedAt: Date?
    var onLevel: ((Float) -> Void)?

    static func permission() async -> Bool {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: return true
        case .notDetermined: return await AVCaptureDevice.requestAccess(for: .audio)
        default: return false
        }
    }

    func start(to url: URL) throws {
        let input = engine.inputNode
        let inFormat = input.outputFormat(forBus: 0)
        guard inFormat.sampleRate > 0 else { throw Transcriber.Failure.unavailable(String(localized: "Aucun micro disponible.")) }
        let sink = try AudioSink(url: url)
        sink.onLevel = { [weak self] in self?.onLevel?($0) }
        self.sink = sink
        self.url = url
        input.installTap(onBus: 0, bufferSize: 2048, format: inFormat) { buffer, _ in sink.write(buffer) }
        engine.prepare()
        try engine.start()
        startedAt = Date()
    }

    /// Arrête l'enregistrement et renvoie la durée.
    @discardableResult
    func stop() -> TimeInterval {
        guard let startedAt else { return 0 }
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        sink?.close()
        sink = nil
        self.startedAt = nil
        return Date().timeIntervalSince(startedAt)
    }
}
