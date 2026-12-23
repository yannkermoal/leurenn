import AVFoundation
import Observation

/// Lit une réponse à voix haute, même en mode silencieux : c'est une demande explicite.
@MainActor
@Observable
final class Reader: NSObject, AVSpeechSynthesizerDelegate {
    private(set) var isSpeaking = false
    private let voice = AVSpeechSynthesizer()

    override init() {
        super.init()
        voice.delegate = self
    }

    func toggle(_ text: String) {
        if isSpeaking { return stop() }
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio, options: .duckOthers)
        voice.speak(AVSpeechUtterance(string: text))
        isSpeaking = true
    }

    func stop() {
        voice.stopSpeaking(at: .immediate)
        finish()
    }

    private func finish() {
        guard isSpeaking else { return }
        isSpeaking = false
        // La musique mise en sourdine reprend son volume.
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor in finish() }
    }
}
