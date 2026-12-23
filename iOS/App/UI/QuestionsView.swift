import SwiftUI

/// Les questions du public, les plus votées en tête.
struct QuestionsView: View {
    @Environment(Stage.self) private var stage
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Toggle("QR code sur les diapos", isOn: Binding { stage.mac?.audienceQR == true } set: { _ in Task { await stage.send(.qr) } })
                        .disabled(stage.mac?.slideshow != true)
                } footer: {
                    Text(stage.mac?.slideshow == true ? "Le public le scanne pour poser ses questions et voter, sans rien installer."
                         : "Lancez un diaporama Leurenn sur le Mac pour l'afficher.")
                }
                .listRowBackground(Nacre.card)
                Section {
                    ForEach(stage.questions) { question in
                        HStack(alignment: .firstTextBaseline, spacing: 14) {
                            Label("\(question.votes)", systemImage: "arrowtriangle.up.fill")
                                .labelStyle(VoteStyle())
                                .accessibilityLabel(Text("Votes : \(question.votes)"))
                            Text(question.text).foregroundStyle(question.answered ? Nacre.secondary : .white).strikethrough(question.answered)
                            Spacer(minLength: 0)
                            Button { Task { await stage.toggleAnswered(question) } } label: {
                                Image(systemName: question.answered ? "arrow.uturn.backward.circle" : "checkmark.circle").font(.title2)
                                    .frame(width: 44, height: 44).contentShape(.rect)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(question.answered ? "Remettre dans la liste" : "Répondu")
                        }
                    }
                }
                .listRowBackground(Nacre.card)
            }
            .scrollContentBackground(.hidden)
            .background(Nacre.ink)
            .animation(.default, value: stage.questions)
            .overlay {
                if stage.questions.isEmpty {
                    ContentUnavailableView("Aucune question", systemImage: "bubble.left.and.bubble.right",
                                           description: Text("Elles arrivent ici dès que le public en pose."))
                }
            }
            .navigationTitle("Questions du public")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Fermer") { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
    }
}

private struct VoteStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 4) {
            configuration.icon.font(.system(size: 9))
            configuration.title.monospacedDigit()
        }
        .font(.subheadline.weight(.bold)).foregroundStyle(Nacre.amber).frame(minWidth: 36, alignment: .leading)
    }
}
