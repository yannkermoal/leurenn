import SwiftUI
import UniformTypeIdentifiers

/// Menu Partager d'une autre app : le texte ou l'adresse devient une idée, à relire avant de l'ajouter.
/// L'extension ne voit pas le dossier du carnet : elle dépose l'idée, l'app la range à sa prochaine ouverture.
final class ShareViewController: UIViewController {
    override func viewDidLoad() {
        super.viewDidLoad()
        let context = extensionContext
        let items = context?.inputItems.compactMap { $0 as? NSExtensionItem } ?? []
        let host = UIHostingController(rootView: ShareView(
            read: { await Self.text(of: items) },
            close: { context?.completeRequest(returningItems: nil) }
        ))
        host.overrideUserInterfaceStyle = .dark
        addChild(host)
        host.view.frame = view.bounds
        host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(host.view)
        host.didMove(toParent: self)
    }

    private static func text(of items: [NSExtensionItem]) async -> String {
        var texts: [String] = [], links: [String] = []
        for item in items {
            if let text = item.attributedContentText?.string { texts.append(text) }
            for provider in item.attachments ?? [] {
                if provider.hasItemConformingToTypeIdentifier(UTType.plainText.identifier) {
                    switch try? await provider.loadItem(forTypeIdentifier: UTType.plainText.identifier) {
                    case let text as String: texts.append(text)
                    case let data as Data: texts.append(String(decoding: data, as: UTF8.self))
                    case let file as URL: if let text = try? String(contentsOf: file, encoding: .utf8) { texts.append(text) }
                    default: break
                    }
                } else if provider.hasItemConformingToTypeIdentifier(UTType.url.identifier),
                          let url = try? await provider.loadItem(forTypeIdentifier: UTType.url.identifier) as? URL, !url.isFileURL {
                    links.append(url.absoluteString)
                }
            }
        }
        return IdeaInbox.compose(texts + links)
    }
}

private struct ShareView: View {
    let read: () async -> String
    let close: () -> Void
    @State private var text = ""
    @State private var failed = false

    var body: some View {
        NavigationStack {
            TextEditor(text: $text)
                .scrollContentBackground(.hidden)
                .padding(.horizontal, 16)
                .background(Nacre.ink)
                .navigationTitle("Nouvelle idée")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Annuler", action: close) }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Ajouter", action: add).disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
        }
        .tint(Nacre.glow)
        .task { text = await read() }
        .alert("L'idée n'a pas pu être ajoutée", isPresented: $failed) { Button("OK") {} }
    }

    private func add() {
        guard let inbox = IdeaInbox.group, (try? inbox.add(text)) != nil else { return failed = true }
        close()
    }
}
