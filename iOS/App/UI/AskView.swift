import SwiftUI

/// Questions aux bibliothèques du Mac.
struct AskView: View {
    @Environment(Stage.self) private var stage
    @Environment(Vault.self) private var vault
    @Environment(PhoneAI.self) private var ai
    @State private var path = NavigationPath()
    @State private var draft = ""
    @State private var library: VaultLibrary?
    @State private var showsScanner = false

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    ForEach(vault.threads) { question in
                        QuestionRow(question: question) { path.append(question.id) }
                    }
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 12)
                if vault.questions.isEmpty { empty }
                if stage.pairing != nil, stage.mac?.linked == false, !PhoneDesk.shared.leads {
                    Text("Pour poser vos questions sans ouvrir la télécommande, activez « Rester relié à mon iPhone » sous le QR code du Mac.")
                        .font(.footnote).foregroundStyle(Nacre.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 24).padding(.vertical, 12)
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .background(Nacre.ink)
            .navigationTitle("Demander")
            .navigationDestination(for: UUID.self) { AnswerView(id: $0) }
            .navigationDestination(for: VaultFile.self) { DocumentView(file: $0) }
            .safeAreaInset(edge: .bottom, spacing: 0) { if stage.pairing != nil || ai.hasKey { composer } }
        }
        .fullScreenCover(isPresented: $showsScanner) { PairView() }
        .task(id: stage.link) {
            if stage.link == .live { await vault.loadLibraries() }
            // Une bibliothèque retirée sur le Mac n'est plus proposée.
            if let library, !vault.libraries.contains(library) { self.library = nil }
        }
    }

    private var empty: some View {
        ContentUnavailableView {
            Label("Demandez à vos documents", systemImage: "sparkle.magnifyingglass")
        } description: {
            Text(PhoneDesk.shared.leads ? "L'iPhone cherche dans sa copie de vos bibliothèques et Claude répond, avec ses sources. Le Mac peut être éteint."
                 : "Votre Mac cherche dans vos bibliothèques et répond avec ses sources. Loin de lui, la question attend et part à votre retour.")
        } actions: {
            if stage.pairing == nil { Button("Relier votre Mac") { showsScanner = true }.buttonStyle(.glass) }
        }
        .padding(.top, 40)
    }

    private var composer: some View {
        VStack(alignment: .leading, spacing: 6) {
            if vault.libraries.count > 1 {
                Menu {
                    Picker("Bibliothèque", selection: $library) {
                        Text("Toutes les bibliothèques").tag(VaultLibrary?.none)
                        ForEach(vault.libraries) { Text($0.name).tag(Optional($0)) }
                    }
                } label: {
                    HStack(spacing: 5) {
                        Text(library?.name ?? String(localized: "Toutes les bibliothèques")).lineLimit(1)
                        Image(systemName: "chevron.up.chevron.down").imageScale(.small)
                    }
                    .font(.footnote.weight(.medium)).foregroundStyle(Nacre.secondary)
                    .frame(minHeight: 28).contentShape(.rect)
                }
            }
            QuestionField(prompt: "Votre question", draft: $draft, send: send)
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
        .glassEffect(.regular, in: .rect(cornerRadius: 26, style: .continuous))
        .padding(.horizontal, 16).padding(.bottom, 10)
    }

    private func send() {
        guard let id = vault.ask(draft, in: library) else { return }
        draft = ""
        path.append(id)
    }
}

/// Le champ d'une question, et son bouton d'envoi.
private struct QuestionField: View {
    let prompt: LocalizedStringKey
    @Binding var draft: String
    let send: () -> Void
    @FocusState private var isWriting: Bool

    private var isEmpty: Bool { draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        HStack(alignment: .bottom, spacing: 10) {
            TextField(prompt, text: $draft, axis: .vertical)
                .lineLimit(1...5)
                .focused($isWriting)
                .frame(minHeight: 34)
            Button {
                isWriting = false
                send()
            } label: {
                Image(systemName: "arrow.up").font(.body.weight(.bold)).foregroundStyle(.black)
                    .frame(width: 34, height: 34).background(.white.opacity(isEmpty ? 0.25 : 1), in: .circle)
            }
            .buttonStyle(.plain)
            .disabled(isEmpty)
            .accessibilityLabel("Envoyer")
        }
    }
}

private struct QuestionRow: View {
    @Environment(Vault.self) private var vault
    /// La première de la conversation.
    let question: VaultQuestion
    let open: () -> Void

    var body: some View {
        let turns = vault.thread(question.id), last = turns.last ?? question
        Button(action: open) {
            VStack(alignment: .leading, spacing: 4) {
                Text(question.text).font(.body.weight(.semibold)).lineLimit(2)
                Text(detail(last)).font(.subheadline).foregroundStyle(Nacre.secondary).lineLimit(2)
                if turns.count > 1 {
                    Label("\(turns.count) questions", systemImage: "bubble.left.and.bubble.right").font(.caption).foregroundStyle(Nacre.secondary).padding(.top, 2)
                }
            }
            .multilineTextAlignment(.leading)
            .padding(16)
            .frame(maxWidth: .infinity, minHeight: 72, alignment: .leading)
            .card(active: !last.isOver && last.answer != nil && vault.isWorking, radius: 20)
            .contentShape(.rect(cornerRadius: 20))
        }
        .buttonStyle(.plain)
        .contextMenu { Button("Supprimer", systemImage: "trash", role: .destructive) { vault.delete(question.id) } }
    }

    private func detail(_ question: VaultQuestion) -> String {
        if question.isOver, let spoken = question.answer?.spoken, !spoken.isEmpty { return spoken }
        return question.status(isWorking: vault.isWorking)
    }
}

@MainActor extension VaultQuestion {
    /// Où en est la question, en une phrase.
    func status(isWorking: Bool) -> String {
        guard let answer else {
            return isWorking ? (PhoneDesk.shared.leads ? String(localized: "Recherche dans vos bibliothèques…") : String(localized: "Envoi au Mac…")) : String(localized: "En attente : elle partira quand votre Mac répondra.")
        }
        switch answer.state {
        case .searching, .writing:
            guard isWorking else { return String(localized: "Interrompue : elle reprendra quand votre Mac répondra.") }
            return answer.state == .searching ? String(localized: "Recherche dans vos bibliothèques…") : String(localized: "Rédaction de la réponse…")
        case .failed: return answer.message ?? String(localized: "La réponse n'a pas pu être rédigée.")
        case .done:
            if answer.sources.isEmpty, let message = answer.message { return message }
            if answer.sources.isEmpty { return String(localized: "Rien dans vos bibliothèques sur ce sujet.") }
            return String(localized: "Les passages les plus proches. Pour une réponse rédigée, activez l'IA dans les réglages du Mac.")
        }
    }
}

/// Une conversation : chaque question, sa réponse et les passages qui l'appuient.
struct AnswerView: View {
    @Environment(Vault.self) private var vault
    @Environment(Notebook.self) private var notebook
    @Environment(\.dismiss) private var dismiss
    @State private var reader = Reader()
    @State private var draft = ""
    @State private var isKept = false
    /// La question qui a ouvert la conversation.
    let id: UUID

    private var turns: [VaultQuestion] { vault.thread(id) }

    var body: some View {
        ScrollViewReader { scroll in
            ScrollView {
                VStack(alignment: .leading, spacing: 36) {
                    ForEach(turns) { TurnView(question: $0, scroll: scroll).id($0.id) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(20)
            }
            .scrollDismissesKeyboard(.interactively)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if vault.canFollow(id) {
                    QuestionField(prompt: "Question de suivi", draft: $draft) { if let next = vault.ask(draft, thread: id) { follow(next, scroll) } }
                        .padding(.horizontal, 16).padding(.vertical, 10)
                        .glassEffect(.regular, in: .rect(cornerRadius: 26, style: .continuous))
                        .padding(.horizontal, 16).padding(.bottom, 10)
                }
            }
        }
        .background(Nacre.ink)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItemGroup(placement: .topBarTrailing) { actions } }
        .onDisappear { reader.stop() }
    }

    private func follow(_ next: UUID, _ scroll: ScrollViewProxy) {
        draft = ""
        isKept = false
        reader.stop()
        Task {
            try? await Task.sleep(for: .milliseconds(80))
            withAnimation(.easeOut(duration: 0.3)) { scroll.scrollTo(next, anchor: .top) }
        }
    }

    @ViewBuilder private var actions: some View {
        if let last = turns.last {
            if let spoken = last.answer?.spoken, last.isOver, !spoken.isEmpty {
                Button(reader.isSpeaking ? "Arrêter la lecture" : "Écouter", systemImage: reader.isSpeaking ? "stop.fill" : "speaker.wave.2") {
                    reader.toggle(spoken)
                }
            }
            Menu("Autres actions", systemImage: "ellipsis") {
                if !kept.isEmpty {
                    Button(isKept ? "Dans le carnet" : "Garder en post-it", systemImage: isKept ? "checkmark" : "note.text.badge.plus") {
                        _ = notebook.add(text: kept)
                        isKept = true
                    }
                    .disabled(isKept)
                    ShareLink(item: kept)
                }
                Button("Supprimer", systemImage: "trash", role: .destructive) {
                    dismiss()
                    vault.delete(id)
                }
            }
        }
    }

    /// Les réponses de la conversation et leurs sources, à garder.
    private var kept: String {
        turns.compactMap { turn in turn.answer.flatMap { $0.isOver && !$0.text.isEmpty ? $0.note(question: turn.text) : nil } }.joined(separator: "\n\n")
    }
}

/// Une question et sa réponse.
private struct TurnView: View {
    @Environment(Vault.self) private var vault
    @State private var opened: Set<Int> = []
    let question: VaultQuestion
    let scroll: ScrollViewProxy

    private struct Passage: Hashable {
        var question: UUID
        var number: Int
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            VStack(alignment: .leading, spacing: 6) {
                Text(question.text).font(question.thread == nil ? .title2.weight(.bold) : .title3.weight(.semibold)).textSelection(.enabled)
                Text(origin).font(.footnote).foregroundStyle(Nacre.secondary)
            }
            answer
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        // Un appui sur un numéro ouvre son passage.
        .environment(\.openURL, OpenURLAction { url in
            guard url.scheme == "tpsource", let number = url.host().flatMap({ Int($0) }) else { return .systemAction }
            withAnimation(.easeOut(duration: 0.25)) {
                opened.insert(number)
                scroll.scrollTo(Passage(question: question.id, number: number), anchor: .top)
            }
            return .handled
        })
    }

    private var origin: String {
        [question.library?.name, question.date.formatted(.relative(presentation: .named)), question.answer?.author]
            .compactMap(\.self).joined(separator: " · ")
    }

    @ViewBuilder private var answer: some View {
        let answer = question.answer, text = answer?.text ?? ""
        if text.isEmpty || !question.isOver {
            HStack(spacing: 10) {
                if !question.isOver, vault.isWorking { ProgressView().controlSize(.small) }
                Text(question.status(isWorking: vault.isWorking)).font(.subheadline)
                    .foregroundStyle(answer?.state == .failed ? Nacre.amber : Nacre.secondary)
            }
        }
        ForEach(Array(ClaudeRender.blocks(text: text).enumerated()), id: \.offset) { _, block in
            switch block {
            case .prose(let prose):
                Text(prose).lineSpacing(3).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            case .code(let code):
                ScrollView(.horizontal, showsIndicators: false) {
                    Text(code).font(.footnote.monospaced()).textSelection(.enabled).padding(14)
                }
                .card(radius: 16)
            }
        }
        if let answer, !text.isEmpty, let message = answer.message {
            Text(message).font(.footnote).foregroundStyle(Nacre.amber)
        }
        if answer?.state == .failed {
            Button("Réessayer") { vault.retry(question.id) }.buttonStyle(.glass)
        }
        if let sources = answer?.sources, !sources.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Text(answer?.cited == true ? "Sources" : "Passages proches").font(.headline).accessibilityAddTraits(.isHeader)
                ForEach(sources) { source in
                    SourceCard(source: source, isOpen: opened.contains(source.id)) {
                        withAnimation(.easeOut(duration: 0.2)) { opened.formSymmetricDifference([source.id]) }
                    }
                    .id(Passage(question: question.id, number: source.id))
                }
            }
        }
    }
}

/// Un passage : sa place, puis son texte quand on l'ouvre.
private struct SourceCard: View {
    let source: VaultAnswer.Source
    let isOpen: Bool
    let toggle: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button(action: toggle) {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text("\(source.id)").font(.footnote.weight(.bold)).monospacedDigit().foregroundStyle(Nacre.cyan)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(source.place).font(.subheadline.weight(.semibold)).lineLimit(isOpen ? nil : 1)
                            if !source.title.isEmpty {
                                Text(source.title).font(.footnote).foregroundStyle(Nacre.secondary).lineLimit(isOpen ? nil : 1)
                            }
                        }
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.down").font(.footnote.weight(.semibold)).foregroundStyle(Nacre.secondary)
                            .rotationEffect(.degrees(isOpen ? 180 : 0))
                    }
                    if isOpen { Text(MarkdownText.plain(source.text)).font(.subheadline).foregroundStyle(.white.opacity(0.85)) }
                }
                .multilineTextAlignment(.leading)
                .padding(14)
                .frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
                .contentShape(.rect(cornerRadius: 16))
            }
            .buttonStyle(.plain)
            .accessibilityValue(isOpen ? Text("Ouvert") : Text("Fermé"))
            if isOpen, let file = source.file {
                NavigationLink(value: file) { Label("Ouvrir le document", systemImage: "arrow.up.forward.square").font(.subheadline.weight(.medium)) }
                    .buttonStyle(.glass)
                    .padding([.horizontal, .bottom], 14)
            }
        }
        .card(radius: 16)
    }
}
