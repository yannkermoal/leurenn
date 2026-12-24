import QuickLook
import SwiftUI

/// L'onglet « Demander » : discuter avec l'IA, ou interroger ses bibliothèques.
struct AskTab: View {
    enum Side: String { case chat, vault }
    @AppStorage(Talks.enabledKey) private var hasChat = true
    @AppStorage("askSide") private var side = Side.chat

    var body: some View {
        if hasChat, side == .chat { ChatView() } else { AskView() }
    }
}

extension View {
    /// Le choix en haut de l'onglet « Demander ». Discussions coupées : le titre seul, comme avant.
    func askTitle() -> some View { modifier(AskTitle()) }
}

private struct AskTitle: ViewModifier {
    @AppStorage(Talks.enabledKey) private var hasChat = true
    @AppStorage("askSide") private var side = AskTab.Side.chat

    func body(content: Content) -> some View {
        content.navigationTitle("Demander").navigationBarTitleDisplayMode(hasChat ? .inline : .automatic)
            .toolbar {
                if hasChat {
                    ToolbarItem(placement: .principal) {
                        Picker("Demander", selection: $side) {
                            Text("Discussions").tag(AskTab.Side.chat)
                            Text("Mes documents").tag(AskTab.Side.vault)
                        }
                        .pickerStyle(.segmented).fixedSize()
                    }
                }
            }
    }
}

/// L'historique des discussions, et de quoi en ouvrir une.
struct ChatView: View {
    @Environment(Talks.self) private var talks
    @Environment(PhoneAI.self) private var ai
    @State private var path = NavigationPath()
    @State private var query = ""
    @State private var renaming: ChatTalk?
    @State private var showsPictures = false
    @State private var showsSettings = false
    @State private var newProject: ChatProject?
    @State private var talksAloud = false

    var body: some View {
        @Bindable var talks = talks
        let draft = talks.draft(for: nil)
        NavigationStack(path: $path) {
            Group {
                if talks.kept.isEmpty, talks.projects.isEmpty { ScrollView { welcome } } else { history }
            }
            .scrollDismissesKeyboard(.interactively)
            .background(Nacre.ink)
            .askTitle()
            .toolbar {
                if ai.hasKey {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("Discussion éphémère", systemImage: draft.passes ? "eye.slash.fill" : "eye.slash") { withAnimation(.snappy) { draft.passes.toggle() } }
                            .accessibilityAddTraits(draft.passes ? .isSelected : [])
                    }
                    ToolbarItem(placement: .topBarTrailing) {
                        Menu("Autres actions", systemImage: "ellipsis") {
                            Button("Nouveau projet", systemImage: "folder.badge.plus") { newProject = ChatProject() }
                            Button("Images et créations", systemImage: "photo.on.rectangle") { showsPictures = true }
                        }
                    }
                }
            }
            .navigationDestination(for: UUID.self) { id in TalkView(id: id) { path.append($0) } }
            .navigationDestination(for: ChatProject.self) { project in ProjectView(id: project.id) { path.append($0) } }
            .navigationDestination(for: VaultFile.self) { DocumentView(file: $0) }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                VStack(spacing: 8) {
                    if let deleted = talks.deleted { undo(deleted) }
                    if ai.hasKey { ChatComposer(draft: draft, send: send, talk: { talksAloud = true }) } else { keyless }
                }
            }
        }
        .task { await talks.load() }
        // On revient à la liste : une discussion éphémère s'efface.
        .onChange(of: path.count) { if path.isEmpty { talks.forgetPassing() } }
        .fullScreenCover(isPresented: $talksAloud) {
            VoiceView(id: nil, options: draft.options, passes: draft.passes) { if let made = $0 { leave(draft, for: made) } }
        }
        .sheet(item: $newProject) { ProjectEditor(project: $0) }
        .sheet(isPresented: $showsPictures) { PicturesView { showsPictures = false; path.append($0) } }
        .sheet(isPresented: $showsSettings) { SettingsView() }
        .renaming($renaming)
        .alert("Discussions", isPresented: Binding { talks.problem != nil } set: { if !$0 { talks.problem = nil } }) {
            Button("OK") {}
        } message: {
            Text(talks.problem ?? "")
        }
    }

    private var history: some View {
        let found = talks.found(query)
        return List {
            if query.isEmpty, !talks.projects.isEmpty {
                Section("Projets") {
                    ForEach(talks.projects) { project in
                        Button { path.append(project) } label: {
                            HStack(spacing: 12) {
                                Image(systemName: "folder").foregroundStyle(Nacre.secondary)
                                Text(project.name).font(.body.weight(.medium)).lineLimit(1)
                                Spacer(minLength: 0)
                                Text(verbatim: "\(talks.talks(in: project.id).count)").foregroundStyle(Nacre.secondary).monospacedDigit()
                            }
                            .frame(minHeight: 40).contentShape(.rect)
                        }
                        .listRowBackground(Color.clear).listRowSeparatorTint(.white.opacity(0.08))
                    }
                }
            }
            ForEach(ChatHistory.sections(found), id: \.title) { section in
                Section(section.title) {
                    ForEach(section.talks) { talk in TalkButton(talk: talk, renaming: $renaming) { path.append(talk.id) } }
                }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .searchable(text: $query, prompt: "Chercher dans les discussions")
        .overlay { if found.isEmpty, !query.isEmpty { ContentUnavailableView.search(text: query) } }
    }

    private var welcome: some View {
        VStack(alignment: .leading, spacing: 22) {
            VStack(alignment: .leading, spacing: 8) {
                Text("De quoi parle-t-on ?").font(.largeTitle.bold())
                Text("Posez une question, montrez une photo ou un document, demandez un schéma. Vos discussions restent sur cet iPhone.")
                    .foregroundStyle(Nacre.secondary)
            }
            VStack(spacing: 10) {
                idea("photo", String(localized: "Explique-moi cette image"))
                idea("point.3.connected.trianglepath.dotted", String(localized: "Dessine le schéma d'une architecture Web classique"))
                idea("macwindow", String(localized: "Crée un petit jeu pour patienter"))
                idea("tablecells", String(localized: "Compare trois idées dans un tableau"))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 20).padding(.top, 28)
    }

    private func idea(_ icon: String, _ text: String) -> some View {
        Button { talks.draft(for: nil).text = text } label: {
            HStack(spacing: 14) {
                Image(systemName: icon).foregroundStyle(Nacre.secondary).frame(width: 26)
                Text(text).multilineTextAlignment(.leading)
                Spacer(minLength: 0)
            }
            .padding(16).frame(maxWidth: .infinity, minHeight: 56).card(radius: 18).contentShape(.rect(cornerRadius: 18))
        }
        .buttonStyle(.plain).disabled(!ai.hasKey)
    }

    private var keyless: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Pour discuter, ajoutez votre clé API Claude. Les réponses sont facturées par Anthropic sur votre compte API.")
                .font(.subheadline).foregroundStyle(Nacre.secondary)
            Button("Ajouter ma clé…") { showsSettings = true }.buttonStyle(.glass)
        }
        .padding(18).frame(maxWidth: .infinity, alignment: .leading).card(radius: 22)
        .padding(.horizontal, 16).padding(.bottom, 10)
    }

    private func undo(_ talk: ChatTalk) -> some View {
        HStack(spacing: 12) {
            Text("« \(talk.shownTitle) » supprimée").font(.subheadline).lineLimit(1).truncationMode(.middle)
            Spacer(minLength: 0)
            Button("Annuler") { withAnimation { talks.undoDelete() } }.font(.subheadline.weight(.semibold))
        }
        .padding(.horizontal, 18).frame(minHeight: 48)
        .glassEffect(.regular, in: .capsule)
        .padding(.horizontal, 16)
        .transition(.move(edge: .bottom).combined(with: .opacity))
    }

    private func send() {
        let draft = talks.draft(for: nil)
        guard let id = talks.send(draft.text, uploads: draft.uploads, options: draft.options, passes: draft.passes) else { return }
        leave(draft, for: id)
    }

    private func leave(_ draft: ChatDraft, for id: UUID) {
        draft.clear()
        draft.options.library = nil
        draft.passes = false
        path.append(id)
    }
}

struct TalkRow: View {
    @Environment(Talks.self) private var talks
    let talk: ChatTalk

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(talk.shownTitle).font(.body.weight(.medium)).lineLimit(1)
                Text(preview).font(.subheadline).foregroundStyle(Nacre.secondary).lineLimit(1)
            }
            Spacer(minLength: 0)
            if talks.live[talk.id] != nil { ProgressView().controlSize(.small).accessibilityLabel("Réponse en cours") }
        }
        .frame(minHeight: 48).contentShape(.rect)
    }

    private var preview: String {
        guard let last = talk.messages.last else { return "" }
        let line = MarkdownText.plain(last.plain).split(separator: "\n").first.map(String.init) ?? ""
        return line.isEmpty ? last.attachments.map(\.name).joined(separator: ", ") : line
    }
}

/// Une discussion en Markdown, à partager.
struct TalkFile: Transferable {
    let talk: ChatTalk

    /// Sans image, la feuille de partage montre une icône vide : on y met celle de l'app.
    static func preview(_ talk: ChatTalk) -> SharePreview<Image, Never> {
        SharePreview(talk.shownTitle, image: Image(uiImage: UIImage(named: "AppIcon60x60") ?? UIImage()))
    }

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: .plainText) { file in
            let name = file.talk.shownTitle.replacing("/", with: "-").replacing(":", with: "-")
            let url = URL.temporaryDirectory.appending(path: name.prefix(80) + ".md")
            try file.talk.markdown.write(to: url, atomically: true, encoding: .utf8)
            return SentTransferredFile(url)
        }
        ProxyRepresentation { $0.talk.markdown }
    }
}

extension View {
    func renaming(_ talk: Binding<ChatTalk?>) -> some View { modifier(Renaming(talk: talk)) }
}

private struct Renaming: ViewModifier {
    @Environment(Talks.self) private var talks
    @Binding var talk: ChatTalk?
    @State private var title = ""

    func body(content: Content) -> some View {
        content
            .alert("Renommer la discussion", isPresented: Binding { talk != nil } set: { if !$0 { talk = nil } }) {
                TextField("Titre", text: $title)
                Button("Annuler", role: .cancel) {}
                Button("Renommer") { [talk] in if let talk { talks.rename(talk.id, title) } }
            }
            .onChange(of: talk?.id) { if let talk { title = talk.title } }
    }
}

/// Toutes les images envoyées, tous les schémas et toutes les créations reçus.
struct PicturesView: View {
    @Environment(Talks.self) private var talks
    @Environment(\.dismiss) private var dismiss
    let open: (UUID) -> Void
    @State private var shown: URL?
    @State private var pictures: [Picture] = []
    @State private var isReady = false

    struct Picture: Identifiable {
        var id: String
        var name: String
        var talk: UUID
        var date: Date
        var file: URL?
        var visual: Visual?
        var creation: Creation?
    }
    @State private var opened: Picture?

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 12)], spacing: 12) {
                    ForEach(pictures) { picture in
                        Button { if picture.creation != nil { opened = picture } else { shown = picture.file ?? picture.visual.flatMap(Drawing.file) } } label: { PictureCell(picture: picture) }
                            .buttonStyle(.plain)
                            .contextMenu { Button("Ouvrir la discussion", systemImage: "bubble.left.and.bubble.right") { open(picture.talk) } }
                    }
                }
                .padding(16)
            }
            .overlay { if isReady, pictures.isEmpty { ContentUnavailableView("Aucune image ni création pour l'instant", systemImage: "photo.on.rectangle") } }
            .background(Nacre.ink)
            .navigationTitle("Images et créations").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Fermer") { dismiss() } } }
        }
        .quickLookPreview($shown)
        .fullScreenCover(item: $opened) { picture in if let creation = picture.creation { CreationView(creation: creation).environment(\.talkID, picture.talk) } }
        .task {
            pictures = Self.all(talks)
            isReady = true
        }
    }

    /// Une discussion reprise dans une autre partage ses images : chacune n'apparaît qu'une fois.
    static func all(_ store: Talks) -> [Picture] {
        var seen = Set<String>()
        return store.kept.flatMap { talk in
            talk.messages.flatMap { message -> [Picture] in
                let sent = message.attachments.filter { $0.kind == .image && seen.insert($0.file).inserted }.map {
                    Picture(id: $0.id.uuidString, name: $0.name, talk: talk.id, date: message.date, file: store.url($0, in: talk.id))
                }
                guard message.role == .assistant, message.text.contains("```") else { return sent }
                // La dernière version d'une création remplace les précédentes.
                let made = Creation.all(in: message.text).filter { Creation.versions(of: $0, in: talk.messages).last == $0 && seen.insert($0.code).inserted }.map {
                    Picture(id: "\(message.id)-\($0.id)", name: $0.title, talk: talk.id, date: message.date, creation: $0)
                }
                return sent + made + ChatText.blocks(message.text).enumerated().compactMap { place, block in
                    guard case .drawn(.visual(let visual, let code)) = block, seen.insert(code).inserted else { return nil }
                    return Picture(id: "\(message.id)-\(place)", name: visual.title.isEmpty ? visual.kind : visual.title, talk: talk.id, date: message.date, visual: visual)
                }
            }
        }
        .sorted { $0.date > $1.date }
    }
}

private struct PictureCell: View {
    let picture: PicturesView.Picture
    @State private var drawn: UIImage?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Color.white.opacity(0.04).frame(height: 130)
                .overlay {
                    if let file = picture.file { Thumbnail(url: file, side: 170) } else if let drawn {
                        Image(uiImage: drawn).resizable().scaledToFit().padding(6)
                    } else if let creation = picture.creation { Image(systemName: creation.icon).font(.system(size: 38, weight: .light)).foregroundStyle(Nacre.cyan) }
                }
                .clipShape(.rect(cornerRadius: 14, style: .continuous))
            Text(picture.name).font(.footnote.weight(.medium)).lineLimit(1)
        }
        .padding(8).card(radius: 20).contentShape(.rect(cornerRadius: 20))
        .accessibilityElement(children: .ignore).accessibilityLabel(picture.name).accessibilityAddTraits([.isButton, .isImage])
        .task { if let visual = picture.visual { drawn = VisualExport.image(visual).map { UIImage(cgImage: $0) } } }
    }
}

/// Une image du disque, lue à la taille affichée.
struct Thumbnail: View {
    let url: URL
    let side: CGFloat
    @Environment(\.displayScale) private var scale
    @State private var image: UIImage?

    var body: some View {
        Color.white.opacity(0.05)
            .overlay { if let image { Image(uiImage: image).resizable().scaledToFill() } }
            .clipped()
            .task(id: url) {
                let url = url, most = side * scale
                image = await Task.detached(priority: .userInitiated) {
                    let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: most * 1.6]
                    return CGImageSourceCreateWithURL(url as CFURL, nil)
                        .flatMap { CGImageSourceCreateThumbnailAtIndex($0, 0, options as CFDictionary) }.map { UIImage(cgImage: $0) }
                }.value
            }
    }
}
