import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Zone de saisie d'une discussion : du texte sur plusieurs lignes, des images collées ou glissées.
/// ↩ envoie, ⇧↩ va à la ligne.
struct ChatField: NSViewRepresentable {
    @Binding var text: String
    @Binding var height: CGFloat
    /// Change de valeur : le champ reprend le clavier, le curseur à la fin.
    let focus: Int
    let label: String
    let send: () -> Void
    let escape: () -> Bool
    let paste: (NSPasteboard) -> Bool

    static let minHeight: CGFloat = 22, maxHeight: CGFloat = 200

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let view = ChatInput()
        view.delegate = context.coordinator
        view.isRichText = false
        view.allowsUndo = true
        view.drawsBackground = false
        view.font = .systemFont(ofSize: 14)
        view.textColor = NSColor.white.withAlphaComponent(0.95)
        view.insertionPointColor = Nacre.spectrum[1]
        view.textContainerInset = .zero
        view.textContainer?.lineFragmentPadding = 0
        view.textContainer?.widthTracksTextView = true
        view.isVerticallyResizable = true
        view.autoresizingMask = [.width]
        view.isAutomaticQuoteSubstitutionEnabled = false
        view.isAutomaticDashSubstitutionEnabled = false
        view.setAccessibilityLabel(label)
        let scroll = NSScrollView()
        scroll.documentView = view
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.scrollerStyle = .overlay
        scroll.autohidesScrollers = true
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let view = scroll.documentView as? ChatInput else { return }
        context.coordinator.parent = self
        view.send = send
        view.escape = escape
        view.take = paste
        if view.string != text {
            view.string = text
            view.undoManager?.removeAllActions(withTarget: view)
            context.coordinator.measure(view)
        }
        if context.coordinator.focus != focus {
            context.coordinator.focus = focus
            DispatchQueue.main.async {
                view.window?.makeFirstResponder(view)
                view.setSelectedRange(NSRange(location: (view.string as NSString).length, length: 0))
                view.scrollRangeToVisible(view.selectedRange())
            }
        }
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: ChatField
        var focus = -1

        init(_ parent: ChatField) { self.parent = parent }

        func textDidChange(_ notification: Notification) {
            guard let view = notification.object as? NSTextView else { return }
            parent.text = view.string
            measure(view)
        }

        func measure(_ view: NSTextView) {
            guard let layout = view.layoutManager, let container = view.textContainer else { return }
            layout.ensureLayout(for: container)
            let needed = min(ChatField.maxHeight, max(ChatField.minHeight, ceil(layout.usedRect(for: container).height)))
            guard needed != parent.height else { return }
            DispatchQueue.main.async { self.parent.height = needed }
        }
    }
}

private final class ChatInput: NSTextView {
    var send: () -> Void = {}
    var escape: () -> Bool = { false }
    /// Vrai si le presse-papiers portait des images ou des fichiers, joints au message.
    var take: (NSPasteboard) -> Bool = { _ in false }

    override func keyDown(with event: NSEvent) {
        let flags = event.modifierFlags.intersection([.shift, .option, .control, .command])
        // Pendant une saisie composée (accents, japonais), ↩ valide la composition.
        if event.keyCode == 36 || event.keyCode == 76, !hasMarkedText() {
            if flags.isEmpty || flags == .command { send(); return }
            if flags == .shift { insertNewline(nil); return }
        }
        if event.keyCode == 53, escape() { return }
        super.keyDown(with: event)
    }

    override func paste(_ sender: Any?) {
        if take(.general) { return }
        pasteAsPlainText(sender)
    }

    override var readablePasteboardTypes: [NSPasteboard.PasteboardType] { super.readablePasteboardTypes + [.png, .tiff, .fileURL] }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        ChatDrop.accepts(sender.draggingPasteboard) ? .copy : super.draggingEntered(sender)
    }
    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        ChatDrop.accepts(sender.draggingPasteboard) ? .copy : super.draggingUpdated(sender)
    }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        ChatDrop.accepts(sender.draggingPasteboard) && take(sender.draggingPasteboard) || super.performDragOperation(sender)
    }
}

/// Ce qu'un presse-papiers ou un glisser apporte à un message.
enum ChatDrop {
    static func files(_ board: NSPasteboard) -> [URL] {
        board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
    }

    static func accepts(_ board: NSPasteboard) -> Bool { !files(board).isEmpty || pictureOnly(board) }

    /// Une image sans texte : un tableur ou un traitement de texte copie les deux, et c'est alors le texte qu'on veut.
    private static func pictureOnly(_ board: NSPasteboard) -> Bool {
        let types = board.types ?? []
        return (types.contains(.png) || types.contains(.tiff)) && !types.contains(.string)
    }

    static func picture(_ board: NSPasteboard) -> CGImage? {
        guard pictureOnly(board), let data = board.data(forType: .png) ?? board.data(forType: .tiff),
              let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }
}

/// La zone de saisie complète : pièces jointes, texte, choix du modèle et de ce que l'IA peut consulter.
struct ChatComposer: View {
    @ObservedObject var model: ChatModel
    @ViewState private var height: CGFloat = ChatField.minHeight

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 24, style: .continuous)
        VStack(alignment: .leading, spacing: 10) {
            if model.editing != nil {
                HStack(spacing: 8) {
                    Image(systemName: "pencil").font(.system(size: 11, weight: .semibold))
                    Text("Correction de votre dernier message : sa réponse sera refaite.").font(.system(size: 12))
                    Spacer()
                    ChatTool(icon: "xmark", help: String(localized: "Annuler la correction")) { model.cancelEditing() }
                }
                .foregroundStyle(.secondary)
            }
            if !model.uploads.isEmpty || model.reading > 0 { uploads }
            ZStack(alignment: .topLeading) {
                if model.draft.isEmpty {
                    Text(model.placeholder).font(.system(size: 14)).foregroundStyle(Color.white.opacity(0.38)).allowsHitTesting(false).accessibilityHidden(true)
                }
                ChatField(text: $model.draft, height: $height, focus: model.focus, label: String(localized: "Votre message"),
                          send: { model.send() }, escape: { model.escape() }, paste: { model.take($0) })
                    .frame(height: height)
            }
            .padding(.horizontal, 4)
            HStack(spacing: 6) {
                Menu {
                    Button { model.chooseFiles() } label: { Label("Image ou document…", systemImage: "paperclip") }
                    Button { model.capture() } label: { Label("Capturer une zone de l'écran", systemImage: "camera.viewfinder") }
                    Button { model.pasteClipboard() } label: { Label("Coller l'image du presse-papiers", systemImage: "doc.on.clipboard") }
                } label: { chip("plus", nil, on: false) }
                .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize().named("Joindre une image ou un document")
                if model.engine?.maker == .claude {
                    toggle("globe", String(localized: "Web"), model.options.web, String(localized: "L'IA peut chercher sur le Web (environ 1 centime par recherche)")) { model.options.web.toggle() }
                    toggle("brain", String(localized: "Réfléchir"), model.options.deep, String(localized: "L'IA prend le temps de réfléchir : plus lent, plus cher, meilleur sur un sujet difficile")) { model.options.deep.toggle() }
                }
                if !LibraryStore.shared.enabled.isEmpty { libraryMenu }
                Spacer(minLength: 6)
                engineMenu
                if model.answering {
                    round("stop.fill", String(localized: "Arrêter la réponse"), true) { model.stop() }
                } else {
                    round("arrow.up", String(localized: "Envoyer"), model.canSend) { model.send() }
                }
            }
        }
        .padding(.horizontal, 14).padding(.top, 14).padding(.bottom, 10)
        .background(shape.fill(Color.white.opacity(0.06)))
        .overlay(shape.inset(by: 0.5).stroke(LinearGradient(colors: [.white.opacity(0.2), .white.opacity(0.06)], startPoint: .top, endPoint: .bottom), lineWidth: 1))
        .overlay(IridescentRim(shape: shape, strength: model.answering || model.dropping ? Nacre.full : 0, period: Nacre.livePeriod))
    }

    private var uploads: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 10) {
                ForEach(model.uploads) { upload in
                    Group {
                        if let preview = upload.preview {
                            Image(nsImage: preview).resizable().interpolation(.high).aspectRatio(contentMode: .fill)
                                .frame(width: 72, height: 72).clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        } else {
                            ChatDocumentChip(name: upload.name)
                        }
                    }
                    .overlay(alignment: .topTrailing) {
                        Button { model.uploads.removeAll { $0.id == upload.id } } label: {
                            Image(systemName: "xmark").font(.system(size: 9, weight: .bold)).foregroundStyle(.white)
                                .frame(width: 18, height: 18).background(Circle().fill(Color.black.opacity(0.75)))
                                .overlay(Circle().strokeBorder(Color.white.opacity(0.3)))
                        }
                        .buttonStyle(.plain).offset(x: 6, y: -6).named(String(localized: "Retirer « \(upload.name) »"))
                    }
                    .accessibilityElement(children: .contain).accessibilityLabel(upload.name)
                }
                if model.reading > 0 { ProgressView().controlSize(.small).frame(width: 40, height: 72) }
            }
            .padding(.top, 7).padding(.trailing, 8)
        }
        .scrollIndicators(.never)
    }

    private var libraryMenu: some View {
        let libraries = LibraryStore.shared.enabled, chosen = model.options.library
        let name = chosen == nil ? String(localized: "Documents") : chosen == "all" ? String(localized: "Mes documents")
            : libraries.first { $0.id.uuidString == chosen }?.name ?? String(localized: "Documents")
        return Menu {
            Picker("", selection: $model.options.library) {
                Text("Sans mes documents").tag(String?.none)
                Text("Toutes mes bibliothèques").tag(String?.some("all"))
                ForEach(libraries) { Text($0.name).tag(String?.some($0.id.uuidString)) }
            }
            .pickerStyle(.inline).labelsHidden()
        } label: { chip("books.vertical", name, on: chosen != nil) }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
        .named(String(localized: "Documents consultés : les passages utiles partent avec votre message"))
    }

    private var engineMenu: some View {
        Menu {
            ForEach(ChatEngine.all) { engine in
                Button { model.options.engine = engine.id } label: {
                    if engine == model.engine { Image(systemName: "checkmark") }
                    Text(engine.name + (engine.note.isEmpty ? "" : " — " + engine.note))
                }
            }
            Divider()
            Button("Réglages de l'IA…") { SettingsWindowController.shared.show(.ai) }
        } label: {
            HStack(spacing: 5) {
                Text(model.engine?.name ?? String(localized: "Aucune IA")).font(.system(size: 12, weight: .medium)).lineLimit(1)
                Image(systemName: "chevron.down").font(.system(size: 8.5, weight: .bold)).opacity(0.6)
            }
            .foregroundStyle(Color.white.opacity(0.75)).padding(.horizontal, 10).frame(height: 30).contentShape(Capsule())
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize().nacreHover(Capsule()).named("Modèle qui répond")
    }

    private func toggle(_ icon: String, _ title: String, _ on: Bool, _ help: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { chip(icon, title, on: on) }.buttonStyle(.plain).help(help)
            .accessibilityLabel(title).accessibilityHint(help).accessibilityAddTraits(on ? .isSelected : [])
    }

    private func chip(_ icon: String, _ title: String?, on: Bool) -> some View {
        HStack(spacing: 5) {
            Image(systemName: icon).font(.system(size: title == nil ? 14 : 11.5, weight: .semibold))
            if let title { Text(title).font(.system(size: 12, weight: .medium)).lineLimit(1) }
        }
        .foregroundStyle(on ? Nacre.cyan : Color.white.opacity(0.7))
        .padding(.horizontal, title == nil ? 0 : 11).frame(width: title == nil ? 30 : nil, height: 30)
        .background(Capsule().fill(on ? Nacre.cyan.opacity(0.13) : Color.white.opacity(0.06)))
        .contentShape(Capsule())
    }

    private func round(_ icon: String, _ help: String, _ on: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 13, weight: .bold)).foregroundStyle(on ? Color.black : Color.white.opacity(0.4))
                .frame(width: 32, height: 32).background(Circle().fill(on ? Color.white.opacity(0.95) : Color.white.opacity(0.1))).contentShape(Circle())
        }
        .buttonStyle(.plain).disabled(!on).named(help)
    }
}

struct ChatDocumentChip: View {
    let name: String
    var body: some View {
        HStack(spacing: 9) {
            Image(systemName: "doc.text.fill").font(.system(size: 16)).foregroundStyle(Nacre.cyan)
            Text(name.count > 32 ? name.prefix(18) + "…" + name.suffix(12) : name).font(.system(size: 12.5, weight: .medium)).lineLimit(1).fixedSize()
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.white.opacity(0.08)))
    }
}
