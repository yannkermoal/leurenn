import AVFoundation
import AppKit
import CoreAudio
import ScreenCaptureKit
#if canImport(FoundationModels)
import FoundationModels
#endif

// MARK: - Enregistrement des réunions

/// Enregistre un appel ou une réunion : votre micro (« Moi ») et le son de l'ordinateur (« Participants »),
/// puis écrit un compte rendu en Markdown (résumé + transcription horodatée) dans le dossier cloud.
final class MeetingRecorder: NSObject, ObservableObject, SCStreamOutput, SCStreamDelegate {
    static let shared = MeetingRecorder()

    @Published private(set) var isRecording = false
    @Published private(set) var startedAt: Date?
    /// Étape du traitement en cours (« Transcription… »), nil sinon.
    @Published private(set) var status: String?
    @Published private(set) var notes: [URL] = []

    private let mic = MicRecorder()
    private var stream: SCStream?
    private var systemSink: AudioSink?
    private var folder: URL?
    private var title = "Réunion"
    private var app: String?
    private var systemAudioMissing = false
    private let audioQueue = DispatchQueue(label: "TouchPresent.meeting.audio")

    // Détection des réunions
    private var detectTimer: Timer?
    private var promptedForCall = false

    static var notesFolder: URL { NotesStorage.folder.appendingPathComponent("Réunions", isDirectory: true) }

    override init() {
        super.init()
        reloadNotes()
    }

    var elapsed: TimeInterval { startedAt.map { Date().timeIntervalSince($0) } ?? 0 }

    var menuBarText: String? {
        guard isRecording else { return nil }
        return "● " + PresentationTimer.format(Int(elapsed))
    }

    func toggle() { isRecording ? stop() : start() }

    // MARK: Début

    func start(title: String? = nil) {
        guard !isRecording, status == nil else { return }
        if DictationController.shared.isActive { DictationController.shared.cancel() }
        let meeting = Self.detectMeetingApp()
        promptedForCall = true
        app = meeting?.name
        self.title = title ?? meeting.map { "Réunion \($0.name)" } ?? "Réunion"
        Task { @MainActor in
            guard await MicRecorder.permission() else {
                Toast.show(icon: "mic.slash", title: String(localized: "Micro non autorisé"),
                           message: String(localized: "Autorisez le micro pour Leurenn dans Réglages Système › Confidentialité."))
                return
            }
            let dir = FileManager.default.temporaryDirectory.appendingPathComponent("reunion-\(UUID().uuidString)")
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            self.folder = dir
            do {
                try self.mic.start(to: dir.appendingPathComponent("moi.wav"))
            } catch {
                Toast.show(icon: "mic.slash", title: String(localized: "Enregistrement impossible"), message: error.localizedDescription)
                return
            }
            self.isRecording = true
            self.startedAt = Date()
            self.changed()
            await self.startSystemAudio(into: dir.appendingPathComponent("participants.wav"))
            Toast.show(icon: "record.circle", title: String(localized: "Enregistrement de la réunion"),
                       message: self.systemAudioMissing
                           ? String(localized: "Seul votre micro est enregistré : autorisez « Enregistrement de l'écran » pour entendre les participants.")
                           : String(localized: "Votre voix et celle des participants sont enregistrées sur ce Mac.")
                               + (Shortcut.meeting.keys.isEmpty ? "" : " " + String(localized: "\(Shortcut.meeting.keys) pour arrêter.")),
                       primary: (String(localized: "Arrêter"), { [weak self] in self?.stop() }), autoHide: 6)
        }
    }

    /// Son de l'ordinateur (les participants) avec ScreenCaptureKit.
    private func startSystemAudio(into url: URL) async {
        systemAudioMissing = false
        do {
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            guard let display = content.displays.first else { throw Transcriber.Failure.empty }
            let filter = SCContentFilter(display: display, excludingApplications: [], exceptingWindows: [])
            let config = SCStreamConfiguration()
            config.capturesAudio = true
            config.excludesCurrentProcessAudio = true
            config.sampleRate = 48000
            config.channelCount = 1
            config.width = 2
            config.height = 2
            config.minimumFrameInterval = CMTime(value: 1, timescale: 1)
            let sink = try AudioSink(url: url)
            let stream = SCStream(filter: filter, configuration: config, delegate: self)
            try stream.addStreamOutput(self, type: .audio, sampleHandlerQueue: audioQueue)
            try await stream.startCapture()
            systemSink = sink
            self.stream = stream
        } catch {
            systemAudioMissing = true
        }
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .audio, let sink = systemSink, let buffer = Self.pcmBuffer(from: sampleBuffer) else { return }
        sink.write(buffer)
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        DispatchQueue.main.async { self.systemAudioMissing = true }
    }

    static func pcmBuffer(from sample: CMSampleBuffer) -> AVAudioPCMBuffer? {
        guard let description = sample.formatDescription,
              let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(description) else { return nil }
        var streamDescription = asbd.pointee
        guard let format = AVAudioFormat(streamDescription: &streamDescription) else { return nil }
        let frames = AVAudioFrameCount(CMSampleBufferGetNumSamples(sample))
        guard frames > 0, let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames) else { return nil }
        buffer.frameLength = frames
        let status = CMSampleBufferCopyPCMDataIntoAudioBufferList(sample, at: 0, frameCount: Int32(frames),
                                                                   into: buffer.mutableAudioBufferList)
        return status == noErr ? buffer : nil
    }

    // MARK: Fin et compte rendu

    func stop() {
        guard isRecording, let folder else { return }
        let duration = mic.stop()
        let stream = self.stream
        self.stream = nil
        isRecording = false
        status = String(localized: "Transcription de la réunion…")
        changed()
        let title = self.title, app = self.app, started = startedAt ?? Date()
        startedAt = nil
        Task { @MainActor in
            if let stream { try? await stream.stopCapture() }
            self.audioQueue.sync { self.systemSink?.close() }
            self.systemSink = nil
            do {
                let url = try await self.writeReport(folder: folder, title: title, app: app, started: started,
                                                     duration: duration)
                self.status = nil
                self.reloadNotes()
                self.changed()
                Toast.show(icon: "doc.text", title: String(localized: "Compte rendu prêt"), message: url.deletingPathExtension().lastPathComponent,
                           primary: (String(localized: "Ouvrir"), { NSWorkspace.shared.open(url) }),
                           secondary: (String(localized: "Dossier"), { MeetingRecorder.revealFolder() }), autoHide: 15)
            } catch {
                self.status = nil
                self.changed()
                Toast.show(icon: "exclamationmark.triangle", title: String(localized: "Transcription impossible"),
                           message: error.localizedDescription + (Settings.shared.keepMeetingAudio ? " " + String(localized: "L'audio est gardé dans Réunions › Audio.") : ""),
                           autoHide: 12)
            }
            try? FileManager.default.removeItem(at: folder)
        }
    }

    private struct Line { var start: Double; var speaker: String; var text: String }

    @MainActor
    private func writeReport(folder: URL, title: String, app: String?, started: Date, duration: TimeInterval) async throws -> URL {
        let fm = FileManager.default
        let model = TranscriptionModel.current
        let micURL = folder.appendingPathComponent("moi.wav")
        let systemURL = folder.appendingPathComponent("participants.wav")
        let hasSystem = fm.fileExists(atPath: systemURL.path) && Self.hasSound(systemURL)

        // Audio gardé (avant la transcription, pour ne rien perdre en cas d'échec).
        let base = Self.fileName(for: started, title: title)
        try? fm.createDirectory(at: Self.notesFolder, withIntermediateDirectories: true)
        var audioURL: URL?
        if Settings.shared.keepMeetingAudio {
            let dir = Self.notesFolder.appendingPathComponent("Audio", isDirectory: true)
            try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
            let dest = dir.appendingPathComponent(base + ".m4a")
            if (try? Self.mix([micURL] + (hasSystem ? [systemURL] : []), to: dest)) != nil { audioURL = dest }
        }

        status = String(localized: "Transcription de votre voix…")
        var lines = try await Transcriber.transcribe(micURL, model: model, timestamps: true)
            .map { Line(start: $0.start, speaker: "Moi", text: $0.text) }
        if hasSystem {
            status = String(localized: "Transcription des participants…")
            let others = (try? await Transcriber.transcribe(systemURL, model: model, timestamps: true)) ?? []
            lines += others.map { Line(start: $0.start, speaker: "Participants", text: $0.text) }
        }
        lines.sort { $0.start < $1.start }
        // Regroupe les phrases consécutives d'une même personne.
        var merged: [Line] = []
        for line in lines {
            if var last = merged.last, last.speaker == line.speaker, line.start - last.start < 45 {
                last.text += " " + line.text
                merged[merged.count - 1] = last
            } else {
                merged.append(line)
            }
        }
        let transcript = merged.map { "**[\(Self.clock($0.start))] \($0.speaker)** : \($0.text)" }.joined(separator: "\n\n")
        guard !merged.isEmpty else { throw Transcriber.Failure.empty }

        var summary: String?
        let plain = merged.map { "\($0.speaker) : \($0.text)" }.joined(separator: "\n")
        if Settings.shared.meetingSummary {
            status = String(localized: "Résumé avec Apple Intelligence…")
            summary = await Self.summarize(plain)
        }
        // Sans Apple Intelligence : Claude ou Gemini, seulement si vous l'avez autorisé (la transcription est envoyée).
        if summary == nil, Settings.shared.meetingOnlineSummary, let provider = OnlineAI.title {
            status = String(localized: "Résumé avec \(provider)…")
            summary = try? await OnlineAI.complete(system: Self.summaryInstructions,
                                                   prompt: Self.summaryRequest + "\n\n" + String(plain.prefix(120_000)),
                                                   maxTokens: 2500)
        }
        let actions = summary.map(MeetingActions.extract) ?? []
        if !actions.isEmpty, Settings.shared.meetingTasksPostIt {
            PostItController.shared.addNote(text: MeetingActions.postIt(title: title, actions: actions))
        }
        if !actions.isEmpty, Settings.shared.meetingTasksList { MeetingActions.addToTasks(actions, title: title) }

        let date = started.formatted(.dateTime.day().month(.wide).year().hour().minute().locale(Locale(identifier: "fr_FR")))
        var md = """
        ---
        type: réunion
        date: \(ISO8601DateFormatter().string(from: started))
        durée: \(DayStats.format(duration))
        app: \(app ?? "—")
        modèle: \(model.title)
        ---

        # \(title)

        \(date) · \(DayStats.format(duration))\(app.map { " · \($0)" } ?? "")\(hasSystem ? "" : " · micro seulement")

        """
        if let summary { md += "\n## Résumé\n\n\(summary)\n" }
        if let audioURL { md += "\n🎧 [Écouter l'enregistrement](Audio/\(audioURL.lastPathComponent.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? ""))\n" }
        md += "\n## Transcription\n\n\(transcript)\n"
        let url = Self.notesFolder.appendingPathComponent(base + ".md")
        try md.write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    static let summaryInstructions = """
        Tu rédiges des comptes rendus de réunion en français, clairs et concis, en Markdown.
        La transcription distingue « Moi » (la personne qui enregistre) et « Participants » (les autres).
        N'invente rien : ni nom, ni montant, ni date. Utilise seulement les noms cités dans la transcription,
        sinon « Moi » ou « Participants ».
        """.inAppLanguage
    static let summaryRequest = """
        À partir de ce contenu de réunion, écris en Markdown, sans titre de premier niveau ni ligne « --- » :
        1. un court paragraphe de synthèse ;
        2. « ### Décisions » : ce qui a été décidé, en puces ;
        3. « ### Actions » : chaque tâche à faire, en puces, sous la forme « **personne** : tâche (échéance si elle est dite) ».
        Une phrase comme « Marie envoie le devis vendredi » est une action. Si une partie est vide, écris « Aucune ».
        """

    /// Résumé, décisions et actions avec le modèle d'Apple Intelligence (sur l'appareil), s'il est disponible.
    static func summarize(_ transcript: String) async -> String? {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *) {
            guard case .available = SystemLanguageModel.default.availability else { return nil }
            let instructions = summaryInstructions
            // Les longues réunions sont résumées par morceaux, puis ensemble.
            let chunks = stride(from: 0, to: transcript.count, by: 7000).prefix(12).map { start -> String in
                let s = transcript.index(transcript.startIndex, offsetBy: start)
                let e = transcript.index(s, offsetBy: min(7000, transcript.distance(from: s, to: transcript.endIndex)))
                return String(transcript[s..<e])
            }
            do {
                var partials: [String] = []
                if chunks.count > 1 {
                    for chunk in chunks {
                        let session = LanguageModelSession(instructions: instructions)
                        let r = try await session.respond(to: "Note les points importants de cet extrait de réunion en 5 puces maximum :\n\n\(chunk)")
                        partials.append(r.content)
                    }
                }
                let material = chunks.count > 1 ? partials.joined(separator: "\n") : transcript
                let session = LanguageModelSession(instructions: instructions)
                let r = try await session.respond(to: summaryRequest + """

                    \(material)
                    """)
                return r.content.trimmingCharacters(in: .whitespacesAndNewlines)
            } catch {
                return nil
            }
        }
        #endif
        return nil
    }

    // MARK: Audio

    /// Vrai si le fichier contient autre chose que du silence.
    private static func hasSound(_ url: URL) -> Bool {
        guard let file = try? AVAudioFile(forReading: url), file.length > 16000,
              let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 16000 * 30) else { return false }
        while (try? file.read(into: buffer)) != nil, buffer.frameLength > 0 {
            if let data = buffer.floatChannelData?[0] {
                for i in 0..<Int(buffer.frameLength) where abs(data[i]) > 0.01 { return true }
            }
        }
        return false
    }

    /// Mélange les pistes (16 kHz mono) en un seul fichier AAC léger.
    private static func mix(_ inputs: [URL], to dest: URL) throws {
        let files = try inputs.map { try AVAudioFile(forReading: $0) }
        let format = AudioSink.format
        let out = try AVAudioFile(forWriting: dest, settings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 16000, AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 32000,
        ], commonFormat: .pcmFormatFloat32, interleaved: false)
        let chunk: AVAudioFrameCount = 16000 * 10
        let buffers = files.compactMap { _ in AVAudioPCMBuffer(pcmFormat: format, frameCapacity: chunk) }
        guard let mixed = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: chunk) else { return }
        while true {
            var length: AVAudioFrameCount = 0
            for (file, buffer) in zip(files, buffers) {
                buffer.frameLength = 0
                try? file.read(into: buffer, frameCount: chunk)
                length = max(length, buffer.frameLength)
            }
            guard length > 0, let m = mixed.floatChannelData?[0] else { break }
            mixed.frameLength = length
            for i in 0..<Int(length) { m[i] = 0 }
            for buffer in buffers {
                guard let d = buffer.floatChannelData?[0] else { continue }
                for i in 0..<Int(buffer.frameLength) { m[i] += d[i] }
            }
            for i in 0..<Int(length) { m[i] = max(-1, min(1, m[i])) }
            try out.write(from: mixed)
        }
    }

    // MARK: Fichiers

    private static func fileName(for date: Date, title: String) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "fr_FR")
        f.dateFormat = "yyyy-MM-dd HH'h'mm"
        let safe = title.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
        return "\(f.string(from: date)) \(safe)".precomposedStringWithCanonicalMapping
    }

    private static func clock(_ seconds: Double) -> String {
        let s = Int(seconds)
        return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60) : String(format: "%02d:%02d", s / 60, s % 60)
    }

    func reloadNotes() {
        let files = (try? FileManager.default.contentsOfDirectory(at: Self.notesFolder, includingPropertiesForKeys: nil)) ?? []
        notes = files.filter { $0.pathExtension == "md" }.sorted { $0.lastPathComponent > $1.lastPathComponent }
    }

    static func revealFolder() {
        try? FileManager.default.createDirectory(at: notesFolder, withIntermediateDirectories: true)
        NSWorkspace.shared.open(notesFolder)
    }

    private func changed() { NotificationCenter.default.post(name: .dictationChanged, object: nil) }

    // MARK: Détection des réunions

    private static let meetingApps: [(prefix: String, name: String)] = [
        ("us.zoom.xos", "Zoom"), ("com.microsoft.teams", "Teams"), ("Cisco-Systems.Spark", "Webex"),
        ("com.cisco.webexmeetingsapp", "Webex"), ("com.apple.FaceTime", "FaceTime"),
        ("com.tinyspeck.slackmacgap", "Slack"), ("com.hnc.Discord", "Discord"), ("net.whatsapp.WhatsApp", "WhatsApp"),
        ("ru.keepcoder.Telegram", "Telegram"), ("com.skype.skype", "Skype"),
    ]
    private static let meetingSites: [(domain: String, name: String)] = [
        ("meet.google.com", "Google Meet"), ("teams.microsoft.com", "Teams"), ("teams.live.com", "Teams"),
        ("zoom.us", "Zoom"), ("whereby.com", "Whereby"), ("meet.jit.si", "Jitsi"), ("app.gather.town", "Gather"),
    ]

    /// App ou site de visio utilisé en ce moment.
    static func detectMeetingApp() -> (name: String, bundleID: String?)? {
        if let segment = ActivityTracker.shared.segments.last, Date().timeIntervalSince(segment.end) < 30,
           let domain = segment.domain,
           let site = meetingSites.first(where: { domain == $0.domain || domain.hasSuffix("." + $0.domain) }) {
            return (site.name, nil)
        }
        let running = NSWorkspace.shared.runningApplications
        let front = NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? ""
        if let app = meetingApps.first(where: { front.hasPrefix($0.prefix) }) { return (app.name, front) }
        for app in meetingApps {
            if let r = running.first(where: { ($0.bundleIdentifier ?? "").hasPrefix(app.prefix) }) {
                return (app.name, r.bundleIdentifier)
            }
        }
        return nil
    }

    /// Le micro est-il utilisé par une app (visio en cours) ?
    static func microphoneInUse() -> Bool {
        var device = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultInputDevice,
                                                 mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device) == noErr
        else { return false }
        var running: UInt32 = 0
        size = UInt32(MemoryLayout<UInt32>.size)
        address.mSelector = kAudioDevicePropertyDeviceIsRunningSomewhere
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, &running) == noErr else { return false }
        return running != 0
    }

    /// Propose d'enregistrer quand une visio utilise le micro.
    func startDetection() {
        detectTimer?.invalidate()
        detectTimer = Timer.scheduledTimer(withTimeInterval: 8, repeats: true) { [weak self] _ in self?.checkForMeeting() }
    }

    private func checkForMeeting() {
        guard Settings.shared.detectMeetings, !isRecording, status == nil, !DictationController.shared.isActive else { return }
        let micBusy = Self.microphoneInUse()
        if !micBusy { promptedForCall = false; return }
        guard !promptedForCall, let meeting = Self.detectMeetingApp() else { return }
        promptedForCall = true
        Toast.show(icon: "person.2.wave.2", title: String(localized: "Appel détecté · \(meeting.name)"),
                   message: String(localized: "Enregistrer et transcrire cette réunion ? Tout reste sur ce Mac."),
                   primary: (String(localized: "Enregistrer la réunion", defaultValue: "Enregistrer"), { [weak self] in self?.start() }),
                   secondary: (String(localized: "Ignorer"), {}), autoHide: 20)
    }
}

/// Les actions d'un compte rendu deviennent des tâches dans un post-it.
enum MeetingActions {
    /// Puces de la partie « Actions » du résumé (sans « Aucune »).
    static func extract(from summary: String) -> [String] {
        var inActions = false
        var actions: [String] = []
        for raw in summary.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("#") || (line.hasPrefix("**") && line.hasSuffix("**") && !line.contains(":")) {
                inActions = line.lowercased().contains("action")
                continue
            }
            guard inActions, let first = line.first, "-*•".contains(first) else { continue }
            var item = String(line.dropFirst()).trimmingCharacters(in: .whitespaces)
            if item.hasPrefix("[ ] ") || item.lowercased().hasPrefix("[x] ") { item = String(item.dropFirst(4)) }
            let bare = item.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: " .*"))
            guard !item.isEmpty, bare != "aucune", bare != "aucun", bare != "none" else { continue }
            actions.append(item)
        }
        return actions
    }

    /// Dans la liste de tâches, sur le projet que le titre de la réunion cite.
    static func addToTasks(_ actions: [String], title: String) {
        TodoStore.shared.refresh()
        let tag = ProjectLinks.project(citedBy: title)?.tag
        TodoStore.shared.add(lines: actions.map { $0.replacingOccurrences(of: "**", with: "") }, tag: tag)
    }

    static func postIt(title: String, actions: [String]) -> String {
        "# Actions · \(title)\n\n" + actions.map { "- [ ] " + $0 }.joined(separator: "\n") + "\n"
    }
}
