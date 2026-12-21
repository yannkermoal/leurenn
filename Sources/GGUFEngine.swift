import AVFoundation
import Foundation

/// Moteur transcribe.cpp (modèles GGUF : Parakeet, Cohere Transcribe…), intégré à l'app.
/// Le modèle reste chargé entre deux dictées pour répondre tout de suite, puis il est libéré
/// après 30 minutes sans servir.
final class GGUFEngine {
    static let shared = GGUFEngine()

    private let queue = DispatchQueue(label: "TouchPresent.gguf", qos: .userInitiated)
    private var session: OpaquePointer?
    private var loadedPath: String?
    private var backendsReady = false
    private var unloadWork: DispatchWorkItem?

    enum Failure: LocalizedError {
        case engine(String)
        var errorDescription: String? {
            switch self { case .engine(let why): return why }
        }
    }

    /// Charge le modèle à l'avance (au début d'une dictée), pour gagner du temps à la fin.
    func preload(_ path: String) {
        queue.async { _ = try? self.open(path) }
    }

    /// Transcrit un fichier WAV 16 kHz mono.
    func transcribe(file: URL, modelPath: String, language: String?, timestamps: Bool) async throws -> [TranscriptPiece] {
        let samples = try Self.readSamples(file)
        guard !samples.isEmpty else { return [] }
        return try await withCheckedThrowingContinuation { cont in
            queue.async {
                do {
                    cont.resume(returning: try self.run(samples, modelPath: modelPath, language: language,
                                                        timestamps: timestamps))
                } catch {
                    cont.resume(throwing: error)
                }
            }
        }
    }

    /// Libère le modèle avant de quitter (Metal exige que tout soit libéré avant la fin du processus).
    func shutdown() {
        queue.sync {
            unloadWork?.cancel()
            if let session { transcribe_session_free(session) }
            session = nil
            loadedPath = nil
        }
    }

    // MARK: Sur la file du moteur

    private func open(_ path: String) throws -> OpaquePointer {
        if let session, loadedPath == path { return session }
        if let session { transcribe_session_free(session) }
        session = nil
        loadedPath = nil
        if !backendsReady {
            transcribe_log_set(nil, nil)  // silencieux
            _ = transcribe_init_backends_default()
            backendsReady = true
        }
        var opened: OpaquePointer?
        let status = transcribe_open(path, nil, nil, &opened)
        guard status == TRANSCRIBE_OK, let opened else {
            throw Failure.engine(String(localized: "Impossible de charger le modèle (\(Self.describe(status)))."))
        }
        session = opened
        loadedPath = path
        return opened
    }

    private func run(_ samples: [Float], modelPath: String, language: String?, timestamps: Bool) throws -> [TranscriptPiece] {
        defer { scheduleUnload() }
        let session = try open(modelPath)
        var status = runOnce(session, samples, language: language)
        if status == TRANSCRIBE_ERR_UNSUPPORTED_LANGUAGE, language != nil {
            status = runOnce(session, samples, language: nil)  // modèle sans réglage de langue
        }
        guard status == TRANSCRIBE_OK else {
            throw Failure.engine(String(localized: "La transcription a échoué (\(Self.describe(status)))."))
        }
        if transcribe_was_truncated(session), samples.count > 16000 * 30 {
            return try chunked(session, samples, language: language)
        }
        return pieces(session, offset: 0, timestamps: timestamps)
    }

    private func runOnce(_ session: OpaquePointer, _ samples: [Float], language: String?) -> transcribe_status {
        var params = transcribe_run_params()
        transcribe_run_params_init(&params)
        params.timestamps = TRANSCRIBE_TIMESTAMPS_AUTO  // le plus fin possible : mots ou jetons
        return samples.withUnsafeBufferPointer { pcm in
            if let language {
                return language.withCString { code in
                    params.language = code
                    return transcribe_run(session, pcm.baseAddress, Int32(pcm.count), &params)
                }
            }
            return transcribe_run(session, pcm.baseAddress, Int32(pcm.count), &params)
        }
    }

    /// Repli pour un modèle qui ne découpe pas lui-même les longs enregistrements : morceaux de 30 s.
    private func chunked(_ session: OpaquePointer, _ samples: [Float], language: String?) throws -> [TranscriptPiece] {
        var all: [TranscriptPiece] = []
        let size = 16000 * 30
        var start = 0
        while start < samples.count {
            let end = min(samples.count, start + size)
            let chunk = Array(samples[start..<end])
            if runOnce(session, chunk, language: language) == TRANSCRIBE_OK {
                all += pieces(session, offset: Double(start) / 16000, timestamps: true)
            }
            start = end
        }
        return all
    }

    private func pieces(_ session: OpaquePointer, offset: Double, timestamps: Bool) -> [TranscriptPiece] {
        let count = Int(transcribe_n_segments(session))
        if !timestamps || count == 0 {
            let text = transcribe_full_text(session).map { String(cString: $0) } ?? ""
            return [TranscriptPiece(start: offset, end: offset, text: text)]
        }
        if let sentences = sentences(session, offset: offset), !sentences.isEmpty { return sentences }
        var result: [TranscriptPiece] = []
        for i in 0..<count {
            var segment = transcribe_segment()
            transcribe_segment_init(&segment)
            guard transcribe_get_segment(session, Int32(i), &segment) == TRANSCRIBE_OK, let text = segment.text else { continue }
            result.append(TranscriptPiece(start: offset + Double(segment.t0_ms) / 1000,
                                          end: offset + Double(segment.t1_ms) / 1000,
                                          text: String(cString: text)))
        }
        return result
    }

    /// Regroupe les mots en phrases horodatées : fin de phrase (. ? !) ou pause de plus d'une seconde.
    private func sentences(_ session: OpaquePointer, offset: Double) -> [TranscriptPiece]? {
        let n = Int(transcribe_n_words(session))
        guard n > 0 else { return nil }
        var result: [TranscriptPiece] = []
        var current: TranscriptPiece?
        for i in 0..<n {
            var word = transcribe_word()
            transcribe_word_init(&word)
            guard transcribe_get_word(session, Int32(i), &word) == TRANSCRIBE_OK, let raw = word.text else { continue }
            let text = String(cString: raw)
            let t0 = offset + Double(word.t0_ms) / 1000, t1 = offset + Double(word.t1_ms) / 1000
            if var c = current, t0 - c.end < 1.0 {
                c.text += text.hasPrefix(" ") || [",", ".", "?", "!", "'", "’"].contains(where: text.hasPrefix) ? text : " " + text
                c.end = t1
                current = c
            } else {
                if let c = current { result.append(c) }
                current = TranscriptPiece(start: t0, end: t1, text: text.trimmingCharacters(in: .whitespaces))
            }
            if let c = current, let last = c.text.trimmingCharacters(in: .whitespaces).last, ".?!".contains(last),
               c.end - c.start > 3 {
                result.append(c)
                current = nil
            }
        }
        if let c = current { result.append(c) }
        return result.map { TranscriptPiece(start: $0.start, end: $0.end,
                                            text: $0.text.trimmingCharacters(in: .whitespaces)) }
    }

    private func scheduleUnload() {
        unloadWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, let session = self.session else { return }
            transcribe_session_free(session)
            self.session = nil
            self.loadedPath = nil
        }
        unloadWork = work
        queue.asyncAfter(deadline: .now() + 30 * 60, execute: work)
    }

    // MARK: Outils

    private static func describe(_ status: transcribe_status) -> String {
        transcribe_status_string(Int32(status.rawValue)).map { String(cString: $0) } ?? String(localized: "erreur \(Int(status.rawValue))")
    }

    /// Lit un WAV en échantillons Float 16 kHz mono (format écrit par AudioSink).
    static func readSamples(_ url: URL) throws -> [Float] {
        let file = try AVAudioFile(forReading: url, commonFormat: .pcmFormatFloat32, interleaved: false)
        let format = file.processingFormat
        guard format.sampleRate == 16000, format.channelCount == 1 else {
            throw Failure.engine(String(localized: "Format audio inattendu (\(Int(format.sampleRate)) Hz)."))
        }
        let frames = AVAudioFrameCount(file.length)
        guard frames > 0, let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames) else { return [] }
        try file.read(into: buffer)
        guard let data = buffer.floatChannelData?[0] else { return [] }
        return Array(UnsafeBufferPointer(start: data, count: Int(buffer.frameLength)))
    }
}
