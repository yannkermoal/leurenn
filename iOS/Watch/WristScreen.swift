import SwiftUI

/// Le poignet : écouter, et lire la réponse d'un coup d'œil.
struct WristScreen: View {
    let news: WristNews
    let isListening: Bool
    let isNear: Bool
    let problem: String?
    let toggle: () -> Void
    let answerNow: () -> Void
    let ask: (String) -> Void

    static let violet = Color(red: 0.78, green: 0.72, blue: 1)
    static let amber = Color(red: 1, green: 0.82, blue: 0.48)
    static let secondary = Color.white.opacity(0.62)
    static let spectrum = [Color(red: 0.49, green: 0.98, blue: 1), Color(red: 0.69, green: 0.55, blue: 1),
                           Color(red: 1, green: 0.54, blue: 0.85), amber, Color(red: 0.49, green: 0.98, blue: 1)]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                if let problem = problem ?? (isListening ? nil : news.problem) {
                    Text(problem).font(.footnote).foregroundStyle(Self.amber)
                } else if !isNear {
                    Text("Approchez votre iPhone : c'est lui qui comprend la parole.").font(.footnote).foregroundStyle(Self.secondary)
                }
                if let last = news.answers.last {
                    AnswerCard(answer: last, isLatest: true)
                    controls
                    ForEach(news.answers.dropLast().reversed()) { AnswerCard(answer: $0, isLatest: false) }
                } else {
                    idle
                    controls
                }
            }
            .padding(.horizontal, 4)
            .animation(.easeOut(duration: 0.25), value: news.answers)
        }
        .background(.black)
    }

    private var idle: some View {
        VStack(spacing: 6) {
            Image(systemName: "ear").font(.title3).foregroundStyle(isListening ? .white : Self.secondary)
                .frame(width: 58, height: 58)
                .overlay { Circle().strokeBorder(AngularGradient(colors: Self.spectrum, center: .center), lineWidth: 1).opacity(isListening ? 1 : 0.35) }
                .accessibilityHidden(true)
            Text(title).font(.headline).multilineTextAlignment(.center)
            if isListening, !news.words.isEmpty {
                Text("… " + news.words).font(.footnote).foregroundStyle(Self.secondary).lineLimit(2).truncationMode(.head)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 4)
    }

    private var title: LocalizedStringKey {
        guard isListening else { return "Une réponse à chaque question" }
        return switch news.ear {
        case .elsewhere: "Un autre appareil écoute"
        case .watch: "En attente d'une question"
        case .off, .starting: "Démarrage…"
        }
    }

    private var controls: some View {
        VStack(spacing: 6) {
            Button(action: toggle) {
                Label(isListening ? "Arrêter" : "Écouter", systemImage: isListening ? "stop.fill" : "ear")
                    .font(.headline).foregroundStyle(isListening ? .white : .black)
                    .frame(maxWidth: .infinity, minHeight: 40)
                    .background(isListening ? Color.white.opacity(0.16) : .white, in: .capsule)
            }
            if isListening {
                Button(action: answerNow) {
                    Text("Répondre maintenant").font(.footnote.weight(.semibold)).frame(maxWidth: .infinity, minHeight: 36)
                        .background(.white.opacity(0.16), in: .capsule)
                }
                .disabled(news.words.isEmpty)
                .opacity(news.words.isEmpty ? 0.5 : 1)
            } else {
                #if os(watchOS)
                TextFieldLink(prompt: Text("Votre question")) {
                    Label("Dicter une question", systemImage: "mic").font(.footnote.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 36).background(.white.opacity(0.16), in: .capsule)
                } onSubmit: { ask($0) }
                #endif
            }
        }
        .buttonStyle(.plain)
    }
}

private struct AnswerCard: View {
    let answer: WristNews.Answer
    let isLatest: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(answer.question.isEmpty ? String(localized: "Ce qui vient d'être dit") : answer.question)
                .font(.footnote.weight(.semibold)).foregroundStyle(WristScreen.violet).lineLimit(isLatest ? 3 : 2)
            switch answer.state {
            case .working: ProgressView().controlSize(.small).frame(maxWidth: .infinity, alignment: .leading)
            case .heard: EmptyView()
            case .done, .failed:
                if !answer.answer.isEmpty { Text(answer.answer).font(isLatest ? .body.weight(.semibold) : .footnote) }
                if let note = answer.note {
                    Text(note).font(.caption2).foregroundStyle(answer.state == .failed ? WristScreen.amber : .green).lineLimit(answer.state == .failed ? nil : 1)
                }
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(red: 0.085, green: 0.085, blue: 0.125), in: .rect(cornerRadius: 14, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(isLatest ? AnyShapeStyle(AngularGradient(colors: WristScreen.spectrum, center: .center)) : AnyShapeStyle(.white.opacity(0.1)), lineWidth: isLatest ? 1 : 0.5)
        }
    }
}
