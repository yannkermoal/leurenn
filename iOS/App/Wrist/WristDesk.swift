import Foundation

/// Répond à la montre : son micro nourrit le mode écoute de l'iPhone, qui transcrit, repère les questions et prépare les
/// réponses. Chaque morceau de son reçu lui renvoie des nouvelles.
@MainActor
final class WristDesk {
    private let listening: Listening
    private let ear: WristEar
    private var session: UUID?
    private var last = -1
    private var problem: String?

    init(listening: Listening, ear: WristEar) {
        self.listening = listening
        self.ear = ear
    }

    func answer(_ call: WristCall) -> WristNews {
        switch call {
        case .start(let id, let cookie):
            problem = nil
            session = id
            last = -1
            // L'iPhone ou le Mac écoute déjà : la montre suit, sans second micro.
            if !listening.isOn {
                ear.prepare(cookie)
                listening.start(.watch, from: ear)
            } else if listening.place == .watch { ear.prepare(cookie) }
        case .sound(let id, let number, let packets):
            // iOS a pu fermer l'app entre deux morceaux : la montre rouvrira l'écoute en voyant qu'elle est arrêtée.
            guard id == session, listening.place == .watch, number > last else { break }
            last = number
            ear.hear(packets)
        case .stop:
            session = nil
            if listening.place == .watch { listening.stop() }
        case .answerNow: listening.answerNow()
        case .ask(let question): listening.propose(question)
        case .news: break
        }
        return news
    }

    private var news: WristNews {
        var news = WristNews()
        news.ear = switch listening.state {
        case .off: .off
        case .starting: listening.place == .watch ? .starting : .elsewhere
        case .on: listening.place == .watch ? .watch : .elsewhere
        }
        news.words = String(listening.words.suffix(80))
        news.answers = listening.suggestions.filter { $0.state != .dismissed }.suffix(6).map(Self.answer)
        news.problem = listening.problem
        return news
    }

    private static func answer(_ suggestion: Suggestion) -> WristNews.Answer {
        let state: WristNews.Answer.State = switch suggestion.state {
        case .heard: .heard
        case .searching, .writing: .working
        case .done: .done
        case .failed, .dismissed: .failed
        }
        // Sans IA, le passage le plus proche tient lieu de réponse.
        let text = suggestion.answer.isEmpty ? suggestion.sources.first.map { MarkdownText.plain($0.text) } ?? "" : suggestion.answer
        return WristNews.Answer(id: suggestion.id, question: suggestion.question, answer: state == .done ? String(text.prefix(600)) : "",
                                note: suggestion.message ?? suggestion.sources.first?.place, state: state)
    }
}
