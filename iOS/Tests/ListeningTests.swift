import Foundation
import Testing
@testable import TouchPresent

struct SpotterTests {
    /// Une transcription qui se répète et se corrige : chaque question une seule fois.
    @Test func eachQuestionIsHeardOnce() {
        var spotter = QuestionSpotter()
        var found: [String] = []
        for text in ["Bonjour", "Bonjour à tous. Combien coûte", "Bonjour à tous. Combien coûte l'abonnement ?",
                     "Bonjour à tous. Combien coûte l'abonnement ? Parce que nous", "Bonjour à tous. Combien coûte l'abonnement ? Parce que nous sommes cinq."] {
            found += spotter.hear(text, final: false)
        }
        found += spotter.hear("Bonjour à tous. Combien coûte l'abonnement ? Parce que nous sommes cinq.", final: true)
        #expect(found.count == 1 && found.first?.hasPrefix("Combien coûte l'abonnement") == true)
        #expect(spotter.context.contains("nous sommes cinq"))
    }

    @Test(arguments: ["Vous livrez quand", "Est-ce que ça marche sans Wi-Fi.", "How much does the plan cost?", "Et la livraison, combien de temps ça prend"])
    func spokenQuestionsAreHeard(_ text: String) { #expect(HeardQuestions.isQuestion(text)) }

    @Test(arguments: ["Pourquoi ?", "On va commencer.", "Je vous présente notre offre.", "N'est-ce pas ?"])
    func otherSentencesAreNot(_ text: String) { #expect(!HeardQuestions.isQuestion(text)) }
}

@MainActor
struct ListeningTests {
    @Test func withoutTheMacAQuestionStaysOnScreen() {
        let listening = Listening { nil }
        listening.automatic = false
        defer { listening.automatic = true }
        listening.hear("Quel est le prix de l'abonnement ?", final: true)
        #expect(listening.suggestions.map(\.state) == [.heard] && listening.latest != nil)
        listening.dismiss(listening.suggestions[0].id)
        #expect(listening.suggestions.isEmpty)
    }
}

struct RehearsalTests {
    private let pieces = [TranscriptPiece(start: 0, end: 5, text: "Bonjour à tous, euh, merci d'être venus."),
                          TranscriptPiece(start: 12, end: 18, text: "Voici donc notre idée, du coup très simple.")]

    @Test func theReportCountsTimeWordsAndSilences() {
        let stats = RehearsalStats.compute(pieces: pieces, duration: 20, marks: [(0, 0), (10, 1)], slideTitles: ["Accueil", "Idée"])
        #expect(stats.slides.map(\.title) == ["Accueil", "Idée"] && stats.slides.map(\.seconds) == [10, 10])
        #expect(stats.fillerTotal >= 1 && stats.pauses == 1 && stats.words > 10)
        let text = stats.markdown(Date(timeIntervalSince1970: 1_700_000_000), locale: Locale(identifier: "fr_FR"))
        #expect(text.contains("2. Idée : 0:10") && text.contains("Voici donc notre idée"))
    }

    @Test func nothingSaidBreaksNothing() {
        let stats = RehearsalStats.compute(pieces: [], duration: 0, marks: [], slideTitles: [])
        #expect(stats.words == 0 && !stats.markdown(.now).isEmpty)
    }
}
