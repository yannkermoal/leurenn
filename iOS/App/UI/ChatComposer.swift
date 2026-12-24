import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

/// Le message qu'on écrit : texte, photos et documents joints, dictée, recherche sur le Web, réflexion, modèle.
struct ChatComposer: View {
    @Environment(Shelf.self) private var shelf
    @Environment(PhoneAI.self) private var ai
    @Environment(\.scenePhase) private var phase
    @Bindable var draft: ChatDraft
    var isAnswering = false
    let send: () -> Void
    /// Ouvre la conversation à voix haute.
    var talk: () -> Void = {}
    var stop: () -> Void = {}

    @State private var dictation = Dictation()
    @State private var photos: [PhotosPickerItem] = []
    @State private var picksPhotos = false
    @State private var picksFiles = false
    @State private var takesPhoto = false
    @State private var isReading = false
    @State private var canPaste = false
    @FocusState private var isWriting: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if draft.isEditing {
                HStack {
                    Label("Question corrigée : sa réponse sera refaite", systemImage: "pencil").lineLimit(1)
                    Spacer(minLength: 4)
                    Button("Annuler") { draft.clear() }
                }
                .font(.footnote.weight(.medium)).foregroundStyle(Nacre.secondary)
            }
            if !draft.uploads.isEmpty || isReading { uploads }
            if let problem = dictation.problem ?? draft.problem { Text(problem).font(.footnote).foregroundStyle(Nacre.amber) }
            if draft.passes {
                Label("Discussion éphémère : rien ne sera gardé sur cet iPhone", systemImage: "eye.slash").font(.footnote.weight(.medium)).foregroundStyle(Nacre.secondary)
            }
            TextField(dictation.isOn ? "Je vous écoute…" : "Votre message", text: $draft.text, axis: .vertical)
                .lineLimit(1...7).focused($isWriting).frame(minHeight: 34)
            HStack(spacing: 8) {
                attach
                ScrollView(.horizontal, showsIndicators: false) { HStack(spacing: 8) { chips } }
                    .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
                if dictation.isAvailable { microphone }
                if isAnswering { round("stop.fill", "Arrêter la réponse", action: stop) } else if draft.isEmpty, !isReading, !draft.isEditing, !dictation.isOn, dictation.isAvailable {
                    round("waveform", "Parler avec l'IA") {
                        isWriting = false
                        talk()
                    }
                } else {
                    round("arrow.up", "Envoyer", isOff: draft.isEmpty || isReading) {
                        dictation.stop()
                        isWriting = false
                        send()
                    }
                }
            }
        }
        .padding(.horizontal, 16).padding(.top, 12).padding(.bottom, 10)
        .glassEffect(.regular, in: .rect(cornerRadius: 28, style: .continuous))
        .padding(.horizontal, 12).padding(.bottom, 8)
        .photosPicker(isPresented: $picksPhotos, selection: $photos, maxSelectionCount: ChatDraft.most, matching: .images)
        .onChange(of: photos) { if !photos.isEmpty { load(photos) } }
        .fileImporter(isPresented: $picksFiles, allowedContentTypes: Self.types, allowsMultipleSelection: true) { result in
            if case .success(let urls) = result { read { urls.map(ChatUpload.file) } }
        }
        .fullScreenCover(isPresented: $takesPhoto) {
            Camera { data in if let data { read { [ChatUpload.image(data, name: String(localized: "Photo"))] } } }.ignoresSafeArea()
        }
        .onChange(of: draft.text) { old, _ in if !dictation.isOn { _ = draft.fold(from: old) } }
        .onChange(of: draft.isEditing) { if draft.isEditing { isWriting = true } }
        .onDisappear { dictation.stop() }
        // Demandé au retour dans l'app et après une copie, pas à chaque dessin : la réponse vient d'un autre processus.
        .onChange(of: phase, initial: true) { canPaste = UIPasteboard.general.hasImages }
        .onReceive(NotificationCenter.default.publisher(for: UIPasteboard.changedNotification)) { _ in canPaste = UIPasteboard.general.hasImages }
    }

    private static let hasCamera = UIImagePickerController.isSourceTypeAvailable(.camera)
    private static let types: [UTType] = [.image, .pdf, .text, .rtf, .json, .xml, .sourceCode] + ["docx", "md", "csv"].compactMap { UTType(filenameExtension: $0) }

    // MARK: Pièces jointes

    private var attach: some View {
        Menu("Joindre et régler", systemImage: "plus") {
            if !draft.isEditing {
                Section {
                    Button("Photothèque", systemImage: "photo.on.rectangle") { picksPhotos = true }
                    if Self.hasCamera { Button("Appareil photo", systemImage: "camera") { takesPhoto = true } }
                    Button("Fichier", systemImage: "folder") { picksFiles = true }
                    if canPaste {
                        Button("Coller l'image", systemImage: "doc.on.clipboard") {
                            guard let data = UIPasteboard.general.image?.pngData() else { return }
                            read { [ChatUpload.image(data, name: String(localized: "Image collée"))] }
                        }
                    }
                }
            }
            Picker("Style de réponse", systemImage: "textformat", selection: $draft.options.style) {
                Text("Normal").tag(String?.none)
                ForEach(ChatStyle.allCases) { Text($0.name).tag(String?.some($0.rawValue)) }
            }
            .pickerStyle(.menu)
        }
        .font(.body.weight(.semibold)).foregroundStyle(.white).buttonStyle(IconButton(width: 36, height: 36, fill: .white.opacity(0.10)))
    }

    private var uploads: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                ForEach(draft.uploads) { upload in
                    Group {
                        if upload.kind == .image, let image = UIImage(data: upload.data) {
                            Image(uiImage: image).resizable().scaledToFill().frame(width: 64, height: 64)
                                .clipShape(.rect(cornerRadius: 14, style: .continuous)).accessibilityLabel(upload.name)
                        } else { DocumentChip(name: upload.name).frame(maxWidth: 220) }
                    }
                    .overlay(alignment: .topTrailing) {
                        Button("Retirer \(upload.name)", systemImage: "xmark") { draft.uploads.removeAll { $0.id == upload.id } }
                            .font(.caption2.weight(.bold)).foregroundStyle(.white)
                            .buttonStyle(IconButton(width: 24, height: 24, fill: Color(white: 0.25))).offset(x: 7, y: -7)
                    }
                }
                if isReading { ProgressView().frame(width: 64, height: 64) }
            }
            .padding(.top, 8).padding(.trailing, 12)
        }
    }

    /// Lit et réduit les pièces hors de l'écran : une photo pèse lourd.
    private func read(_ work: @escaping @Sendable () async -> [Result<ChatUpload, ChatUpload.Refusal>]) {
        isReading = true
        Task {
            let results = await Task.detached(priority: .userInitiated, operation: work).value
            draft.add(results)
            isReading = false
        }
    }

    private func load(_ picked: [PhotosPickerItem]) {
        photos = []
        let name = String(localized: "Photo")
        read {
            var out: [Result<ChatUpload, ChatUpload.Refusal>] = []
            for item in picked {
                if let data = try? await item.loadTransferable(type: Data.self) { out.append(ChatUpload.image(data, name: name)) } else {
                    out.append(.failure(.init(message: String(localized: "Une photo n'a pas pu être lue. Si elle est dans iCloud, vérifiez la connexion."))))
                }
            }
            return out
        }
    }

    // MARK: Réglages du message

    private var model: String { draft.options.engine.map { ClaudeWire.offered($0) } ?? ai.model }

    @ViewBuilder private var chips: some View {
        Menu {
            // Des cases plutôt qu'un sélecteur : lui seul ne met pas l'explication sous le nom.
            ForEach(ClaudeWire.models) { choice in
                Toggle(isOn: Binding { model == choice.id } set: { _ in draft.options.engine = choice.id }) {
                    Text(choice.name)
                    Text(choice.note)
                }
            }
        } label: {
            ChipLabel(title: ClaudeWire.name(model), icon: "cpu", isOn: false)
        }
        .accessibilityLabel("Modèle").accessibilityValue(ClaudeWire.name(model))
        if let style = draft.options.style.flatMap(ChatStyle.init) {
            chip(style.name, "textformat", isOn: true, hint: "Revenir au style normal") { draft.options.style = nil }
        }
        chip(String(localized: "Web"), "globe", isOn: draft.options.web, hint: "Chercher sur le Web") { draft.options.web.toggle() }
        chip(String(localized: "Réflexion"), "brain", isOn: draft.options.deep, hint: "Réponse plus réfléchie, plus lente") { draft.options.deep.toggle() }
        chip(String(localized: "Fichiers"), "doc.badge.gearshape", isOn: draft.options.files == true, hint: "Créer des fichiers Excel, Word, PowerPoint ou PDF, et calculer") {
            draft.options.files = draft.options.files == true ? nil : true
        }
        if !shelf.isEmpty {
            Menu {
                Picker("Documents", selection: $draft.options.library) {
                    Text("Aucun document").tag(String?.none)
                    Text("Toutes les bibliothèques").tag(String?.some("all"))
                    ForEach(shelf.libraries) { Text($0.name).tag(String?.some($0.id.uuidString)) }
                }
            } label: {
                ChipLabel(title: library ?? String(localized: "Documents"), icon: "books.vertical", isOn: library != nil)
            }
            .accessibilityLabel("Consulter vos documents").accessibilityValue(library ?? String(localized: "Aucun document"))
        }
    }

    private var library: String? {
        guard let chosen = draft.options.library else { return nil }
        return shelf.libraries.first { $0.id.uuidString == chosen }?.name ?? String(localized: "Mes documents")
    }

    private func chip(_ title: String, _ icon: String, isOn: Bool, hint: LocalizedStringKey, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { ChipLabel(title: title, icon: icon, isOn: isOn) }
            .buttonStyle(.plain).accessibilityLabel(hint).accessibilityAddTraits(isOn ? .isSelected : [])
    }

    // MARK: Dictée et envoi

    private var microphone: some View {
        Button(dictation.isOn ? "Arrêter la dictée" : "Dicter", systemImage: dictation.isOn ? "waveform" : "mic") {
            if dictation.isOn { dictation.stop() } else {
                isWriting = false
                dictation.start(after: draft.text) { draft.text = $0 }
            }
        }
        .font(.body.weight(.medium)).foregroundStyle(dictation.isOn ? Nacre.cyan : .white)
        .symbolEffect(.variableColor.iterative, isActive: dictation.isOn)
        .buttonStyle(IconButton(width: 36, height: 36))
        .overlay { if dictation.isOn { IridescentRim(radius: 18, period: 3.5).allowsHitTesting(false).accessibilityHidden(true) } }
    }

    private func round(_ icon: String, _ title: LocalizedStringKey, isOff: Bool = false, action: @escaping () -> Void) -> some View {
        Button(title, systemImage: icon, action: action)
            .font(.body.weight(.bold)).foregroundStyle(.black)
            .buttonStyle(IconButton(width: 36, height: 36, fill: .white.opacity(isOff ? 0.25 : 1))).disabled(isOff)
    }
}

private struct ChipLabel: View {
    let title: String
    let icon: String
    let isOn: Bool

    var body: some View {
        Label(title, systemImage: icon).font(.footnote.weight(.medium)).lineLimit(1)
            .foregroundStyle(isOn ? .white : Nacre.secondary)
            .padding(.horizontal, 12).frame(height: 34)
            .background(.white.opacity(isOn ? 0.12 : 0.05), in: .capsule)
            .overlay { if isOn { IridescentRim(radius: 17).allowsHitTesting(false).accessibilityHidden(true) } }
            .contentShape(.capsule)
    }
}

/// La dictée d'un message, transcrite par l'iPhone lui-même.
@MainActor
@Observable
final class Dictation {
    private(set) var isOn = false
    private(set) var problem: String?
    private let microphone = Microphone()
    private var job: Task<Void, Never>?

    /// Le micro ne sert qu'à une chose à la fois.
    var isAvailable: Bool { !Listening.shared.isOn && Rehearsal.shared.state == .off }

    func start(after text: String, _ write: @escaping (String) -> Void) {
        guard !isOn else { return }
        isOn = true
        problem = nil
        let before = text.isEmpty || text.last?.isWhitespace == true ? text : text + " "
        var settled = ""
        job = Task { [weak self, microphone] in
            do {
                try await microphone.start(onDownload: {}) { heard in
                    guard self?.isOn == true else { return }
                    let said = settled + heard.text.trimmingCharacters(in: .whitespacesAndNewlines)
                    if heard.isFinal { settled = said + " " }
                    write(before + said)
                } onEnd: { why in
                    self?.isOn = false
                    self?.problem = why
                }
            } catch {
                self?.isOn = false
                if !(error is CancellationError) { self?.problem = error.localizedDescription }
            }
        }
    }

    func stop() {
        guard isOn else { return }
        isOn = false
        job?.cancel()
        microphone.stop()
    }
}

/// L'appareil photo d'iOS.
private struct Camera: UIViewControllerRepresentable {
    @Environment(\.dismiss) private var dismiss
    let done: (Data?) -> Void

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.delegate = context.coordinator
        return picker
    }
    func updateUIViewController(_ picker: UIImagePickerController, context: Context) {}
    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let camera: Camera
        init(_ camera: Camera) { self.camera = camera }

        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            camera.done((info[.originalImage] as? UIImage)?.jpegData(compressionQuality: 0.9))
            camera.dismiss()
        }
        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { camera.dismiss() }
    }
}
