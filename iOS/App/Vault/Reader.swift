import AVFoundation
import NaturalLanguage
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
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = Self.otherVoice(for: text)
        voice.speak(utterance)
        isSpeaking = true
    }

    /// Une réponse en anglais ne se lit pas avec une voix française. Vide : la voix réglée sur l'iPhone convient.
    static func otherVoice(for text: String, own: String? = Locale(identifier: AVSpeechSynthesisVoice.currentLanguageCode()).language.languageCode?.identifier) -> AVSpeechSynthesisVoice? {
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(text)
        guard let (language, sure) = recognizer.languageHypotheses(withMaximum: 1).first, sure > 0.8, language.rawValue != own else { return nil }
        // « en » seul donnerait l'accent australien : on demande le pays le plus courant.
        let full = Locale.Language(identifier: Locale.Language(identifier: language.rawValue).maximalIdentifier)
        let usual = [full.languageCode?.identifier, full.region?.identifier].compactMap(\.self).joined(separator: "-")
        return AVSpeechSynthesisVoice(language: usual) ?? AVSpeechSynthesisVoice(language: language.rawValue)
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
