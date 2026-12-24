import SwiftUI
import WebKit

extension EnvironmentValues {
    /// La discussion affichée : une création y retrouve ses versions précédentes.
    @Entry var talkID: UUID?
}

/// Une création dans une réponse : un appui l'ouvre en grand.
struct CreationCard: View {
    let creation: Creation
    @State private var isOpen = false

    var body: some View {
        Button { isOpen = true } label: {
            HStack(spacing: 14) {
                Image(systemName: creation.icon).font(.title3).foregroundStyle(Nacre.cyan)
                    .frame(width: 46, height: 46).background(.white.opacity(0.06), in: .rect(cornerRadius: 13, style: .continuous))
                VStack(alignment: .leading, spacing: 3) {
                    Text(creation.title).font(.body.weight(.semibold)).lineLimit(2).multilineTextAlignment(.leading)
                    Text(creation.kindName).font(.footnote).foregroundStyle(Nacre.secondary)
                }
                Spacer(minLength: 4)
                Image(systemName: "arrow.up.left.and.arrow.down.right").font(.footnote.weight(.semibold)).foregroundStyle(Nacre.secondary)
            }
            .padding(12).frame(maxWidth: .infinity, alignment: .leading).card(radius: 20).contentShape(.rect(cornerRadius: 20))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Ouvrir \(creation.title), \(creation.kindName)")
        .fullScreenCover(isPresented: $isOpen) { CreationView(creation: creation) }
    }
}

/// Une création qui s'écrit.
struct CreationPending: View {
    let lines: Int

    var body: some View {
        HStack(spacing: 14) {
            ProgressView().frame(width: 46, height: 46)
            VStack(alignment: .leading, spacing: 3) {
                Text("Création en cours…").font(.body.weight(.semibold))
                Text(lines > 1 ? "\(lines) lignes" : "1 ligne").font(.footnote).foregroundStyle(Nacre.secondary).monospacedDigit().contentTransition(.numericText())
            }
            Spacer(minLength: 0)
        }
        .padding(12).card(active: true, radius: 20)
        .accessibilityElement(children: .combine)
    }
}

/// Une création en grand : la page qui fonctionne, son code, ses versions.
struct CreationView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.talkID) private var talk
    @Environment(Talks.self) private var talks
    @Environment(Notebook.self) private var notebook
    let creation: Creation

    @State private var versions: [Creation] = []
    @State private var place = 0
    @State private var showsCode = false
    @State private var file: URL?
    @State private var isKept = false

    private var shown: Creation { versions.indices.contains(place) ? versions[place] : creation }

    var body: some View {
        NavigationStack {
            Group {
                if showsCode { code } else if shown.kind == .document { document } else { WebPane(html: shown.page).ignoresSafeArea(edges: .bottom) }
            }
            .background(Nacre.ink)
            .navigationTitle(shown.title).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { Button("Fermer", systemImage: "xmark") { dismiss() } }
                ToolbarItem(placement: .topBarTrailing) {
                    Menu("Autres actions", systemImage: "ellipsis") {
                        if let file { ShareLink(item: file) }
                        Button(shown.kind == .document ? "Copier le texte" : "Copier le code", systemImage: "doc.on.doc") { UIPasteboard.general.string = shown.code }
                        if shown.kind == .document {
                            Button("Garder en post-it", systemImage: "note.text.badge.plus") {
                                _ = notebook.add(text: shown.code)
                                isKept.toggle()
                            }
                        }
                    }
                }
                ToolbarItemGroup(placement: .bottomBar) {
                    Picker("Affichage", selection: $showsCode) {
                        Text("Aperçu").tag(false)
                        Text(shown.kind == .document ? "Texte" : "Code").tag(true)
                    }
                    .pickerStyle(.segmented).fixedSize()
                    if versions.count > 1 {
                        Spacer()
                        Button("Version précédente", systemImage: "chevron.left") { place -= 1 }.disabled(place == 0)
                        Text("Version \(place + 1) sur \(versions.count)").font(.footnote.weight(.medium)).monospacedDigit().fixedSize()
                        Button("Version suivante", systemImage: "chevron.right") { place += 1 }.disabled(place == versions.count - 1)
                    }
                }
            }
        }
        .sensoryFeedback(.success, trigger: isKept)
        .task {
            versions = Creation.versions(of: creation, in: talks.talk(talk)?.messages ?? [])
            place = versions.firstIndex(of: creation) ?? 0
        }
        .task(id: shown) { file = try? shown.file() }
    }

    private var code: some View {
        ScrollView([.vertical, .horizontal]) {
            Text(CodePaint.paint(shown.code, language: shown.fileExtension)).font(.footnote.monospaced()).lineSpacing(3)
                .textSelection(.enabled).fixedSize().padding(18)
        }
        .defaultScrollAnchor(.topLeading)
    }

    private var document: some View {
        ScrollView { AnswerBlocks(raw: shown.code, opensCreations: false).padding(20) }
    }
}

/// La page d'une création, coupée du réseau : elle ne peut rien charger ni rien envoyer. Un lien touché s'ouvre dans Safari.
private struct WebPane: UIViewRepresentable {
    let html: String

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> WKWebView {
        let setup = WKWebViewConfiguration()
        setup.websiteDataStore = .nonPersistent()
        setup.allowsInlineMediaPlayback = true
        let view = WKWebView(frame: .zero, configuration: setup)
        view.navigationDelegate = context.coordinator
        view.uiDelegate = context.coordinator
        view.isOpaque = false
        view.backgroundColor = .clear
        return view
    }

    func updateUIView(_ view: WKWebView, context: Context) {
        guard context.coordinator.html != html else { return }
        context.coordinator.html = html
        let html = html
        Task {
            // Sans la règle qui coupe le réseau, la page ne s'ouvre pas.
            guard let wall = await Self.wall(), context.coordinator.html == html else { return }
            view.configuration.userContentController.removeAllContentRuleLists()
            view.configuration.userContentController.add(wall)
            view.loadHTMLString(html, baseURL: nil)
        }
    }

    private static func wall() async -> WKContentRuleList? {
        // Ce langage de filtres ne connaît pas le « ou » : une règle par protocole.
        let rule = "[" + ["https?", "wss?", "ftp", "file"].map { #"{"trigger":{"url-filter":"^\#($0):"},"action":{"type":"block"}}"# }.joined(separator: ",") + "]"
        return try? await WKContentRuleListStore.default().compileContentRuleList(forIdentifier: "leurenn-hors-ligne", encodedContentRuleList: rule)
    }

    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate {
        var html: String?

        func webView(_ view: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
            guard let url = action.request.url, let scheme = url.scheme?.lowercased() else { return .cancel }
            if ["about", "data", "blob"].contains(scheme) { return .allow }
            if action.navigationType == .linkActivated, ["http", "https"].contains(scheme) { await UIApplication.shared.open(url) }
            return .cancel
        }

        // Un jeu annonce souvent la fin d'une partie de cette façon.
        func webView(_ view: WKWebView, runJavaScriptAlertPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo) async {
            await withCheckedContinuation { done in
                let alert = UIAlertController(title: nil, message: message, preferredStyle: .alert)
                alert.addAction(UIAlertAction(title: "OK", style: .default) { _ in done.resume() })
                guard var host = view.window?.rootViewController else { return done.resume() }
                while let next = host.presentedViewController { host = next }
                if host is UIAlertController { done.resume() } else { host.present(alert, animated: true) }
            }
        }
    }
}
