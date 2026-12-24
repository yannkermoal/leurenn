import SwiftUI

struct RootView: View {
    @Environment(Stage.self) private var stage
    @Environment(Notebook.self) private var notebook
    @Environment(Vault.self) private var vault
    @Environment(Listening.self) private var listening
    @Environment(Rehearsal.self) private var rehearsal
    @Environment(Shelf.self) private var shelf
    @Environment(PhoneAI.self) private var ai
    @Environment(Router.self) private var router
    @Environment(\.scenePhase) private var phase

    var body: some View {
        @Bindable var stage = stage
        @Bindable var router = router
        TabView(selection: $router.screen) {
            Tab("Accueil", systemImage: "house", value: Router.Screen.home) { HomeView() }
            Tab("Écoute", systemImage: "ear", value: Router.Screen.listen) { ListenView() }
            Tab("Demander", systemImage: "sparkle.magnifyingglass", value: Router.Screen.ask) { AskTab() }
            Tab("Documents", systemImage: "books.vertical", value: Router.Screen.documents) { DocumentsView() }
            Tab("Tâches", systemImage: "checklist", value: Router.Screen.tasks) { TasksView() }
                .badge(notebook.due.late + notebook.due.today)
        }
        .modifier(StageBar(isShown: stage.source != nil))
        // Ici et sur chaque écran qui recouvre tout : sinon l'écran externe montrerait l'iPhone, notes comprises.
        .modifier(ExternalDisplay())
        .fullScreenCover(isPresented: $stage.isOpen) { StageView().modifier(ExternalDisplay()) }
        .alert("Carnet", isPresented: Binding { notebook.problem != nil } set: { if !$0 { notebook.problem = nil } }) {
            Button("OK") {}
        } message: {
            Text(notebook.problem ?? "")
        }
        .onChange(of: phase, initial: true) { _, phase in
            stage.setActive(phase == .active)
            Task {
                if phase == .active { await notebook.load() } else { await notebook.flush() }
            }
            if phase == .active {
                Task {
                    await shelf.load()
                    vault.deliver()
                    shelf.learn()
                }
            }
            if phase == .background {
                listening.suspend()
                // iOS coupe le micro : le bilan s'arrête là, plutôt que de se perdre.
                rehearsal.stop()
            }
        }
        // L'écran s'éteindrait sur scène ou en pleine réunion, et le micro avec.
        .onChange(of: stage.isOpen || listening.isOn || rehearsal.state != .off || VoiceTalk.shared.isOn, initial: true) { _, isBusy in
            UIApplication.shared.isIdleTimerDisabled = isBusy
        }
        // La répétition suit les diapos, scène réduite comprise.
        .onChange(of: stage.page?.index) { if let page = stage.page { rehearsal.mark(page.index - 1, page.title) } }
        .sheet(item: Binding { stage.isOpen ? nil : rehearsal.report } set: { rehearsal.report = $0 }) { RehearsalReport(report: $0) }
        // De retour près du Mac : les questions en attente partent.
        .onChange(of: stage.link) { _, link in if link == .live { vault.deliver() } }
        // Une clé ajoutée : ce qui attendait le Mac trouve sa réponse ici.
        .onChange(of: ai.hasKey) { vault.deliver() }
        // Une bibliothèque change sur le Mac : la copie de l'iPhone suit.
        .onChange(of: shelf.libraries, initial: true) { vault.adopt(shelf.libraries) }
        .onChange(of: stage.link == .live ? stage.mac?.shelf : nil, initial: true) { _, revision in
            if revision != nil { Task { await shelf.sync() } }
        }
        // Une tâche change, ici ou sur le Mac : son rappel suit.
        .onChange(of: notebook.isLoaded ? notebook.tasks : nil, initial: true) { remind() }
        .onChange(of: router.screen) { if router.screen == .tasks { remind() } }
        // Un post-it change ici ou sur le Mac : l'autre suit.
        .onChange(of: Carnet(mac: stage.link == .live ? stage.mac?.notebook : nil, phone: notebook.revision), initial: true) { _, now in
            if now.mac != nil { Task { await MacSync.shared.run(notebook) } }
        }
    }

    /// Le rappel a besoin d'une autorisation : elle n'est demandée que dans l'onglet des tâches, devant celle qui a une heure.
    private func remind() { Task { await TaskAlarms.shared.refresh(notebook, asks: router.screen == .tasks) } }
}

/// Où en sont les deux carnets.
private struct Carnet: Equatable {
    var mac: Int?
    var phone: Int
}

/// La présentation en cours, au-dessus de la barre d'onglets : un appui rouvre la scène.
private struct StageBar: ViewModifier {
    let isShown: Bool

    func body(content: Content) -> some View {
        if #available(iOS 26.1, *) {
            content.tabViewBottomAccessory(isEnabled: isShown) { StageBarContent() }
        } else if isShown {
            content.tabViewBottomAccessory { StageBarContent() }
        } else {
            content
        }
    }
}

private struct StageBarContent: View {
    @Environment(Stage.self) private var stage

    var body: some View {
        HStack(spacing: 12) {
            Button { stage.isOpen = true } label: {
                HStack(spacing: 10) {
                    Image(systemName: "play.rectangle.fill").foregroundStyle(Nacre.glow)
                    Text(stage.page?.title ?? stage.sourceName).lineLimit(1)
                    Spacer(minLength: 0)
                    if let page = stage.page { Text("\(page.index) sur \(page.count)").foregroundStyle(Nacre.secondary).monospacedDigit() }
                }
                .contentShape(.rect)
            }
            .accessibilityLabel("Revenir à la scène")
            Button { Task { await stage.step(true) } } label: { Image(systemName: "forward.fill").frame(width: 34, height: 34).contentShape(.rect) }
                .accessibilityLabel("Diapo suivante")
        }
        .font(.subheadline.weight(.medium))
        .buttonStyle(.plain)
        .padding(.horizontal, 16)
    }
}
