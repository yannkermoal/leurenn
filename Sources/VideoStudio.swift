import AppKit
import AVFoundation
#if canImport(FoundationModels)
import FoundationModels
#endif

// MARK: - Clics et curseur pendant l'enregistrement

/// Ce qui s'est passé pendant un enregistrement : clics et position du curseur, en coordonnées
/// relatives à l'écran filmé (0…1, origine en haut à gauche), en secondes depuis le début.
struct RecordingTrack: Codable, Equatable {
    struct Point: Codable, Equatable {
        var t: Double
        var x: Double
        var y: Double
    }
    var clicks: [Point] = []
    var cursor: [Point] = []

    /// Fichier caché à côté de la vidéo : « .Enregistrement ….json ».
    static func sidecar(for video: URL) -> URL {
        video.deletingLastPathComponent().appendingPathComponent("." + video.deletingPathExtension().lastPathComponent + ".json")
    }

    static func load(for video: URL) -> RecordingTrack? {
        guard let data = try? Data(contentsOf: sidecar(for: video)) else { return nil }
        return try? JSONDecoder().decode(RecordingTrack.self, from: data)
    }

    func save(for video: URL) {
        if let data = try? JSONEncoder().encode(self) { try? data.write(to: Self.sidecar(for: video)) }
    }
}

/// Note les clics et le curseur pendant que l'écran est filmé.
final class RecordingTracker {
    static let shared = RecordingTracker()

    private var track = RecordingTrack()
    private var frame = CGRect.zero
    private var start = Date()
    private var monitors: [Any] = []
    private var timer: Timer?

    func start(screenFrame: CGRect) {
        stopMonitoring()
        track = RecordingTrack()
        frame = screenFrame
        start = Date()
        let onClick: (NSEvent) -> Void = { [weak self] _ in self?.add(click: true) }
        if let global = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown], handler: onClick) {
            monitors.append(global)
        }
        if let local = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown], handler: { event in
            onClick(event)
            return event
        }) {
            monitors.append(local)
        }
        let timer = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in self?.add(click: false) }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func stop() -> RecordingTrack {
        stopMonitoring()
        return track
    }

    private func stopMonitoring() {
        monitors.forEach { NSEvent.removeMonitor($0) }
        monitors = []
        timer?.invalidate()
        timer = nil
    }

    private func add(click: Bool) {
        let mouse = NSEvent.mouseLocation
        guard frame.width > 0, frame.contains(mouse) || click else { return }
        let point = RecordingTrack.Point(t: Date().timeIntervalSince(start),
                                         x: min(1, max(0, (mouse.x - frame.minX) / frame.width)),
                                         y: min(1, max(0, (frame.maxY - mouse.y) / frame.height)))
        if click { track.clicks.append(point) } else { track.cursor.append(point) }
    }
}

// MARK: - Zoom automatique

/// Zoom façon Screen Studio : la caméra s'approche de chaque clic, suit les clics rapprochés, puis recule.
enum AutoZoom {
    struct Key: Equatable {
        var t: Double
        var scale: Double
        var x: Double
        var y: Double
    }

    /// Centre gardé dans l'image : la zone zoomée ne sort jamais du cadre.
    static func clamp(_ value: Double, scale: Double) -> Double {
        let half = 0.5 / scale
        return min(1 - half, max(half, value))
    }

    /// Images clés : 1 = plan large ; `zoom` autour des clics. Les clics à moins de 3 s l'un de l'autre
    /// forment une même séquence (la caméra glisse de l'un à l'autre sans reculer).
    static func keys(clicks: [RecordingTrack.Point], duration: Double, zoom: Double = 1.8) -> [Key] {
        guard duration > 0 else { return [] }
        var keys = [Key(t: 0, scale: 1, x: 0.5, y: 0.5)]
        var groups: [[RecordingTrack.Point]] = []
        for click in clicks.sorted(by: { $0.t < $1.t }) where click.t >= 0 && click.t < duration {
            if let last = groups.last?.last, click.t - last.t <= 3 { groups[groups.count - 1].append(click) }
            else { groups.append([click]) }
        }
        func add(_ key: Key) {
            var key = key
            key.t = min(duration, max(key.t, (keys.last?.t ?? 0) + 0.05))
            guard key.t > (keys.last?.t ?? 0) || keys.isEmpty else { return }
            keys.append(key)
        }
        for group in groups {
            guard let first = group.first, let last = group.last else { continue }
            let c0 = (clamp(first.x, scale: zoom), clamp(first.y, scale: zoom))
            add(Key(t: first.t - 0.6, scale: 1, x: 0.5, y: 0.5))
            add(Key(t: first.t, scale: zoom, x: c0.0, y: c0.1))
            var current = c0
            for click in group.dropFirst() {
                let next = (clamp(click.x, scale: zoom), clamp(click.y, scale: zoom))
                add(Key(t: click.t - 0.5, scale: zoom, x: current.0, y: current.1))
                add(Key(t: click.t, scale: zoom, x: next.0, y: next.1))
                current = next
            }
            add(Key(t: last.t + 1.5, scale: zoom, x: current.0, y: current.1))
            add(Key(t: last.t + 2.2, scale: 1, x: 0.5, y: 0.5))
        }
        if let end = keys.last, end.t < duration { keys.append(Key(t: duration, scale: end.scale, x: end.x, y: end.y)) }
        return keys
    }

    /// Transformation de l'image pour une image clé (repère vidéo : origine en haut à gauche).
    static func transform(_ key: Key, size: CGSize) -> CGAffineTransform {
        let s = key.scale
        let x0 = (key.x - 0.5 / s) * size.width
        let y0 = (key.y - 0.5 / s) * size.height
        return CGAffineTransform(a: s, b: 0, c: 0, d: s, tx: -x0 * s, ty: -y0 * s)
    }

    /// Version verticale (9:16) qui suit le curseur, pour les réseaux sociaux : position horizontale du cadre
    /// (0…1 = bord gauche du cadre), lissée sur ±1 s, une image clé toutes les 0,5 s.
    static func verticalKeys(cursor: [RecordingTrack.Point], duration: Double, sourceWidth: Double, cropWidth: Double) -> [(t: Double, x0: Double)] {
        guard duration > 0, sourceWidth > cropWidth else { return [(0, 0)] }
        let maxX0 = sourceWidth - cropWidth
        var result: [(t: Double, x0: Double)] = []
        var t = 0.0
        while t <= duration {
            let near = cursor.filter { abs($0.t - t) <= 1 }
            let x = near.isEmpty ? (result.isEmpty ? 0.5 : nil) : near.map(\.x).reduce(0, +) / Double(near.count)
            let x0 = x.map { min(maxX0, max(0, $0 * sourceWidth - cropWidth / 2)) } ?? result.last!.x0
            // Zone morte : on ne bouge pas pour moins de 8 % de l'image.
            if let last = result.last, abs(last.x0 - x0) < sourceWidth * 0.08 { result.append((t, last.x0)) }
            else { result.append((t, x0)) }
            t += 0.5
        }
        return result
    }
}

// MARK: - Atelier vidéo

/// Ce qu'on peut faire d'un enregistrement : zoom automatique, version verticale, chapitres et sous-titres.
enum VideoStudio {
    enum Failure: LocalizedError {
        case message(String)
        var errorDescription: String? { if case .message(let m) = self { return m }; return nil }
    }

    /// Dernier enregistrement de l'écran (hors versions déjà montées).
    static var latestRecording: URL? {
        let folder = ScreenRecorder.folder
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        return files.filter { $0.pathExtension == "mp4" && !$0.lastPathComponent.hasPrefix(".") &&
            !$0.deletingPathExtension().lastPathComponent.hasSuffix(")") }
            .max { a, b in
                let da = (try? a.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                let db = (try? b.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                return da < db
            }
    }

    static func derived(_ video: URL, _ suffix: String, ext: String = "mp4") -> URL {
        video.deletingLastPathComponent().appendingPathComponent("\(video.deletingPathExtension().lastPathComponent) (\(suffix)).\(ext)")
    }

    // MARK: Montage

    /// Vidéo zoomée sur les clics : « … (zoom).mp4 ».
    static func zoomed(_ video: URL, zoom: Double = 1.8) async throws -> URL {
        guard let track = RecordingTrack.load(for: video), !track.clicks.isEmpty else {
            throw Failure.message(String(localized: "Aucun clic noté pour cette vidéo : le zoom suit les clics faits pendant l'enregistrement."))
        }
        let asset = AVURLAsset(url: video)
        let duration = try await asset.load(.duration)
        guard let videoTrack = try await asset.loadTracks(withMediaType: .video).first else { throw Failure.message(String(localized: "Pas d'image dans la vidéo.")) }
        let size = try await videoTrack.load(.naturalSize)
        let keys = AutoZoom.keys(clicks: track.clicks, duration: duration.seconds, zoom: zoom)
        let layer = AVMutableVideoCompositionLayerInstruction(assetTrack: videoTrack)
        apply(keys.map { ($0.t, AutoZoom.transform($0, size: size)) }, to: layer)
        let output = derived(video, "zoom")
        try await export(asset, duration: duration, renderSize: size, layer: layer, to: output)
        return output
    }

    /// Version verticale 9:16 qui suit le curseur : « … (vertical).mp4 ».
    static func vertical(_ video: URL) async throws -> URL {
        let asset = AVURLAsset(url: video)
        let duration = try await asset.load(.duration)
        guard let videoTrack = try await asset.loadTracks(withMediaType: .video).first else { throw Failure.message(String(localized: "Pas d'image dans la vidéo.")) }
        let size = try await videoTrack.load(.naturalSize)
        var cropWidth = (size.height * 9 / 16).rounded()
        cropWidth -= cropWidth.truncatingRemainder(dividingBy: 2)
        guard size.width > cropWidth else { throw Failure.message(String(localized: "La vidéo est déjà verticale.")) }
        let cursor = RecordingTrack.load(for: video)?.cursor ?? []
        let keys = AutoZoom.verticalKeys(cursor: cursor, duration: duration.seconds, sourceWidth: size.width, cropWidth: cropWidth)
        let layer = AVMutableVideoCompositionLayerInstruction(assetTrack: videoTrack)
        apply(keys.map { ($0.t, CGAffineTransform(translationX: -$0.x0, y: 0)) }, to: layer)
        let output = derived(video, "vertical")
        try await export(asset, duration: duration, renderSize: CGSize(width: cropWidth, height: size.height), layer: layer, to: output)
        return output
    }

    private static func apply(_ keys: [(Double, CGAffineTransform)], to layer: AVMutableVideoCompositionLayerInstruction) {
        guard let first = keys.first else { return }
        layer.setTransform(first.1, at: .zero)
        for (a, b) in zip(keys, keys.dropFirst()) where b.0 > a.0 {
            let range = CMTimeRange(start: CMTime(seconds: a.0, preferredTimescale: 600),
                                    end: CMTime(seconds: b.0, preferredTimescale: 600))
            layer.setTransformRamp(fromStart: a.1, toEnd: b.1, timeRange: range)
        }
    }

    private static func export(_ asset: AVAsset, duration: CMTime, renderSize: CGSize,
                               layer: AVMutableVideoCompositionLayerInstruction, to output: URL) async throws {
        let instruction = AVMutableVideoCompositionInstruction()
        instruction.timeRange = CMTimeRange(start: .zero, duration: duration)
        instruction.layerInstructions = [layer]
        let composition = AVMutableVideoComposition()
        composition.renderSize = renderSize
        composition.frameDuration = CMTime(value: 1, timescale: 30)
        composition.instructions = [instruction]
        guard let session = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetHighestQuality) else {
            throw Failure.message(String(localized: "Export vidéo indisponible."))
        }
        try? FileManager.default.removeItem(at: output)
        session.outputURL = output
        session.outputFileType = .mp4
        session.videoComposition = composition
        await session.export()
        guard session.status == .completed else {
            throw session.error ?? Failure.message(String(localized: "L'export de la vidéo a échoué."))
        }
    }

    // MARK: Chapitres, résumé, sous-titres

    /// Son de la vidéo (tous les sons mélangés) en WAV 16 kHz mono, pour la transcription.
    static func extractAudio(_ video: URL, to wav: URL) async throws {
        let asset = AVURLAsset(url: video)
        let tracks = try await asset.loadTracks(withMediaType: .audio)
        guard !tracks.isEmpty else { throw Failure.message(String(localized: "Cette vidéo n'a pas de son.")) }
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderAudioMixOutput(audioTracks: tracks, audioSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 16000, AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false,
        ])
        reader.add(output)
        guard reader.startReading() else { throw reader.error ?? Failure.message(String(localized: "Lecture du son impossible.")) }
        var pcm = Data()
        while let buffer = output.copyNextSampleBuffer() {
            guard let block = CMSampleBufferGetDataBuffer(buffer) else { continue }
            let length = CMBlockBufferGetDataLength(block)
            var chunk = Data(count: length)
            chunk.withUnsafeMutableBytes { raw in
                _ = CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: length, destination: raw.baseAddress!)
            }
            pcm.append(chunk)
        }
        guard reader.status == .completed else { throw reader.error ?? Failure.message(String(localized: "Lecture du son interrompue.")) }
        try wavFile(pcm16: pcm, sampleRate: 16000).write(to: wav)
    }

    static func wavFile(pcm16 data: Data, sampleRate: UInt32) -> Data {
        func le<T: FixedWidthInteger>(_ v: T) -> Data { withUnsafeBytes(of: v.littleEndian) { Data($0) } }
        var header = Data("RIFF".utf8)
        header += le(UInt32(36 + data.count)) + Data("WAVEfmt ".utf8)
        header += le(UInt32(16)) + le(UInt16(1)) + le(UInt16(1)) + le(sampleRate) + le(sampleRate * 2) + le(UInt16(2)) + le(UInt16(16))
        header += Data("data".utf8) + le(UInt32(data.count))
        return header + data
    }

    /// « 00:01:02,500 » (SRT) ou « 1:02 » (chapitres).
    static func timestamp(_ seconds: Double, srt: Bool) -> String {
        let total = max(0, seconds)
        let h = Int(total) / 3600, m = Int(total) % 3600 / 60, s = Int(total) % 60
        if srt { return String(format: "%02d:%02d:%02d,%03d", h, m, s, Int((total - floor(total)) * 1000)) }
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
    }

    /// Sous-titres SRT : morceaux de 2 lignes de 42 caractères au plus.
    static func srt(_ pieces: [TranscriptPiece]) -> String {
        var cues: [(Double, Double, String)] = []
        for piece in pieces {
            let words = piece.text.split(separator: " ").map(String.init)
            guard !words.isEmpty else { continue }
            var groups: [[String]] = [[]]
            for word in words {
                if (groups[groups.count - 1] + [word]).joined(separator: " ").count > 84 { groups.append([]) }
                groups[groups.count - 1].append(word)
            }
            let span = max(0.5, piece.end - piece.start)
            let total = Double(words.count)
            var done = 0.0
            for group in groups {
                let start = piece.start + span * done / total
                done += Double(group.count)
                let end = piece.start + span * done / total
                cues.append((start, end, wrap(group.joined(separator: " "))))
            }
        }
        return cues.enumerated().map { i, cue in
            "\(i + 1)\n\(timestamp(cue.0, srt: true)) --> \(timestamp(cue.1, srt: true))\n\(cue.2)\n"
        }.joined(separator: "\n")
    }

    private static func wrap(_ text: String) -> String {
        guard text.count > 42, let space = text.indices.filter({ text[$0] == " " })
            .min(by: { abs(text.distance(from: text.startIndex, to: $0) - text.count / 2) < abs(text.distance(from: text.startIndex, to: $1) - text.count / 2) })
        else { return text }
        return text[..<space] + "\n" + text[text.index(after: space)...]
    }

    /// Transcription horodatée, une ligne par morceau : « [1:02] texte ».
    static func timedTranscript(_ pieces: [TranscriptPiece]) -> String {
        pieces.map { "[\(timestamp($0.start, srt: false))] \($0.text)" }.joined(separator: "\n")
    }

    static var chapterInstructions: String { "Tu découpes des vidéos en chapitres clairs. Réponds en français, en Markdown, sans phrase d'introduction.".inAppLanguage }

    static func chapterRequest(_ transcript: String) -> String {
        """
        Voici la transcription horodatée d'une vidéo (« [minutes:secondes] texte »).
        Écris exactement :
        1. « ### Résumé » puis 2 ou 3 phrases ;
        2. « ### Chapitres » puis une ligne par chapitre au format « 0:00 Titre court » (format YouTube),
           le premier à 0:00, 3 à 10 chapitres, chaque heure prise dans la transcription ;
        3. « ### Points clés » puis 3 à 5 puces.
        N'invente rien qui ne soit pas dans la transcription.

        \(transcript)
        """
    }

    /// Chapitres sans IA : un toutes les ~2 minutes (ou 4 au total), nommés par leurs premiers mots.
    static func simpleChapters(_ pieces: [TranscriptPiece]) -> String {
        guard let end = pieces.last?.end else { return "" }
        let step = max(30, min(120, end / 4))
        var lines: [String] = []
        var next = 0.0
        for piece in pieces where piece.start >= next || lines.isEmpty {
            let words = piece.text.split(separator: " ").prefix(7).joined(separator: " ")
            lines.append("\(timestamp(lines.isEmpty ? 0 : piece.start, srt: false)) \(words)…")
            next = piece.start + step
        }
        return "### Chapitres\n" + lines.joined(separator: "\n")
    }

    /// Résumé et chapitres : Apple Intelligence sur ce Mac d'abord, sinon Claude ou Gemini (votre clé), sinon découpage simple.
    static func chapters(for pieces: [TranscriptPiece]) async -> (text: String, source: String) {
        let transcript = String(timedTranscript(pieces).prefix(60_000))
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *), case .available = SystemLanguageModel.default.availability, transcript.count < 12_000 {
            let session = LanguageModelSession(instructions: chapterInstructions)
            if let r = try? await session.respond(to: chapterRequest(transcript)) {
                return (r.content.trimmingCharacters(in: .whitespacesAndNewlines), "Apple Intelligence")
            }
        }
        #endif
        if let provider = OnlineAI.title,
           let answer = try? await OnlineAI.complete(system: chapterInstructions, prompt: chapterRequest(transcript), maxTokens: 2000) {
            return (answer.trimmingCharacters(in: .whitespacesAndNewlines), provider)
        }
        return (simpleChapters(pieces), "découpage automatique")
    }

    /// Sous-titres « … .srt » et fiche « … (chapitres).md » à côté de la vidéo.
    static func describe(_ video: URL) async throws -> (srt: URL, notes: URL, chapters: String) {
        let wav = FileManager.default.temporaryDirectory.appendingPathComponent("touchpresent-\(UUID().uuidString).wav")
        defer { try? FileManager.default.removeItem(at: wav) }
        try await extractAudio(video, to: wav)
        let pieces = try await Transcriber.transcribe(wav, timestamps: true)
        guard !pieces.isEmpty else { throw Transcriber.Failure.empty }
        let srtURL = video.deletingPathExtension().appendingPathExtension("srt")
        try srt(pieces).write(to: srtURL, atomically: true, encoding: .utf8)
        let (text, source) = await chapters(for: pieces)
        let notes = derived(video, "chapitres", ext: "md")
        let body = """
            # \(video.deletingPathExtension().lastPathComponent)

            \(text)

            _Chapitres : \(source). Sous-titres : \(srtURL.lastPathComponent)._

            ### Transcription
            \(timedTranscript(pieces))
            """
        try body.write(to: notes, atomically: true, encoding: .utf8)
        return (srtURL, notes, text)
    }

    // MARK: Depuis l'app

    static func run(_ title: String, icon: String, video: URL? = nil, _ work: @escaping (URL) async throws -> Void) {
        guard let video = video ?? latestRecording else {
            Toast.show(icon: icon, title: title, message: String(localized: "Enregistrez d'abord l'écran en vidéo (lanceur › « Enregistrer l'écran »)."), autoHide: 5)
            return
        }
        Toast.show(icon: icon, title: title, message: String(localized: "\(video.deletingPathExtension().lastPathComponent)… (quelques instants)"), autoHide: 4)
        Task { @MainActor in
            do { try await work(video) } catch {
                Toast.show(icon: "exclamationmark.triangle", title: title, message: error.localizedDescription, autoHide: 8)
            }
        }
    }

    static func showResult(_ url: URL, title: String) {
        Toast.show(icon: "film", title: title, message: url.lastPathComponent,
                   primary: (String(localized: "Ouvrir"), { NSWorkspace.shared.open(url) }),
                   secondary: (String(localized: "Afficher"), { NSWorkspace.shared.activateFileViewerSelecting([url]) }), autoHide: 12)
    }

    static func makeZoom(_ video: URL? = nil) {
        run(String(localized: "Zoom automatique"), icon: "plus.magnifyingglass", video: video) { showResult(try await zoomed($0), title: String(localized: "Vidéo zoomée prête")) }
    }

    static func makeVertical(_ video: URL? = nil) {
        run(String(localized: "Version verticale"), icon: "rectangle.portrait", video: video) { showResult(try await vertical($0), title: String(localized: "Vidéo verticale prête")) }
    }

    static func makeChapters(_ video: URL? = nil) {
        run(String(localized: "Chapitres et sous-titres"), icon: "list.bullet.rectangle", video: video) { video in
            let result = try await describe(video)
            let chapterLines = result.chapters
            Toast.show(icon: "list.bullet.rectangle", title: String(localized: "Chapitres et sous-titres prêts"),
                       message: String(localized: "\(result.notes.lastPathComponent) et \(result.srt.lastPathComponent)"),
                       primary: (String(localized: "Ouvrir"), { NSWorkspace.shared.open(result.notes) }),
                       secondary: (String(localized: "Copier les chapitres"), {
                           NSPasteboard.general.clearContents()
                           NSPasteboard.general.setString(chapterLines, forType: .string)
                       }), autoHide: 14)
        }
    }

    static var launcherItems: [LauncherItem] {
        [
            LauncherItem(id: "video.zoom", title: String(localized: "Vidéo : zoom automatique sur les clics"), subtitle: String(localized: "Dernier enregistrement de l'écran"),
                         kind: "Vidéo", icon: .symbol("plus.magnifyingglass", .pink), keywords: ["zoom", "vidéo", "montage", "clics", "screen studio", "enregistrement", "video", "editing", "clicks", "recording"]) {
                makeZoom()
            },
            LauncherItem(id: "video.vertical", title: String(localized: "Vidéo : version verticale (9:16)"), subtitle: String(localized: "Suit le curseur, pour les réseaux sociaux"),
                         kind: "Vidéo", icon: .symbol("rectangle.portrait", .pink), keywords: ["vertical", "vidéo", "réseaux", "shorts", "reels", "tiktok", "9:16", "video", "social", "portrait"]) {
                makeVertical()
            },
            LauncherItem(id: "video.share", title: String(localized: "Page de partage de la session"), subtitle: String(localized: "Vidéo, sous-titres, chapitres, diapos et répétition"),
                         kind: "Vidéo", icon: .symbol("square.and.arrow.up", .pink), keywords: ["partage", "page", "web", "session", "html", "envoyer", "publier", "share", "send", "publish"]) {
                SharePage.create()
            },
            LauncherItem(id: "video.chapters", title: String(localized: "Vidéo : chapitres, résumé et sous-titres"), subtitle: String(localized: "Transcrit sur ce Mac · fichier .srt"),
                         kind: "Vidéo", icon: .symbol("list.bullet.rectangle", .pink), keywords: ["chapitres", "sous-titres", "srt", "résumé", "youtube", "vidéo", "transcription", "chapters", "subtitles", "captions", "summary", "video"]) {
                makeChapters()
            },
        ]
    }
}
