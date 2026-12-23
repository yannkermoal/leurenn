import AppKit
import SwiftUI

struct ChatRootView: View {
    @ObservedObject var model: ChatModel

    var body: some View {
        HStack(spacing: 0) {
            if model.sidebar { ChatSidebar(model: model).frame(width: 264) }
            ZStack {
                if model.gallery { ChatGallery(model: model) } else { ChatPage(model: model).id(model.current) }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(Nacre.smokeFillColor)
        .overlay { if let picture = model.viewer { ChatViewer(model: model, picture: picture) } }
        .background { shortcuts }
        .tint(brandColor)
        .environment(\.colorScheme, .dark)
        .ignoresSafeArea()
    }

    /// Raccourcis de la fenêtre : la barre des menus de l'app n'est pas affichée.
    private var shortcuts: some View {
        ZStack {
            Button("") { model.newTalk() }.keyboardShortcut("n")
            Button("") { model.searchHistory() }.keyboardShortcut("f")
            Button("") { model.sidebar.toggle() }.keyboardShortcut("s", modifiers: [.command, .control])
            Button("") { model.move(-1) }.keyboardShortcut(.upArrow, modifiers: [.command, .option])
            Button("") { model.move(1) }.keyboardShortcut(.downArrow, modifiers: [.command, .option])
            Button("") { ChatWindowController.shared.stepAside() }.keyboardShortcut("w")
            Button("") { if !model.escape() { ChatWindowController.shared.stepAside() } }.keyboardShortcut(.cancelAction)
        }
        .opacity(0).allowsHitTesting(false).accessibilityHidden(true)
    }
}

// MARK: - Historique

private struct ChatSidebar: View {
    @ObservedObject var model: ChatModel
    @FocusState private var searching: Bool

    var body: some View {
        let sections = ChatHistory.sections(model.store.found(model.query))
        let order = sections.flatMap(\.talks).map(\.id)
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Discussions").font(Nacre.display(22)).padding(.leading, 10)
                Spacer()
                ChatTool(icon: "sidebar.left", help: String(localized: "Masquer la liste (⌃⌘S)")) { model.sidebar = false }
            }
            row("square.and.pencil", String(localized: "Nouvelle discussion"), "⌘N", on: model.current == nil && !model.gallery) { model.newTalk() }
            row("photo.on.rectangle.angled", String(localized: "Images et schémas"), nil, on: model.gallery) { model.gallery = true }
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
                TextField("Rechercher", text: $model.query).textFieldStyle(.plain).font(.system(size: 13)).focused($searching)
                    .onSubmit { if let first = order.first { model.open(first) } }
                if !model.query.isEmpty {
                    Button { model.query = "" } label: { Image(systemName: "xmark.circle.fill").font(.system(size: 12)).foregroundStyle(.secondary) }
                        .buttonStyle(.plain).named("Effacer la recherche")
                }
            }
            .padding(.horizontal, 12).frame(height: 34)
            .background(Capsule().fill(Color.white.opacity(0.07)))
            .onChange(of: model.searchFocus) { _ in searching = true }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    ForEach(sections, id: \.title) { section in
                        Text(section.title.uppercased()).font(.system(size: 10.5, weight: .semibold)).tracking(0.6).foregroundStyle(.secondary)
                            .padding(.leading, 12).padding(.top, 14).padding(.bottom, 4).accessibilityAddTraits(.isHeader)
                        ForEach(section.talks) { ChatRow(model: model, talk: $0, chosen: !model.gallery && model.current == $0.id) }
                    }
                    if sections.isEmpty {
                        Text(!model.store.loaded ? String(localized: "Lecture de l'historique…")
                             : model.query.isEmpty ? String(localized: "Vos discussions apparaîtront ici. Elles restent sur ce Mac.")
                             : String(localized: "Aucune discussion ne contient ces mots."))
                            .font(.system(size: 12)).foregroundStyle(.secondary).padding(12).fixedSize(horizontal: false, vertical: true)
                    }
                }
                .nacreChoice(model.current.flatMap { order.firstIndex(of: $0) } ?? -1)
                .padding(.bottom, 16)
            }
            .scrollIndicators(.never)
        }
        .padding(.horizontal, 12).padding(.top, 42)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(Color.white.opacity(0.03))
        .overlay(alignment: .trailing) { Rectangle().fill(Color.white.opacity(0.07)).frame(width: 1) }
    }

    private func row(_ icon: String, _ title: String, _ key: String?, on: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: icon).font(.system(size: 13, weight: .medium)).foregroundStyle(Color.white.opacity(0.8)).frame(width: 20)
                Text(title).font(.system(size: 13, weight: on ? .semibold : .regular)).lineLimit(1)
                Spacer(minLength: 0)
                if let key { KeyCap(text: key) }
            }
            .padding(.horizontal, 12).frame(height: 36)
            .background(Capsule().fill(Color.white.opacity(on ? 0.1 : 0)))
            .contentShape(Capsule())
            .nacreHover(Capsule(), enabled: !on)
        }
        .buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
    }
}

private struct ChatRow: View {
    @ObservedObject var model: ChatModel
    let talk: ChatTalk
    let chosen: Bool
    @ViewState private var over = false
    @ViewState private var title = ""
    @FocusState private var naming: Bool

    var body: some View {
        HStack(spacing: 6) {
            if model.renaming == talk.id {
                TextField("", text: $title).textFieldStyle(.plain).font(.system(size: 13)).focused($naming)
                    .onSubmit { model.store.rename(talk.id, title); model.renaming = nil }
                    .onExitCommand { model.renaming = nil }
                    .onAppear { title = talk.shownTitle; naming = true }
                    .accessibilityLabel(Text("Nom de la discussion"))
            } else {
                Button { model.open(talk.id) } label: {
                    Text(talk.shownTitle).font(.system(size: 13, weight: chosen ? .semibold : .regular)).lineLimit(1)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading).contentShape(Rectangle())
                }
                .buttonStyle(.plain).accessibilityAddTraits(chosen ? .isSelected : [])
                if model.store.live[talk.id] != nil { ProgressView().controlSize(.mini) }
                if over || chosen {
                    Menu { ChatTalkMenu(model: model, talk: talk) } label: {
                        Image(systemName: "ellipsis").font(.system(size: 12, weight: .semibold)).foregroundStyle(Color.white.opacity(0.7))
                            .frame(width: 24, height: 24).contentShape(Rectangle())
                    }
                    .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize().named("Actions sur la discussion")
                } else if talk.pinned {
                    Image(systemName: "pin.fill").font(.system(size: 9.5)).foregroundStyle(.secondary).accessibilityLabel(Text("Épinglée"))
                }
            }
        }
        .padding(.leading, 12).padding(.trailing, 6).frame(height: 34)
        .nacreSelection(chosen)
        .nacreHover(Capsule(), enabled: !chosen)
        .onHover { over = $0 }
        .contextMenu { ChatTalkMenu(model: model, talk: talk) }
    }
}

private struct ChatTalkMenu: View {
    @ObservedObject var model: ChatModel
    let talk: ChatTalk

    var body: some View {
        Button("Renommer") { model.sidebar = true; model.renaming = talk.id }
        Button(talk.pinned ? "Désépingler" : "Épingler") { model.store.togglePin(talk.id) }
        Divider()
        Button("Copier la discussion") { model.copyMarkdown(talk.id) }
        Button("Enregistrer en Markdown…") { model.export(talk.id) }
        Divider()
        Button("Mettre à la corbeille", role: .destructive) { model.delete(talk.id) }
    }
}

// MARK: - Discussion

/// Suit le bas de la discussion pendant qu'une réponse s'écrit, sauf si l'on est remonté lire plus haut.
final class ChatScroll: ObservableObject {
    @Published private(set) var following = true
    fileprivate weak var scroll: NSScrollView? { didSet { if scroll !== oldValue { watch() } } }
    private var watchers: [Any] = []

    deinit { watchers.forEach(NotificationCenter.default.removeObserver) }

    private var distance: CGFloat {
        guard let scroll, let page = scroll.documentView else { return 0 }
        return page.frame.height - scroll.contentView.bounds.maxY
    }

    private func watch() {
        watchers.forEach(NotificationCenter.default.removeObserver)
        watchers = []
        guard let scroll, let page = scroll.documentView else { return }
        page.postsFrameChangedNotifications = true
        let center = NotificationCenter.default
        watchers = [
            center.addObserver(forName: NSScrollView.didLiveScrollNotification, object: scroll, queue: .main) { [weak self] _ in
                guard let self else { return }
                let near = self.distance < 60
                if near != self.following { self.following = near }
            },
            center.addObserver(forName: NSView.frameDidChangeNotification, object: page, queue: .main) { [weak self] _ in
                if self?.following == true { self?.pin() }
            },
        ]
        pin()
    }

    private func pin() {
        guard let scroll, let page = scroll.documentView else { return }
        scroll.contentView.scroll(to: NSPoint(x: 0, y: max(0, page.frame.height - scroll.contentView.bounds.height)))
        scroll.reflectScrolledClipView(scroll.contentView)
    }

    func toBottom() { following = true; pin() }
}

private struct ChatScrollFinder: NSViewRepresentable {
    let scroll: ChatScroll

    final class Probe: NSView {
        var found: (NSScrollView) -> Void = { _ in }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            DispatchQueue.main.async { [weak self] in if let scroll = self?.enclosingScrollView { self?.found(scroll) } }
        }
    }

    func makeNSView(context: Context) -> Probe {
        let probe = Probe()
        probe.found = { [weak scroll] in scroll?.scroll = $0 }
        return probe
    }
    func updateNSView(_ view: Probe, context: Context) {}
}

private struct ChatPage: View {
    @ObservedObject var model: ChatModel
    @StateObject private var scroll = ChatScroll()
    /// Messages affichés : les plus anciens d'une longue discussion attendent qu'on les demande.
    @ViewState private var shown = 40

    var body: some View {
        GeometryReader { page in
            let column = max(300, min(780, page.size.width - 56))
            VStack(spacing: 0) {
                top
                if let talk = model.talk { conversation(talk, column) } else { welcome(column) }
                VStack(spacing: 7) {
                    ChatComposer(model: model)
                    Text(footer).font(.system(size: 11)).foregroundStyle(Color.white.opacity(0.4)).lineLimit(1)
                }
                .frame(width: column + 28).padding(.bottom, 12)
            }
            .frame(maxWidth: .infinity)
        }
        .onDrop(of: [.fileURL, .image], isTargeted: $model.dropping) { _ in model.take(NSPasteboard(name: .drag)) }
    }

    private var footer: String {
        switch model.engine?.maker {
        case .claude: return String(localized: "Claude peut se tromper. Vos messages partent à l'API d'Anthropic ; l'historique reste sur ce Mac.")
        case .gemini: return String(localized: "Gemini peut se tromper. Vos messages partent à Google ; l'historique reste sur ce Mac.")
        case .local: return String(localized: "Le modèle peut se tromper. Tout reste entre ce Mac et votre serveur local.")
        case nil: return String(localized: "L'historique reste sur ce Mac.")
        }
    }

    private var top: some View {
        HStack(spacing: 6) {
            if !model.sidebar {
                ChatTool(icon: "sidebar.left", help: String(localized: "Afficher la liste (⌃⌘S)")) { model.sidebar = true }
                ChatTool(icon: "square.and.pencil", help: String(localized: "Nouvelle discussion")) { model.newTalk() }
            }
            if let talk = model.talk {
                Menu { ChatTalkMenu(model: model, talk: talk) } label: {
                    HStack(spacing: 6) {
                        Text(talk.shownTitle).font(.system(size: 13.5, weight: .semibold)).lineLimit(1)
                        Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold)).foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 10).frame(height: 30).contentShape(Capsule())
                }
                .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).nacreHover(Capsule())
                .help(talk.shownTitle)
            }
            Spacer(minLength: 0)
        }
        .padding(.leading, model.sidebar ? 14 : 84).padding(.trailing, 14)
        .frame(height: 48)
    }

    private func conversation(_ talk: ChatTalk, _ column: CGFloat) -> some View {
        let messages = talk.messages.suffix(shown), lastQuestion = talk.messages.last { $0.role == .user }?.id
        return ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if talk.messages.count > shown {
                    Button("Afficher les messages précédents") { shown += 40 }.buttonStyle(NacreButtonStyle()).frame(maxWidth: .infinity)
                }
                ForEach(messages) { message in
                    ChatMessageView(message: message, talk: talk.id, width: column, last: message.id == talk.messages.last?.id || message.id == lastQuestion,
                                    busy: model.answering, model: model).equatable()
                }
                if let live = model.live { ChatLiveView(answer: live, width: column) }
                else if let failure = model.store.failures[talk.id] { problem(failure, "exclamationmark.triangle.fill") }
                else if talk.messages.last?.role == .user { problem(String(localized: "Cette question n'a pas reçu de réponse."), "arrow.clockwise") }
            }
            .frame(width: column, alignment: .leading)
            .padding(.top, 8).padding(.bottom, 26)
            .frame(maxWidth: .infinity)
            .background(ChatScrollFinder(scroll: scroll))
        }
        .overlay(alignment: .bottom) {
            if !scroll.following {
                Button { scroll.toBottom() } label: {
                    Image(systemName: "arrow.down").font(.system(size: 13, weight: .semibold)).frame(width: 34, height: 34).contentShape(Circle())
                }
                .buttonStyle(.plain).nacreGlass(Circle()).padding(.bottom, 10).named("Aller à la fin")
            }
        }
        .onChange(of: talk.messages.count) { _ in if talk.messages.last?.role == .user { scroll.toBottom() } }
    }

    private func problem(_ text: String, _ icon: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Label(text, systemImage: icon).font(.system(size: 13)).foregroundStyle(Color.orange).fixedSize(horizontal: false, vertical: true)
            Button("Réessayer") { model.retry() }.buttonStyle(NacreButtonStyle())
            if model.engine == nil { Button("Réglages de l'IA…") { SettingsWindowController.shared.show(.ai) }.buttonStyle(NacreButtonStyle()) }
        }
    }

    private func welcome(_ column: CGFloat) -> some View {
        VStack(spacing: 22) {
            Spacer()
            Text("Que voulez-vous savoir ?").font(Nacre.display(28))
            if model.engine == nil {
                Text("Aucune IA n'est réglée : ajoutez une clé Claude ou Gemini, ou un modèle local, dans Réglages › IA.")
                    .font(.system(size: 13.5)).foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 420)
                Button("Réglages de l'IA…") { SettingsWindowController.shared.show(.ai) }.buttonStyle(NacreButtonStyle(prominent: true))
            } else {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible())], spacing: 10) {
                    idea("camera.viewfinder", String(localized: "Montrer mon écran"), String(localized: "Capturez une zone et posez votre question dessus")) { model.capture() }
                    idea("point.3.connected.trianglepath.dotted", String(localized: "Dessiner un schéma"), String(localized: "Architecture, étapes, échanges entre systèmes")) { start(String(localized: "Dessine-moi le schéma de ")) }
                    idea("chart.bar.xaxis", String(localized: "Comparer en tableau ou en graphique"), String(localized: "Des offres, des chiffres, des options")) { start(String(localized: "Compare dans un tableau : ")) }
                    idea("doc.text", String(localized: "Interroger un document"), String(localized: "PDF, Word ou texte : résumé, points clés, questions")) { model.chooseFiles() }
                }
                .frame(maxWidth: 620)
            }
            Spacer()
        }
        .frame(width: column)
    }

    private func start(_ text: String) { model.draft = text; model.open(model.current) }

    private func idea(_ icon: String, _ title: String, _ text: String, _ action: @escaping () -> Void) -> some View {
        let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
        return Button(action: action) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: icon).font(.system(size: 16, weight: .medium)).foregroundStyle(Color.white.opacity(0.8)).frame(width: 24)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.system(size: 13, weight: .semibold))
                    Text(text).font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .multilineTextAlignment(.leading)
            .padding(14).frame(maxWidth: .infinity, minHeight: 74, alignment: .topLeading)
            .background(shape.fill(Color.white.opacity(0.05))).overlay(shape.strokeBorder(Color.white.opacity(0.08))).contentShape(shape)
            .nacreHover(shape, fill: false)
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Messages

/// Un message terminé. Il ne se redessine que s'il change : une réponse qui arrive ne touche pas aux autres.
private struct ChatMessageView: View, Equatable {
    let message: ChatMessage
    let talk: UUID
    let width: CGFloat
    /// Dernière question ou dernière réponse : on peut la corriger ou la refaire.
    let last: Bool
    let busy: Bool
    let model: ChatModel
    @ViewState private var over = false

    static func == (a: Self, b: Self) -> Bool {
        a.message == b.message && a.width == b.width && a.last == b.last && a.busy == b.busy && a.talk == b.talk
    }

    var body: some View {
        Group { if message.role == .user { question } else { reply } }
            .onHover { over = $0 }
    }

    private var question: some View {
        VStack(alignment: .trailing, spacing: 6) {
            if !message.attachments.isEmpty { attachments }
            if !message.text.isEmpty {
                Text(verbatim: message.text).font(.system(size: 14)).lineSpacing(4).textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 16).padding(.vertical, 10)
                    .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(Color.white.opacity(0.1)))
                    .frame(maxWidth: width * 0.8, alignment: .trailing)
            }
            HStack(spacing: 0) {
                if !message.text.isEmpty { ChatTool(icon: "doc.on.doc", help: String(localized: "Copier")) { LauncherAction.copy(message.text, title: String(localized: "Message copié")) } }
                if last, !busy { ChatTool(icon: "pencil", help: String(localized: "Corriger et renvoyer")) { model.edit(message) } }
            }
            .opacity(over ? 1 : 0)
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
        .accessibilityElement(children: .contain).accessibilityLabel(Text("Vous"))
    }

    private var attachments: some View {
        let images = message.attachments.filter { $0.kind == .image }, documents = message.attachments.filter { $0.kind == .document }
        let side: CGFloat = images.count == 1 ? 320 : 170
        return VStack(alignment: .trailing, spacing: 8) {
            if !images.isEmpty {
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(side), spacing: 8), count: min(images.count, max(1, Int(width / (side + 8))), 4)), alignment: .trailing, spacing: 8) {
                    ForEach(images) { item in
                        let url = ChatStore.url(item, in: talk)
                        Button { model.viewer = ChatPicture(id: item.id.uuidString, name: item.name, talk: talk, date: message.date, file: url) } label: {
                            AsyncThumbnail(url: url, side: 900).frame(maxWidth: side, maxHeight: images.count == 1 ? 260 : 130, alignment: .trailing)
                                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        }
                        .buttonStyle(.plain).named(String(localized: "Agrandir « \(item.name) »"))
                    }
                }
                .fixedSize(horizontal: true, vertical: false)
            }
            ForEach(documents) { item in
                Button { NSWorkspace.shared.open(ChatStore.url(item, in: talk)) } label: { ChatDocumentChip(name: item.name) }
                    .buttonStyle(.plain).named(String(localized: "Ouvrir le texte lu dans « \(item.name) »"))
            }
        }
    }

    private var reply: some View {
        VStack(alignment: .leading, spacing: 12) {
            ChatTextView(raw: message.text, width: width)
            if let note = message.note { Label(note, systemImage: "info.circle").font(.system(size: 12)).foregroundStyle(.secondary) }
            if !message.sources.isEmpty { ChatSources(sources: message.sources) }
            HStack(spacing: 0) {
                ChatTool(icon: "doc.on.doc", help: String(localized: "Copier la réponse")) { LauncherAction.copy(message.plain, title: String(localized: "Réponse copiée")) }
                if last, !busy { ChatTool(icon: "arrow.clockwise", help: String(localized: "Refaire la réponse")) { model.retry() } }
                ChatTool(icon: "note.text.badge.plus", help: String(localized: "Mettre dans un post-it")) {
                    PostItController.shared.addNote(text: message.plain)
                    Toast.show(icon: "note.text.badge.plus", title: String(localized: "Réponse dans un post-it"), message: String(message.plain.prefix(80)), autoHide: 3)
                }
                if !busy { ChatTool(icon: "arrow.triangle.branch", help: String(localized: "Continuer d'ici dans une nouvelle discussion")) { model.fork(message) } }
                if let author = message.author { Text(author).font(.system(size: 11)).foregroundStyle(Color.white.opacity(0.4)).padding(.leading, 8) }
            }
            .padding(.leading, -8)
            .opacity(over || last ? 1 : 0)
        }
        .environment(\.openURL, ChatSources.opener(message.sources))
        .accessibilityElement(children: .contain).accessibilityLabel(message.author ?? "IA")
    }
}

/// La réponse qui s'écrit.
private struct ChatLiveView: View {
    @ObservedObject var answer: ClaudeAnswer
    let width: CGFloat

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if !answer.segments.isEmpty { ChatTextView(raw: ClaudeRender.raw(answer), streaming: true, width: width) }
            if let step {
                HStack(spacing: 9) {
                    ProgressView().controlSize(.small)
                    Text(step).font(.system(size: 13)).foregroundStyle(.secondary)
                }
            }
        }
        .environment(\.openURL, ChatSources.opener(ChatStore.message(from: answer)?.sources ?? []))
        .accessibilityElement(children: .contain).accessibilityLabel(Text("Réponse en cours"))
    }

    private var step: String? {
        if let query = answer.searching {
            return query.isEmpty ? String(localized: "\(answer.providerTitle) cherche sur le Web…") : String(localized: "\(answer.providerTitle) cherche sur le Web : « \(query) »…")
        }
        return answer.segments.isEmpty ? answer.stage ?? String(localized: "\(answer.providerTitle) réfléchit…") : nil
    }
}

private struct ChatSources: View {
    let sources: [ChatSource]

    static func open(_ source: ChatSource) {
        if let url = source.url { NSWorkspace.shared.open(url); return }
        guard let path = source.path else { return }
        guard FileManager.default.fileExists(atPath: path) else {
            Toast.show(icon: "doc.questionmark", title: String(localized: "Document introuvable"), message: source.place, autoHide: 4)
            return
        }
        let url = URL(fileURLWithPath: path)
        if let page = source.page, url.pathExtension.lowercased() == "pdf" { DocumentViewer.shared.show(url: url, page: page, terms: []) } else { NSWorkspace.shared.open(url) }
    }

    /// Un clic sur un numéro dans le texte ouvre sa source.
    static func opener(_ sources: [ChatSource]) -> OpenURLAction {
        OpenURLAction { url in
            guard url.scheme == "tpsource" else { return ["http", "https", "mailto"].contains(url.scheme?.lowercased() ?? "") ? .systemAction : .discarded }
            if let n = Int(url.host ?? ""), sources.indices.contains(n - 1) { open(sources[n - 1]) }
            return .handled
        }
    }

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 220), spacing: 8)], alignment: .leading, spacing: 8) {
            ForEach(Array(sources.enumerated()), id: \.offset) { i, source in
                let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
                Button { Self.open(source) } label: {
                    HStack(spacing: 9) {
                        Text("\(i + 1)").font(.system(size: 10.5, weight: .bold, design: .rounded)).frame(width: 20, height: 20)
                            .background(Circle().fill(source.url == nil ? Nacre.cyan.opacity(0.35) : Color.orange.opacity(0.4)))
                        VStack(alignment: .leading, spacing: 1) {
                            Text(source.title).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                            Label(source.place, systemImage: source.url == nil ? "doc.text" : "globe").font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(8).background(shape.fill(Color.white.opacity(0.05))).contentShape(shape).nacreHover(shape, fill: false)
                }
                .buttonStyle(.plain).help(source.url?.absoluteString ?? source.path ?? source.title)
            }
        }
    }
}

// MARK: - Images et schémas

private struct ChatGallery: View {
    @ObservedObject var model: ChatModel
    @ViewState private var kind = 0

    var body: some View {
        let all = model.pictures()
        let shown = all.filter { kind == 0 || (kind == 1) == ($0.file != nil) }
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 14) {
                if !model.sidebar { ChatTool(icon: "sidebar.left", help: String(localized: "Afficher la liste (⌃⌘S)")) { model.sidebar = true } }
                Text("Images et schémas").font(Nacre.display(20))
                Spacer()
                Picker("", selection: $kind) {
                    Text("Tout").tag(0)
                    Text("Images").tag(1)
                    Text("Schémas").tag(2)
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
            }
            .padding(.leading, model.sidebar ? 24 : 84).padding(.trailing, 24).frame(height: 60)
            if shown.isEmpty {
                Text(all.isEmpty ? String(localized: "Les images que vous envoyez et les schémas que l'IA dessine se retrouvent ici.") : String(localized: "Rien de ce type pour l'instant."))
                    .font(.system(size: 13.5)).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 190, maximum: 280), spacing: 14)], spacing: 14) {
                        ForEach(shown) { ChatTile(model: model, picture: $0) }
                    }
                    .padding(.horizontal, 24).padding(.bottom, 24)
                }
            }
        }
    }
}

private struct ChatTile: View {
    @ObservedObject var model: ChatModel
    let picture: ChatPicture

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        Button { model.viewer = picture } label: {
            VStack(alignment: .leading, spacing: 7) {
                ZStack {
                    shape.fill(Color.white.opacity(0.05))
                    if let file = picture.file { AsyncThumbnail(url: file, side: 560).padding(6) } else { ChatVisualThumbnail(picture: picture).padding(10) }
                }
                .frame(height: 140).clipShape(shape).overlay(shape.strokeBorder(Color.white.opacity(0.08))).nacreHover(shape, fill: false)
                Text(picture.name).font(.system(size: 12, weight: .medium)).lineLimit(1)
                Text(model.store.talk(picture.talk)?.shownTitle ?? "").font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1).padding(.top, -5)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityLabel(picture.name)
    }
}

private struct ChatVisualThumbnail: View {
    let picture: ChatPicture
    @ViewState private var image: CGImage?
    private final class Box { let image: CGImage; init(_ image: CGImage) { self.image = image } }
    private static let cache = NSCache<NSString, Box>()

    var body: some View {
        ZStack {
            if let image { Image(decorative: image, scale: 2).resizable().interpolation(.high).aspectRatio(contentMode: .fit) }
            else { Image(systemName: picture.visual?.icon ?? "photo").foregroundStyle(.secondary) }
        }
        .task(id: picture.id) {
            if let known = Self.cache.object(forKey: picture.id as NSString) { image = known.image; return }
            guard let drawn = picture.image() else { return }
            Self.cache.setObject(Box(drawn), forKey: picture.id as NSString)
            image = drawn
        }
    }
}

/// Une image agrandie : la copier, l'enregistrer, la poser à l'écran ou en reparler.
private struct ChatViewer: View {
    @ObservedObject var model: ChatModel
    let picture: ChatPicture
    @ViewState private var image: CGImage?

    var body: some View {
        VStack(spacing: 14) {
            HStack(spacing: 6) {
                Text(picture.name).font(.system(size: 13.5, weight: .semibold)).lineLimit(1).padding(.leading, 62)
                Spacer()
                Button("Voir la discussion") { model.open(picture.talk) }.buttonStyle(NacreButtonStyle())
                Button("Joindre au message") { if let image { model.viewer = nil; model.attach(image, name: picture.name) } }.buttonStyle(NacreButtonStyle())
                ChatTool(icon: "doc.on.doc", help: String(localized: "Copier l'image")) { copy() }
                ChatTool(icon: "square.and.arrow.down", help: String(localized: "Enregistrer l'image…")) { save() }
                ChatTool(icon: "pin", help: String(localized: "Épingler à l'écran")) { pin() }
                ChatTool(icon: "xmark", help: String(localized: "Fermer")) { model.viewer = nil }
            }
            Group {
                if let image { Image(decorative: image, scale: 2).resizable().interpolation(.high).aspectRatio(contentMode: .fit).clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous)) }
                else { ProgressView() }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        // À gauche, la place des boutons de la fenêtre.
        .padding(.horizontal, 24).padding(.bottom, 24).padding(.top, 10)
        .background(Color.black.opacity(0.95).onTapGesture { model.viewer = nil })
        .task(id: picture.id) { image = picture.image() }
        .accessibilityAddTraits(.isModal)
    }

    private func copy() {
        guard let image else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects([NSImage(cgImage: image, size: NSSize(width: image.width / 2, height: image.height / 2))])
        Toast.show(icon: "photo.on.rectangle", title: String(localized: "Image copiée"), message: picture.name, autoHide: 2.5)
    }

    private func save() {
        guard let image else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = (picture.name as NSString).deletingPathExtension.replacingOccurrences(of: "/", with: "-") + ".png"
        AppFront.activate()
        if panel.runModal() == .OK, let url = panel.url {
            do { try (NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) ?? Data()).write(to: url) } catch {
                Toast.show(icon: "exclamationmark.triangle.fill", title: String(localized: "Image non enregistrée"), message: error.localizedDescription)
            }
        }
        ChatWindowController.shared.front()
    }

    private func pin() {
        guard let image, let screen = NSScreen.main?.visibleFrame else { return }
        let scale = min(0.5, screen.width * 0.8 / CGFloat(image.width), screen.height * 0.8 / CGFloat(image.height))
        let size = CGSize(width: CGFloat(image.width) * scale, height: CGFloat(image.height) * scale)
        PinnedCapture.pin(image, at: CGRect(x: screen.midX - size.width / 2, y: screen.midY - size.height / 2, width: size.width, height: size.height))
        model.viewer = nil
    }
}
