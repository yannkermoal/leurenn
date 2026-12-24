import AVFoundation
import Observation

/// Une conversation à voix haute : l'iPhone écoute, l'IA répond, l'iPhone lit la réponse, puis il écoute de nouveau.
/// La voix est transcrite et lue par l'iPhone lui-même ; seul le texte part chez Anthropic, comme dans une discussion écrite.
@MainActor
@Observable
final class VoiceTalk {
    enum State { case off, listening, thinking, speaking, paused }

    static let shared = VoiceTalk()

    private(set) var state = State.off
    /// Ce que dit la personne, puis ce que répond l'IA.
    private(set) var heard = ""
    private(set) var said = ""
    private(set) var problem: String?
    private(set) var talk: UUID?

    private let microphone = Microphone(), speaker = Speaker()
    private var options = ChatOptions()
    private var project: UUID?
    private var passes = false
    @ObservationIgnored private var opening: Task<Void, Never>?
    @ObservationIgnored private var silence: Task<Void, Never>?
    @ObservationIgnored private var following: Task<Void, Never>?

    var isOn: Bool { state != .off }

    /// `talk` : la discussion à continuer ; nil : une nouvelle.
    func start(in talk: UUID?, options: ChatOptions, project: UUID?, passes: Bool) {
        guard state == .off else { return }
        (self.talk, self.options, self.project, self.passes) = (talk, options, project, passes)
        said = ""
        listen()
    }

    func stop() {
        guard state != .off else { return }
        hush()
        if state == .thinking || state == .speaking, let talk { Talks.shared.stop(talk) }
        state = .off
    }

    /// Un appui sur l'orbe : couper la parole à l'IA, faire une pause, ou reprendre.
    func tap() {
        switch state {
        case .off: break
        case .listening where !heard.isEmpty: ask()
        case .listening:
            hush()
            state = .paused
        case .thinking, .speaking:
            hush()
            if let talk { Talks.shared.stop(talk) }
            listen()
        case .paused: listen()
        }
    }

    private func hush() {
        for task in [opening, silence, following] { task?.cancel() }
        // La voix d'abord : le micro rend ensuite le son aux autres apps, ce qu'iOS refuse tant qu'on parle.
        speaker.stop()
        microphone.stop()
    }

    private func listen() {
        problem = nil
        heard = ""
        state = .listening
        var settled = ""
        opening = Task {
            do {
                try await microphone.start(onDownload: {}) { text in
                    guard self.state == .listening else { return }
                    let words = text.text.trimmingCharacters(in: .whitespacesAndNewlines)
                    let now = settled + words
                    if text.isFinal, !words.isEmpty { settled = now + " " }
                    guard now.trimmingCharacters(in: .whitespaces) != self.heard else { return }
                    self.heard = now.trimmingCharacters(in: .whitespaces)
                    self.wait()
                } onEnd: { why in self.fail(why) }
            } catch { if !(error is CancellationError), !Task.isCancelled { fail(error.localizedDescription) } }
        }
    }

    /// La personne se tait : sa question est finie.
    private func wait() {
        silence?.cancel()
        guard !heard.isEmpty else { return }
        silence = Task {
            try? await Task.sleep(for: .seconds(1.4))
            if !Task.isCancelled { ask() }
        }
    }

    private func ask() {
        guard state == .listening, !heard.isEmpty else { return }
        silence?.cancel()
        opening?.cancel()
        microphone.stop()
        said = ""
        state = .thinking
        guard let id = Talks.shared.send(heard, options: options, in: talk, project: project, passes: passes, spoken: true) else { return fail(nil) }
        talk = id
        following = Task { await follow(id) }
    }

    /// Dit la réponse phrase par phrase, pendant qu'elle s'écrit.
    private func follow(_ id: UUID) async {
        var place = 0
        while !Task.isCancelled {
            let draft = Talks.shared.live[id], last = Talks.shared.talk(id)?.messages.last
            if draft == nil, last?.role != .assistant { return fail(Talks.shared.failures[id]) }
            let text = AnswerBlocks.spoken(draft?.marked ?? last?.text ?? ""), next = Phrases.ready(text, after: place, isDone: draft == nil)
            said = text
            place = next.said
            for phrase in next.phrases {
                state = .speaking
                speaker.say(phrase)
            }
            if draft == nil { break }
            try? await Task.sleep(for: .milliseconds(120))
        }
        while speaker.isSpeaking, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(80)) }
        if !Task.isCancelled { listen() }
    }

    private func fail(_ why: String?) {
        guard state != .off else { return }
        hush()
        problem = why ?? String(localized: "La conversation s'est interrompue.")
        state = .paused
    }
}

/// Dit des phrases à la suite, avec la meilleure voix installée.
@MainActor
private final class Speaker: NSObject, AVSpeechSynthesizerDelegate {
    private let synthesizer = AVSpeechSynthesizer()
    private var waiting = 0
    private var voice: (language: String, voice: AVSpeechSynthesisVoice?)?

    var isSpeaking: Bool { waiting > 0 }

    override init() {
        super.init()
        synthesizer.delegate = self
    }

    func say(_ text: String) {
        if waiting == 0 {
            let session = AVAudioSession.sharedInstance()
            try? session.setCategory(.playback, mode: .voicePrompt, options: .duckOthers)
            try? session.setActive(true)
        }
        waiting += 1
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = best(for: text)
        synthesizer.speak(utterance)
    }

    func stop() {
        waiting = 0
        synthesizer.stopSpeaking(at: .immediate)
    }

    /// La voix réglée sur l'iPhone, ou une plus naturelle de la même langue si elle est installée.
    private func best(for text: String) -> AVSpeechSynthesisVoice? {
        let usual = Reader.otherVoice(for: text) ?? AVSpeechSynthesisVoice(language: AVSpeechSynthesisVoice.currentLanguageCode())
        guard let usual else { return nil }
        if let voice, voice.language == usual.language { return voice.voice }
        let better = AVSpeechSynthesisVoice.speechVoices()
            .filter { $0.language == usual.language && !$0.voiceTraits.contains(.isNoveltyVoice) && !$0.voiceTraits.contains(.isPersonalVoice) }
            .max { $0.quality.rawValue < $1.quality.rawValue }
        let chosen = better.map { $0.quality.rawValue > usual.quality.rawValue ? $0 : usual } ?? usual
        voice = (usual.language, chosen)
        return chosen
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor in waiting = max(0, waiting - 1) }
    }
}
