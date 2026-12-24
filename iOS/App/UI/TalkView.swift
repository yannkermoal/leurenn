import QuickLook
import SwiftUI

/// Une discussion : les messages, la réponse qui s'écrit, et de quoi répondre.
struct TalkView: View {
    @Environment(Talks.self) private var talks
    @Environment(Notebook.self) private var notebook
    @Environment(\.dismiss) private var dismiss
    let id: UUID
    /// Ouvre une autre discussion.
    let open: (UUID) -> Void

    @State private var reader = Reader()
    @State private var speaking: UUID?
    @State private var renaming: ChatTalk?
    @State private var selecting: ChatMessage?
    @State private var height: CGFloat = 0
    @State private var isFar = false
    @State private var place = ScrollPosition(edge: .bottom)
    @State private var talksAloud = false
    @AppStorage(Haptics.key) private var vibrates = true

    var body: some View {
        let talk = talks.talk(id), messages = talk?.messages ?? [], last = messages.lastIndex { $0.role == .user } ?? 0
        ScrollView {
            VStack(alignment: .leading, spacing: 26) {
                ForEach(messages.prefix(last)) { row($0, isLast: false) }
                // Le dernier échange remplit l'écran : la question envoyée monte en haut, la réponse s'écrit dessous sans rien pousser.
                VStack(alignment: .leading, spacing: 26) {
                    ForEach(messages.dropFirst(last)) { row($0, isLast: $0.id == messages.last?.id) }
                    if talks.live[id] != nil { LiveAnswer(id: id) } else if messages.last?.role == .user { unanswered }
                }
                .frame(minHeight: max(0, height - 40), alignment: .top)
                .id("dernier")
            }
            .scrollTargetLayout()
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(20)
        }
        .scrollPosition($place)
        .onScrollGeometryChange(for: Bool.self) { $0.contentSize.height - $0.visibleRect.maxY > 160 } action: { isFar = $1 }
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { new in
            // La hauteur arrive après la première mise en page, et change avec le clavier : qui était à la fin y reste.
            let isFirst = height == 0
            height = new
            guard isFirst || !isFar else { return }
            Task {
                if !isFirst { try? await Task.sleep(for: .milliseconds(80)) }
                withAnimation(isFirst ? nil : .easeOut(duration: 0.2)) { goToEnd() }
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .background(Nacre.ink)
        .environment(\.talkID, id)
        .sensoryFeedback(.impact(flexibility: .soft), trigger: talks.live[id] != nil) { was, now in vibrates && was && !now }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            ChatComposer(draft: talks.draft(for: id), isAnswering: talks.live[id] != nil, send: send, talk: { reader.stop(); talksAloud = true }) { talks.stop(id) }
                // Par-dessus, jamais dans la barre : sa hauteur changerait la place des messages, donc ce bouton, sans fin.
                .overlay(alignment: .top) {
                    if isFar {
                        Button("Aller à la fin", systemImage: "arrow.down") { withAnimation { place.scrollTo(edge: .bottom) } }
                            .font(.body.weight(.semibold)).buttonStyle(IconButton(width: 44, height: 44))
                            .glassEffect(.regular.interactive(), in: .circle)
                            .offset(y: -54)
                    }
                }
        }
        .navigationTitle(talk?.shownTitle ?? "")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarVisibility(.hidden, for: .tabBar)
        .toolbar { ToolbarItem(placement: .topBarTrailing) { if let talk { menu(talk) } } }
        .renaming($renaming)
        .fullScreenCover(isPresented: $talksAloud, onDismiss: { place.scrollTo(edge: .bottom) }) { VoiceView(id: id, options: talks.draft(for: id).options) { _ in } }
        .sheet(item: $selecting) { SelectableText(text: $0.plain) }
        .onDisappear { reader.stop() }
        .onChange(of: reader.isSpeaking) { if !reader.isSpeaking { speaking = nil } }
        .onChange(of: talk == nil) { if talk == nil { dismiss() } }
    }

    /// Redemander la place déjà demandée ne ferait rien : on alterne deux façons de dire la même.
    private func goToEnd() {
        if place.edge == .bottom { place.scrollTo(id: "dernier", anchor: .bottom) } else { place.scrollTo(edge: .bottom) }
    }

    private func menu(_ talk: ChatTalk) -> some View {
        Menu("Autres actions", systemImage: "ellipsis") {
            if !talks.isPassing(id) {
                Button(talk.pinned ? "Désépingler" : "Épingler", systemImage: talk.pinned ? "pin.slash" : "pin") { talks.togglePin(id) }
                Button("Renommer", systemImage: "pencil") { renaming = talk }
                ProjectPicker(talk: talk)
            }
            Button("Copier la discussion", systemImage: "doc.on.doc") { UIPasteboard.general.string = talk.markdown }
            ShareLink(item: TalkFile(talk: talk), preview: TalkFile.preview(talk))
            Divider()
            Button("Supprimer", systemImage: "trash", role: .destructive) {
                dismiss()
                talks.delete(id)
            }
            .tint(.red)
        }
    }

    @ViewBuilder private func row(_ message: ChatMessage, isLast: Bool) -> some View {
        if message.role == .user {
            VStack(alignment: .trailing, spacing: 2) {
                UserMessage(message: message, talk: id, edit: talks.live[id] == nil ? { edit(message) } : nil)
                Versions(talk: id, message: message.id)
            }
        } else {
            VStack(alignment: .leading, spacing: 14) {
                if message.thought != nil || message.steps != nil { Pondering(thought: message.thought, seconds: message.seconds, steps: message.steps ?? []) }
                AnswerBlocks(raw: message.text)
                ForEach(message.attachments) { MadeFile(item: $0, talk: id) }
                if let note = message.note { Text(note).font(.footnote).foregroundStyle(Nacre.amber) }
                actions(message, isLast: isLast)
                if !message.sources.isEmpty { Sources(sources: message.sources) }
            }
            .modifier(SourceLinks(sources: message.sources))
        }
    }

    private func actions(_ message: ChatMessage, isLast: Bool) -> some View {
        HStack(spacing: 2) {
            Versions(talk: id, message: message.id)
            CopyButton { message.plain }
            tool(speaking == message.id ? "Arrêter la lecture" : "Écouter", speaking == message.id ? "stop.fill" : "speaker.wave.2") {
                let wasThis = speaking == message.id
                reader.stop()
                if !wasThis {
                    reader.toggle(AnswerBlocks.spoken(message.text))
                    speaking = message.id
                }
            }
            if isLast, talks.live[id] == nil {
                Menu("Refaire la réponse", systemImage: "arrow.clockwise") {
                    Button("Refaire", systemImage: "arrow.clockwise") { retry(nil) }
                    Section("Avec un autre modèle") {
                        ForEach(ClaudeWire.models) { model in Button(model.name) { retry(model.id) } }
                    }
                }
            }
            Menu("Autres actions", systemImage: "ellipsis") {
                ShareLink(item: message.plain)
                Button("Sélectionner le texte", systemImage: "selection.pin.in.out") { selecting = message }
                Button("Garder en post-it", systemImage: "note.text.badge.plus") { _ = notebook.add(text: message.plain) }
                Button("Continuer dans une nouvelle discussion", systemImage: "arrow.triangle.branch") {
                    if let copy = talks.fork(id, through: message.id) { open(copy) }
                }
                .disabled(talks.live[id] != nil)
            }
            Spacer(minLength: 4)
            if let author = message.author { Text(author).font(.caption).foregroundStyle(Nacre.secondary).lineLimit(1) }
        }
        .font(.subheadline).foregroundStyle(.white.opacity(0.75)).buttonStyle(IconButton())
        .padding(.leading, -12)
    }

    private func tool(_ title: LocalizedStringKey, _ icon: String, _ action: @escaping () -> Void) -> some View {
        Button(title, systemImage: icon, action: action)
    }

    private var unanswered: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(talks.failures[id] ?? String(localized: "Cette question n'a pas eu de réponse.")).font(.subheadline).foregroundStyle(Nacre.amber)
            Button("Réessayer") { retry(nil) }.buttonStyle(.glass)
        }
    }

    // MARK: Gestes

    private func retry(_ model: String?) {
        reader.stop()
        let draft = talks.draft(for: id)
        if let model { draft.options.engine = model }
        talks.retry(id, options: draft.options)
    }

    private func edit(_ message: ChatMessage) {
        let draft = talks.draft(for: id)
        draft.text = message.text
        draft.uploads = []
        draft.editing = message.id
    }

    private func send() {
        let draft = talks.draft(for: id)
        reader.stop()
        if let message = draft.editing { talks.resend(id, message: message, text: draft.text, options: draft.options) } else {
            guard talks.send(draft.text, uploads: draft.uploads, options: draft.options, in: id) != nil else { return }
        }
        draft.clear()
        Task {
            try? await Task.sleep(for: .milliseconds(60))
            withAnimation(.easeOut(duration: 0.3)) { place.scrollTo(id: "dernier", anchor: .top) }
        }
    }
}

/// La réponse qui arrive : elle seule se redessine.
private struct LiveAnswer: View {
    @Environment(Talks.self) private var talks
    let id: UUID

    var body: some View {
        if let draft = talks.live[id] {
            let text = draft.marked
            let isBusy = text.isEmpty || draft.stage != nil
            VStack(alignment: .leading, spacing: 14) {
                if isBusy || !draft.thought.isEmpty || !draft.steps.isEmpty {
                    Pondering(thought: draft.thought.isEmpty ? nil : draft.thought, seconds: Int(draft.pondered.rounded()), steps: draft.steps, status: isBusy ? status(draft) : nil)
                }
                if !text.isEmpty { AnswerBlocks(raw: text, streaming: true) }
            }
            .accessibilityElement(children: .contain).accessibilityLabel("Réponse en cours")
        }
    }

    private func status(_ draft: ClaudeDraft) -> String {
        switch draft.stage {
        case .searching(let query): return query.isEmpty ? String(localized: "Recherche sur le Web…") : String(localized: "Recherche sur le Web : « \(query) »")
        case .thinking: return String(localized: "Réflexion…")
        case .reading(let page): return page.isEmpty ? String(localized: "Lecture d'une page…") : String(localized: "Lecture de \(page)…")
        case .working: return draft.steps.last.map { $0.title + "…" } ?? String(localized: "Calcul…")
        case .collecting: return String(localized: "Réception des fichiers…")
        case nil:
            guard draft.author == nil, talks.talk(id)?.options.library != nil else { return String(localized: "Réflexion…") }
            return String(localized: "Recherche dans vos documents…")
        }
    }
}

/// Ce que l'IA a fait avant de répondre, replié : sa réflexion, ses recherches, les pages lues, ses calculs.
private struct Pondering: View {
    let thought: String?
    var seconds: Int?
    var steps: [ChatStep] = []
    /// Ce qui se passe en ce moment ; nil : la réponse s'écrit, ou elle est finie.
    var status: String?
    @State private var isOpen = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Button { withAnimation(.snappy(duration: 0.25)) { isOpen.toggle() } } label: {
                HStack(spacing: 10) {
                    if status != nil { ProgressView().controlSize(.small) } else { Image(systemName: "sparkle").font(.footnote.weight(.semibold)) }
                    Text(status ?? summary).lineLimit(2).multilineTextAlignment(.leading)
                    if hasMore { Image(systemName: "chevron.right").font(.caption.weight(.bold)).rotationEffect(.degrees(isOpen ? 90 : 0)) }
                }
                .font(.subheadline).foregroundStyle(Nacre.secondary).frame(minHeight: 32).contentShape(.rect)
            }
            .buttonStyle(.plain).disabled(!hasMore)
            .accessibilityHint(hasMore ? (isOpen ? "Replier" : "Voir le détail") : "")
            if isOpen, hasMore {
                VStack(alignment: .leading, spacing: 14) {
                    if let thought { Text(ChatText.inline(thought)).font(.subheadline).lineSpacing(3).foregroundStyle(.white.opacity(0.72)).textSelection(.enabled) }
                    ForEach(Array(steps.enumerated()), id: \.offset) { _, step in StepRow(step: step) }
                }
                .padding(.leading, 16)
                .overlay(alignment: .leading) { Capsule().fill(.white.opacity(0.14)).frame(width: 2) }
            }
        }
    }

    private var hasMore: Bool { thought != nil || !steps.isEmpty }

    /// « Réflexion de 8 s · 2 recherches · 1 page lue ».
    private var summary: String {
        func count(_ kind: ChatStep.Kind) -> Int { steps.filter { $0.kind == kind }.count }
        let searches = count(.search), pages = count(.page), runs = count(.code)
        var parts: [String] = []
        if thought != nil { parts.append((seconds ?? 0) > 0 ? String(localized: "Réflexion de \(seconds ?? 0) s") : String(localized: "Réflexion")) }
        if searches > 0 { parts.append(searches == 1 ? String(localized: "1 recherche") : String(localized: "\(searches) recherches")) }
        if pages > 0 { parts.append(pages == 1 ? String(localized: "1 page lue") : String(localized: "\(pages) pages lues")) }
        if runs > 0 { parts.append(runs == 1 ? String(localized: "1 calcul") : String(localized: "\(runs) calculs")) }
        return parts.joined(separator: " · ")
    }
}

private struct StepRow: View {
    let step: ChatStep

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: step.kind == .search ? "magnifyingglass" : step.kind == .page ? "globe" : "terminal").font(.footnote).foregroundStyle(Nacre.secondary).frame(width: 18)
            VStack(alignment: .leading, spacing: 5) {
                Text(step.title).font(.subheadline.weight(.medium))
                if let detail = step.detail {
                    Text(detail).font(step.kind == .code ? .caption.monospaced() : .footnote).foregroundStyle(Nacre.secondary).lineLimit(12).textSelection(.enabled)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// « ‹ 2/3 › » : passe d'une version d'un message à l'autre.
private struct Versions: View {
    @Environment(Talks.self) private var talks
    let talk: UUID
    let message: UUID

    var body: some View {
        if let (number, count) = talks.talk(talk)?.version(of: message) {
            HStack(spacing: 0) {
                Button("Version précédente", systemImage: "chevron.left") { talks.turn(talk, message, by: -1) }.disabled(number == 1).opacity(number == 1 ? 0.35 : 1)
                Text(verbatim: "\(number)/\(count)").font(.footnote.weight(.medium)).monospacedDigit().accessibilityLabel("Version \(number) sur \(count)")
                Button("Version suivante", systemImage: "chevron.right") { talks.turn(talk, message, by: 1) }.disabled(number == count).opacity(number == count ? 0.35 : 1)
            }
            .font(.footnote.weight(.semibold)).foregroundStyle(.white.opacity(0.75)).buttonStyle(IconButton(width: 34, height: 40))
            .disabled(talks.live[talk] != nil)
        }
    }
}

/// Un fichier créé par Claude : un appui l'ouvre, puis on le partage ou on l'enregistre.
private struct MadeFile: View {
    @Environment(Talks.self) private var talks
    let item: ChatAttachment
    let talk: UUID
    @State private var shown: URL?
    @State private var file: URL?

    var body: some View {
        HStack(spacing: 14) {
            Button { shown = file } label: {
                HStack(spacing: 14) {
                    Image(systemName: icon).font(.title3).foregroundStyle(Nacre.cyan)
                        .frame(width: 46, height: 46).background(.white.opacity(0.06), in: .rect(cornerRadius: 13, style: .continuous))
                    VStack(alignment: .leading, spacing: 3) {
                        Text(item.name).font(.body.weight(.semibold)).lineLimit(2).truncationMode(.middle).multilineTextAlignment(.leading)
                        Text(size).font(.footnote).foregroundStyle(Nacre.secondary)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain).accessibilityLabel("Ouvrir \(item.name)")
            if let file { ShareLink(item: file).buttonStyle(IconButton(width: 44, height: 44)).foregroundStyle(.white.opacity(0.85)) }
        }
        .padding(12).card(radius: 20)
        .quickLookPreview($shown)
        .task { file = talks.export(item, in: talk) }
    }

    private var size: String {
        let bytes = (try? FileManager.default.attributesOfItem(atPath: talks.url(item, in: talk).path)[.size] as? Int) ?? 0
        return bytes.formatted(.byteCount(style: .file))
    }
    private var icon: String {
        switch item.name.split(separator: ".").last?.lowercased() {
        case "xlsx", "xls", "csv": "tablecells"
        case "pptx": "play.rectangle"
        case "png", "jpg", "jpeg", "gif", "svg", "webp": "photo"
        case "zip": "doc.zipper"
        default: "doc.text"
        }
    }
}

private struct CopyButton: View {
    let text: () -> String
    @State private var isCopied = false

    var body: some View {
        Button(isCopied ? "Copié" : "Copier", systemImage: isCopied ? "checkmark" : "doc.on.doc") {
            UIPasteboard.general.string = text()
            isCopied = true
        }
        .task(id: isCopied) {
            guard isCopied else { return }
            try? await Task.sleep(for: .seconds(2))
            isCopied = false
        }
    }
}

private struct UserMessage: View {
    @Environment(Talks.self) private var talks
    let message: ChatMessage
    let talk: UUID
    let edit: (() -> Void)?
    @State private var shown: URL?

    var body: some View {
        VStack(alignment: .trailing, spacing: 8) {
            let images = message.attachments.filter { $0.kind == .image }
            if !images.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(images) { item in
                            Button { shown = talks.url(item, in: talk) } label: {
                                Thumbnail(url: talks.url(item, in: talk), side: images.count == 1 ? 220 : 130)
                                    .frame(width: images.count == 1 ? 220 : 130, height: images.count == 1 ? 170 : 130)
                                    .clipShape(.rect(cornerRadius: 18, style: .continuous))
                            }
                            .buttonStyle(.plain).accessibilityLabel(item.name).accessibilityAddTraits(.isImage)
                        }
                    }
                }
                .defaultScrollAnchor(.trailing).scrollBounceBehavior(.basedOnSize, axes: .horizontal)
            }
            ForEach(message.attachments.filter { $0.kind == .document }) { item in
                Button { shown = talks.export(item, in: talk) } label: { DocumentChip(name: item.name, letters: item.letters) }.buttonStyle(.plain)
            }
            if !message.text.isEmpty {
                Text(message.text).lineSpacing(2)
                    .padding(.horizontal, 16).padding(.vertical, 11)
                    .background(.white.opacity(0.10), in: .rect(cornerRadius: 22, style: .continuous))
                    .contentShape(.contextMenuPreview, .rect(cornerRadius: 22, style: .continuous))
                    .contextMenu {
                        Button("Copier", systemImage: "doc.on.doc") { UIPasteboard.general.string = message.text }
                        if let edit { Button("Modifier la question", systemImage: "pencil", action: edit) }
                    }
                    .padding(.leading, 44)
            }
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
        .quickLookPreview($shown)
    }
}

struct DocumentChip: View {
    let name: String
    var letters: Int?

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "doc.text").foregroundStyle(Nacre.cyan)
            VStack(alignment: .leading, spacing: 1) {
                Text(name).font(.subheadline.weight(.medium)).lineLimit(1).truncationMode(.middle)
                if let letters { Text("\(letters) caractères").font(.caption).foregroundStyle(Nacre.secondary) }
            }
        }
        .padding(.horizontal, 14).frame(minHeight: 48).card(radius: 16).contentShape(.rect(cornerRadius: 16))
    }
}

// MARK: - Sources

/// Un appui sur un numéro du texte ouvre sa source.
private struct SourceLinks: ViewModifier {
    let sources: [ChatSource]
    @Environment(\.openURL) private var openURL
    @State private var passage: ChatSource?

    func body(content: Content) -> some View {
        content
            .environment(\.openURL, OpenURLAction { url in
                guard url.scheme == "tpsource" else { return .systemAction }
                guard let number = url.host().flatMap({ Int($0) }), sources.indices.contains(number - 1) else { return .handled }
                let source = sources[number - 1]
                if let page = source.url { openURL(page) } else { passage = source }
                return .handled
            })
            .sheet(isPresented: Binding { passage != nil } set: { if !$0 { passage = nil } }) {
                if let passage { PassageView(source: passage) }
            }
    }
}

private struct Sources: View {
    @Environment(\.openURL) private var openURL
    let sources: [ChatSource]

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(Array(sources.enumerated()), id: \.offset) { place, source in
                    Button { if let url = URL(string: "tpsource://\(place + 1)") { openURL(url) } } label: {
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text("\(place + 1)").font(.footnote.weight(.bold)).monospacedDigit().foregroundStyle(Nacre.cyan)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(source.title).font(.footnote.weight(.medium)).lineLimit(1)
                                Label(source.place, systemImage: source.url == nil ? "doc.text" : "globe").font(.caption).foregroundStyle(Nacre.secondary).lineLimit(1)
                            }
                        }
                        .padding(.horizontal, 14).frame(maxWidth: 230, minHeight: 52, alignment: .leading)
                        .card(radius: 16).contentShape(.rect(cornerRadius: 16))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Source \(place + 1) : \(source.title), \(source.place)")
                }
            }
        }
    }
}

/// Le passage d'un document cité, et le document lui-même.
private struct PassageView: View {
    @Environment(\.dismiss) private var dismiss
    let source: ChatSource

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(source.title).font(.title3.weight(.semibold))
                        Text(source.place).font(.subheadline).foregroundStyle(Nacre.secondary)
                    }
                    if let excerpt = source.excerpt { Text(MarkdownText.plain(excerpt)).lineSpacing(3).textSelection(.enabled) }
                    if let file = source.file {
                        NavigationLink(value: file) { Label("Ouvrir le document", systemImage: "arrow.up.forward.square") }.buttonStyle(.glass)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading).padding(20)
            }
            .background(Nacre.ink)
            .navigationDestination(for: VaultFile.self) { DocumentView(file: $0) }
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Fermer") { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
    }
}

/// Le texte d'une réponse, où l'on choisit les mots à copier.
private struct SelectableText: View {
    @Environment(\.dismiss) private var dismiss
    let text: String

    var body: some View {
        NavigationStack {
            Words(text: text).background(Nacre.ink)
                .navigationTitle("Sélectionner le texte").navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Fermer") { dismiss() } } }
        }
    }

    private struct Words: UIViewRepresentable {
        let text: String

        func makeUIView(context: Context) -> UITextView {
            let view = UITextView()
            view.isEditable = false
            view.backgroundColor = .clear
            view.textColor = .white
            view.font = .preferredFont(forTextStyle: .body)
            view.adjustsFontForContentSizeCategory = true
            view.textContainerInset = UIEdgeInsets(top: 16, left: 14, bottom: 24, right: 14)
            return view
        }
        func updateUIView(_ view: UITextView, context: Context) { if view.text != text { view.text = text } }
    }
}
