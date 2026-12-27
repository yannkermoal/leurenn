import AppKit
import ServiceManagement
import SwiftUI

// MARK: - Rubriques

/// Rubriques de la fenêtre de réglages, comme dans les Réglages Système.
enum SettingsPane: String, CaseIterable, Identifiable {
    case general, shortcuts, launcher, libraries, ai, clipboard, updates
    case keys, cursor, drawing, effects
    case notes, dictation, meetings
    case tracking, focus, categories, projects, privacy

    var id: String { rawValue }

    var title: String {
        switch self {
        case .general: return String(localized: "Général")
        case .shortcuts: return String(localized: "Raccourcis")
        case .updates: return String(localized: "Mises à jour")
        case .launcher: return String(localized: "Lanceur")
        case .libraries: return String(localized: "Bibliothèques")
        case .ai: return String(localized: "IA")
        case .clipboard: return String(localized: "Presse-papiers")
        case .keys: return String(localized: "Touches")
        case .cursor: return String(localized: "Curseur et clics")
        case .drawing: return String(localized: "Dessin")
        case .effects: return String(localized: "Projecteur, loupe, minuteur")
        case .notes: return String(localized: "Post-it et tâches")
        case .dictation: return String(localized: "Dictée")
        case .meetings: return String(localized: "Réunions")
        case .tracking: return String(localized: "Suivi du temps")
        case .focus: return String(localized: "Concentration et pauses")
        case .categories: return String(localized: "Catégories")
        case .projects: return String(localized: "Projets et facturation")
        case .privacy: return String(localized: "Confidentialité et données")
        }
    }

    var subtitle: String {
        switch self {
        case .general: return String(localized: "Démarrage, raccourcis et dossier de vos notes.")
        case .shortcuts: return String(localized: "Changez les raccourcis de l'app, ou désactivez ceux dont vous ne vous servez pas.")
        case .updates: return String(localized: "Leurenn se tient à jour tout seul et vous montre les nouveautés.")
        case .launcher: return String(localized: "Ouvrez les apps, lancez les commandes et calculez, au clavier, comme avec Raycast.")
        case .ai: return String(localized: "Modèles locaux ou en ligne : réponses rédigées avec leurs sources et recherche par le sens. Tout est facultatif : sans clé ni modèle réglé, rien ne part.")
        case .libraries: return String(localized: "Vos dossiers de cours, de documentation ou de notes, consultables depuis le lanceur. L'index reste sur ce Mac.")
        case .clipboard: return String(localized: "Retrouvez tout ce que vous avez copié : texte, liens, images et fichiers.")
        case .keys: return String(localized: "Les touches tapées, affichées à l'écran pendant une présentation.")
        case .cursor: return String(localized: "Un halo autour du curseur et les clics bien visibles.")
        case .drawing: return String(localized: "Le comportement des dessins sur l'écran.")
        case .effects: return String(localized: "Les outils pour guider le regard du public.")
        case .notes: return String(localized: "Où sont enregistrés vos post-it et votre liste de tâches.")
        case .dictation: return String(localized: "Maintenez un raccourci, parlez, relâchez : le texte est collé là où vous écrivez.")
        case .meetings: return String(localized: "Enregistrez et transcrivez vos appels, avec un compte rendu résumé.")
        case .tracking: return String(localized: "Ce qui est compté dans Ma journée, et quand.")
        case .focus: return String(localized: "Sessions de concentration, pauses et écran anti-distraction.")
        case .categories: return String(localized: "Ce qui compte comme travail ou comme distraction.")
        case .projects: return String(localized: "Le temps passé par projet et client, prêt à facturer.")
        case .privacy: return String(localized: "Ce qui est enregistré, où, et comment l'effacer.")
        }
    }

    var icon: String {
        switch self {
        case .general: return "gearshape.fill"
        case .shortcuts: return "command"
        case .updates: return "arrow.down.circle.fill"
        case .launcher: return "magnifyingglass"
        case .libraries: return "books.vertical.fill"
        case .ai: return "sparkles"
        case .clipboard: return "doc.on.clipboard.fill"
        case .keys: return "keyboard.fill"
        case .cursor: return "cursorarrow.rays"
        case .drawing: return "pencil.tip"
        case .effects: return "flashlight.on.fill"
        case .notes: return "note.text"
        case .dictation: return "waveform"
        case .meetings: return "record.circle"
        case .tracking: return "clock.fill"
        case .focus: return "scope"
        case .categories: return "square.grid.2x2.fill"
        case .projects: return "briefcase.fill"
        case .privacy: return "hand.raised.fill"
        }
    }

    var color: Color {
        switch self {
        case .general: return .gray
        case .shortcuts: return .mint
        case .updates: return .blue
        case .launcher: return .pink
        case .libraries: return .green
        case .ai: return .orange
        case .clipboard: return .orange
        case .keys: return .indigo
        case .cursor: return .cyan
        case .drawing: return brandColor
        case .effects: return .orange
        case .notes: return .yellow
        case .dictation: return .purple
        case .meetings: return .red
        case .tracking: return .blue
        case .focus: return .indigo
        case .categories: return .teal
        case .projects: return .green
        case .privacy: return .gray
        }
    }

    static let groups: [(title: String, panes: [SettingsPane])] = [
        ("Leurenn", [.general, .shortcuts, .launcher, .libraries, .ai, .clipboard, .updates]),
        (String(localized: "Présentation"), [.keys, .cursor, .drawing, .effects]),
        (String(localized: "Notes et voix"), [.notes, .dictation, .meetings]),
        (String(localized: "Temps et concentration"), [.tracking, .focus, .categories, .projects, .privacy]),
    ]
}

// MARK: - Fenêtre

final class SettingsModel: ObservableObject {
    @Published var pane: SettingsPane? = .general
    /// Section à montrer dans la rubrique (choisie dans la recherche), puis entourée un instant.
    @Published var anchor: String?

    func open(_ found: SettingsSearch.Result) {
        pane = found.pane
        anchor = found.section
    }
    @Published var query = ""
    @Published private(set) var version = 0
    /// Apps et sites des 30 derniers jours (catégories, exclusions), calculés à l'ouverture de la rubrique.
    @Published private(set) var recent: [UsageItem] = []
    private var observers: [Any] = []

    init() {
        for name in [Notification.Name.settingsChanged, .dictationChanged, .updateStateChanged] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) {
                [weak self] _ in self?.version += 1
            })
        }
    }

    func loadRecent() {
        let tracker = ActivityTracker.shared
        let segments = PeriodStats.lastDays(30, today: tracker.log, todaySegments: tracker.segments)
        var items: [String: UsageItem] = [:]
        for seg in segments { items[seg.key.id, default: UsageItem(key: seg.key, time: 0)].time += seg.duration }
        recent = Array(items.values.sorted { $0.time > $1.time }.prefix(60))
    }
}

final class SettingsWindowController: NSObject, NSWindowDelegate {
    static let shared = SettingsWindowController()
    private var window: NSWindow?
    let model = SettingsModel()

    func show(_ pane: SettingsPane? = nil) {
        if let pane { model.pane = pane }
        if window == nil {
            let w = FrontPanel(contentRect: NSRect(x: 0, y: 0, width: 900, height: 640),
                               styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView])
            w.title = String(localized: "Réglages de Leurenn")
            w.titlebarAppearsTransparent = true
            w.titleVisibility = .hidden
            w.isMovableByWindowBackground = true
            w.isReleasedWhenClosed = false
            w.minSize = NSSize(width: 760, height: 500)
            // Style Nacre noire : verre fumé derrière toute la fenêtre.
            w.appearance = NSAppearance(named: .darkAqua)
            let backdrop = NSVisualEffectView()
            backdrop.material = .underWindowBackground
            backdrop.blendingMode = .behindWindow
            backdrop.state = .active
            let hosting = NSHostingView(rootView: SettingsRootView(model: model))
            hosting.translatesAutoresizingMaskIntoConstraints = false
            backdrop.addSubview(hosting)
            NSLayoutConstraint.activate([
                hosting.leadingAnchor.constraint(equalTo: backdrop.leadingAnchor),
                hosting.trailingAnchor.constraint(equalTo: backdrop.trailingAnchor),
                hosting.topAnchor.constraint(equalTo: backdrop.topAnchor),
                hosting.bottomAnchor.constraint(equalTo: backdrop.bottomAnchor),
            ])
            w.contentView = backdrop
            w.setFrameAutosaveName("TouchPresentSettings")
            if !w.setFrameUsingName("TouchPresentSettings") { w.center() }
            w.delegate = self
            window = w
        }
        AppFront.show(window)
    }
}

struct SettingsRootView: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        HStack(spacing: 0) {
            SettingsSidebar(model: model)
                .frame(width: 246)
            Group {
                if let pane = model.pane {
                    SettingsDetail(model: model, pane: pane).id(pane)
                } else {
                    Text("Choisissez une rubrique").foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(Nacre.smokeFillColor)
        .tint(brandColor)
        .environment(\.colorScheme, .dark)
        .ignoresSafeArea()
    }
}

/// Barre latérale : recherche, groupes et rubriques en capsules ; la rubrique choisie s'allume.
private struct SettingsSidebar: View {
    @ObservedObject var model: SettingsModel

    private var found: [SettingsSearch.Result] { SettingsSearch.results(model.query) }

    private var groups: [(title: String, panes: [SettingsPane])] {
        let q = Fuzzy.fold(model.query.trimmingCharacters(in: .whitespaces))
        guard !q.isEmpty else { return SettingsPane.groups }
        return SettingsPane.groups.compactMap { group in
            let panes = group.panes.filter { SettingsSearch.matches(q, $0.title + " " + $0.subtitle) }
            return panes.isEmpty ? nil : (group.title, panes)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Réglages").font(Nacre.display(24)).padding(.leading, 10)
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
                TextField("Rechercher un réglage", text: $model.query).textFieldStyle(.plain).font(.system(size: 13))
                    .onSubmit {
                        if let first = found.first { model.open(first) } else if let pane = groups.first?.panes.first { model.pane = pane }
                    }
                if !model.query.isEmpty {
                    Button { model.query = "" } label: { Image(systemName: "xmark.circle.fill").font(.system(size: 12)).foregroundStyle(.secondary) }
                        .buttonStyle(.plain).named("Effacer la recherche")
                }
            }
            .padding(.horizontal, 12)
            .frame(height: 34)
            .background(Capsule().fill(Color.white.opacity(0.07)))
            ScrollView {
                VStack(alignment: .leading, spacing: 3) {
                    if !found.isEmpty {
                        Text(String(localized: "Réglages trouvés").uppercased())
                            .font(.system(size: 10.5, weight: .semibold)).tracking(0.6)
                            .foregroundStyle(.secondary)
                            .padding(.leading, 12).padding(.top, 14).padding(.bottom, 4)
                        ForEach(found) { option in
                            Button { model.open(option) } label: {
                                HStack(spacing: 10) {
                                    PaneIcon(pane: option.pane, size: 26)
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(option.label).font(.system(size: 12.5)).lineLimit(2).multilineTextAlignment(.leading)
                                        Text(option.pane.title).font(.system(size: 10.5)).foregroundStyle(.secondary).lineLimit(1)
                                    }
                                    Spacer(minLength: 0)
                                }
                                .padding(.horizontal, 6).padding(.vertical, 5)
                                .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                                .nacreHover(RoundedRectangle(cornerRadius: 14, style: .continuous))
                            }
                            .buttonStyle(.plain)
                        }
                    } else if !model.query.trimmingCharacters(in: .whitespaces).isEmpty, groups.isEmpty {
                        Text("Aucun réglage ne correspond.").font(.system(size: 12)).foregroundStyle(.secondary).padding(12)
                    }
                    ForEach(groups, id: \.title) { group in
                        Text(group.title.uppercased())
                            .font(.system(size: 10.5, weight: .semibold)).tracking(0.6)
                            .foregroundStyle(.secondary)
                            .padding(.leading, 12).padding(.top, 14).padding(.bottom, 4)
                        ForEach(group.panes) { pane in
                            Button { model.pane = pane } label: {
                                HStack(spacing: 10) {
                                    PaneIcon(pane: pane, size: 26)
                                    Text(pane.title).font(.system(size: 13.5, weight: model.pane == pane ? .semibold : .regular))
                                    Spacer(minLength: 0)
                                }
                                .padding(.horizontal, 6)
                                .frame(height: 38)
                                .contentShape(Capsule())
                                .nacreSelection(model.pane == pane)
                                .nacreHover(Capsule(), enabled: model.pane != pane)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .nacreChoice(model.pane.flatMap { SettingsPane.allCases.firstIndex(of: $0) } ?? 0)
                .padding(.bottom, 16)
            }
            .scrollIndicators(.never)
        }
        .padding(.horizontal, 12)
        .padding(.top, 46)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(Color.white.opacity(0.03))
        .overlay(alignment: .trailing) { Rectangle().fill(Color.white.opacity(0.07)).frame(width: 1) }
    }
}

/// Intensité du liseré irisé, avec un aperçu qui suit le curseur en direct.
/// Écrit directement la préférence : les vues en verre la suivent sans tout recharger.
private struct IrisSetting: View {
    @AppStorage(Nacre.intensityKey) private var intensity: Double = 1

    var body: some View {
        HStack(spacing: 12) {
            Text("Irisation")
            Slider(value: $intensity, in: 0...1)
            Capsule().fill(Nacre.smokeFillColor)
                .frame(width: 54, height: 24)
                .overlay(IridescentRim(shape: Capsule(), strength: Nacre.full))
        }
    }
}

/// Icône de rubrique : un galet de verre sombre, le symbole dans la couleur de la rubrique.
private struct PaneIcon: View {
    let pane: SettingsPane
    let size: CGFloat

    var body: some View {
        GlassIcon(symbol: pane.icon, color: pane.color, size: size)
    }
}

// MARK: - Cartes et contrôles du style Nacre noire

/// Dans ce fichier, `Section` désigne cette carte et non la section de formulaire du système.
private typealias Section = SettingsSection

/// Remplace la section de formulaire système : un titre discret, une carte arrondie dont chaque
/// élément est une ligne séparée par un filet, et une note en dessous.
struct SettingsSection<Content: View, Header: View, Footer: View>: View {
    let content: Content
    let header: Header
    let footer: Footer

    init(@ViewBuilder content: () -> Content, @ViewBuilder header: () -> Header, @ViewBuilder footer: () -> Footer) {
        self.content = content()
        self.header = header()
        self.footer = footer()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            header
                .font(.system(size: 11, weight: .semibold)).textCase(.uppercase).tracking(0.6)
                .foregroundStyle(.secondary)
                .padding(.leading, 18)
            SettingsCard { content }
            footer
                .font(.system(size: 11)).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 18)
        }
    }
}

extension Section where Header == EmptyView, Footer == EmptyView {
    init(@ViewBuilder content: () -> Content) {
        self.init(content: content, header: { EmptyView() }, footer: { EmptyView() })
    }
}

extension Section where Header == Text, Footer == EmptyView {
    init(_ title: LocalizedStringKey, @ViewBuilder content: () -> Content) {
        self.init(content: content, header: { Text(title) }, footer: { EmptyView() })
    }
}

extension Section where Header == Text, Footer == EmptyView {
    /// Titre déjà traduit : il contient un raccourci, qui peut changer.
    init(verbatim title: String, @ViewBuilder content: () -> Content) {
        self.init(content: content, header: { Text(verbatim: title) }, footer: { EmptyView() })
    }
}

extension Section where Footer == EmptyView {
    init(@ViewBuilder content: () -> Content, @ViewBuilder header: () -> Header) {
        self.init(content: content, header: header, footer: { EmptyView() })
    }
}

extension Section where Header == EmptyView {
    init(@ViewBuilder content: () -> Content, @ViewBuilder footer: () -> Footer) {
        self.init(content: content, header: { EmptyView() }, footer: footer)
    }
}

private struct SettingsCard<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 22, style: .continuous)
        Group {
            if #available(macOS 15.0, *) {
                VStack(alignment: .leading, spacing: 0) {
                    Group(subviews: content) { rows in
                        ForEach(rows) { row in
                            row
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 18).padding(.vertical, 11)
                                .overlay(alignment: .top) {
                                    if row.id != rows.first?.id {
                                        Rectangle().fill(Color.white.opacity(0.07)).frame(height: 1).padding(.leading, 18)
                                    }
                                }
                        }
                    }
                }
            } else {
                VStack(alignment: .leading, spacing: 14) { content }.padding(18)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(shape.fill(Color.white.opacity(0.055)))
        .overlay(shape.inset(by: 0.5).stroke(LinearGradient(colors: [.white.opacity(0.12), .white.opacity(0.03)],
                                                            startPoint: .top, endPoint: .bottom), lineWidth: 1)
            .allowsHitTesting(false))
    }
}

/// Interrupteur en capsule : violet de l'app quand il est activé.
private struct NacreSwitchStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 12) {
            configuration.label
            Spacer(minLength: 12)
            Button { withAnimation(.spring(response: 0.28, dampingFraction: 0.8)) { configuration.isOn.toggle() } } label: {
                ZStack(alignment: configuration.isOn ? .trailing : .leading) {
                    Capsule().fill(configuration.isOn ? AnyShapeStyle(brandColor.gradient) : AnyShapeStyle(Color.white.opacity(0.14)))
                    Circle().fill(Color.white).shadow(color: .black.opacity(0.3), radius: 2, y: 1).padding(2.5)
                }
                .frame(width: 40, height: 24)
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
        }
        // VoiceOver lit un interrupteur ordinaire : son nom, son état, et comment le changer.
        .accessibilityRepresentation { Toggle(isOn: configuration.$isOn) { configuration.label } }
    }
}

/// Libellé à gauche, valeur ou contrôle calé à droite (sélecteurs, dates, valeurs).
private struct NacreLabeledStyle: LabeledContentStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 12) {
            configuration.label
            Spacer(minLength: 12)
            configuration.content.foregroundStyle(.secondary)
        }
    }
}

// MARK: - Contenu d'une rubrique

private struct SettingsDetail: View {
    @ObservedObject var model: SettingsModel
    let pane: SettingsPane
    @ViewState private var flash: String?
    private var s: Settings { .shared }

    var body: some View {
        let _ = model.version
        ScrollViewReader { proxy in
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                hero
                content
            }
            .environment(\.settingsFlash, flash)
            .frame(maxWidth: 680, alignment: .leading)
            .padding(.horizontal, 30)
            .padding(.top, 46)
            .padding(.bottom, 34)
            .frame(maxWidth: .infinity)
        }
        .scrollIndicators(.automatic)
        .toggleStyle(NacreSwitchStyle())
        .labeledContentStyle(NacreLabeledStyle())
        .buttonStyle(NacreButtonStyle())
        .onAppear {
            if [.categories, .tracking].contains(pane) { model.loadRecent() }
            reveal(model.anchor, proxy)
        }
        .onChange(of: model.anchor) { reveal($0, proxy) }
        }
    }

    /// Amène la section trouvée à l'écran et l'entoure un instant.
    private func reveal(_ anchor: String?, _ proxy: ScrollViewProxy) {
        guard let anchor else { return }
        // La page vient peut-être de changer : elle est d'abord mise en place.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
            withAnimation(.easeInOut(duration: 0.3)) { proxy.scrollTo(anchor, anchor: .center) }
            withAnimation(.easeOut(duration: 0.25)) { flash = anchor }
            if model.anchor == anchor { model.anchor = nil }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.2) {
            if flash == anchor { withAnimation(.easeOut(duration: 0.6)) { flash = nil } }
        }
    }

    /// En-tête de la rubrique : grande pastille, titre arrondi, voile de la couleur de la rubrique.
    private var hero: some View {
        let shape = RoundedRectangle(cornerRadius: 28, style: .continuous)
        return HStack(spacing: 16) {
            PaneIcon(pane: pane, size: 54)
                .shadow(color: pane.color.opacity(0.5), radius: 14)
            VStack(alignment: .leading, spacing: 4) {
                Text(pane.title).font(Nacre.display(26))
                Text(pane.subtitle).font(.system(size: 12.5)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(20)
        .background(shape.fill(LinearGradient(colors: [pane.color.opacity(0.22), pane.color.opacity(0.04)],
                                              startPoint: .topLeading, endPoint: .bottomTrailing)))
        .overlay(shape.inset(by: 0.5).stroke(Color.white.opacity(Nacre.edge), lineWidth: 1))
    }

    @ViewBuilder private var content: some View {
        switch pane {
        case .general: general
        case .shortcuts: ShortcutsEditor(model: model)
        case .updates: updates
        case .launcher: launcher
        case .libraries: LibrariesSettings(store: LibraryStore.shared)
        case .ai: AISettings(vectors: VectorStore.shared)
        case .clipboard: clipboard
        case .keys: keys
        case .cursor: cursor
        case .drawing: drawing
        case .effects: effects
        case .notes: notes
        case .dictation: dictation
        case .meetings: meetings
        case .tracking: tracking
        case .focus: focus
        case .categories: categories
        case .projects: projects
        case .privacy: privacy
        }
    }

    // MARK: Leurenn

    /// Préférence activée d'origine, rangée sous sa clé.
    private func flag(_ key: String) -> Binding<Bool> {
        Binding(get: { UserDefaults.standard.object(forKey: key) as? Bool ?? true },
                set: { UserDefaults.standard.set($0, forKey: key); NotificationCenter.default.post(name: .settingsChanged, object: nil) })
    }

    @ViewBuilder private var general: some View {
        Section("Langue") { LanguageSetting() }
            .settingsAnchor("Langue")
        Section("Démarrage") {
            Toggle("Ouvrir Leurenn au démarrage du Mac", isOn: Binding(
                get: { SMAppService.mainApp.status == .enabled },
                set: { on in
                    if on { try? SMAppService.mainApp.register() } else { try? SMAppService.mainApp.unregister() }
                    NotificationCenter.default.post(name: .settingsChanged, object: nil)
                }))
            Text("Conseillé : l'historique de Ma journée n'est complet que si l'app tourne toujours.")
                .font(.system(size: 11)).foregroundStyle(.secondary)
        }
            .settingsAnchor("Démarrage")
        Section {
            LinkSettings()
        } header: {
            Text("iPhone")
        } footer: {
            Text("Par Tailscale, l'iPhone retrouve ce Mac hors de votre Wi-Fi, si Tailscale est allumé sur les deux. Éteint, ce Mac ne répond que sur le réseau local. La liaison reste chiffrée dans les deux cas.")
        }
            .settingsAnchor("iPhone")
        Section {
            IrisSetting()
            Toggle(String(localized: "Dock Îlots au bord droit de l'écran") + Shortcut.dock.hint, isOn: bind(\.dockEnabled))
            Toggle("Masquer le dock automatiquement", isOn: bind(\.dockAutoHide))
                .disabled(!Settings.shared.dockEnabled)
            if Settings.shared.dockEnabled && Settings.shared.dockAutoHide {
                Text("Le dock rentre dans le bord de l'écran et laisse une fine barre irisée. Poussez la souris contre le bord droit de l'écran, à la hauteur du dock, pour le faire revenir.")
                    .font(.system(size: 11)).foregroundStyle(.secondary)
            }
        } header: {
            Text("Apparence")
        } footer: {
            Text("Style Nacre noire : verre fumé et pièces arrondies. Le filet irisé entoure ce qui est choisi ou en cours ; l'irisation règle son éclat.")
                .font(.system(size: 11)).foregroundStyle(.secondary)
        }
            .settingsAnchor("Apparence")
        Section("Raccourcis") {
            ShortcutLine(keys: LauncherController.shared.shortcutTitle, text: "Lanceur")
            ShortcutLine(keys: DictationShortcut.current.title, text: "Dicter (maintenir)")
            ForEach([Shortcut.clipboard, .dock, .draw, .captureZone, .meeting, .day, .focus]) { shortcut in
                if !shortcut.keys.isEmpty {
                    HStack {
                        Text(shortcut.title)
                        Spacer()
                        KeyCap(text: shortcut.keys)
                    }
                }
            }
            Button("Modifier les raccourcis…") { model.pane = .shortcuts }
                .buttonStyle(.link)
            Button("Tous les raccourcis…") { (NSApp.delegate as? AppDelegate)?.showShortcuts() }
                .buttonStyle(.link)
        }
            .settingsAnchor("Raccourcis")
        Section("À propos") {
            LabeledContent("Version", value: Updater.currentVersion)
            Button("Code source et licence MIT sur GitHub") { NSWorkspace.shared.open(Updater.repoURL) }
                .buttonStyle(.link)
        }
            .settingsAnchor("À propos")
    }

    @ViewBuilder private var updates: some View {
        let updater = Updater.shared
        Section {
            LabeledContent("Version installée", value: Updater.currentVersion)
            Toggle("Rechercher les mises à jour automatiquement", isOn: bind(\.autoCheckUpdates))
            Toggle("Installer les mises à jour au redémarrage du Mac", isOn: bind(\.autoInstallUpdates))
                .disabled(!Settings.shared.autoCheckUpdates)
            HStack {
                Button(updater.isChecking ? String(localized: "Recherche…") : String(localized: "Rechercher maintenant")) { updater.check(manual: true) }
                    .disabled(updater.isChecking)
                Spacer()
                Text(updater.statusText).font(.system(size: 11)).foregroundStyle(.secondary)
            }
        }
            .settingsAnchor("Version installée")
        if let release = updater.available {
            Section("Leurenn \(release.version) est disponible") {
                ReleaseNotesView(markdown: AppLanguage.notes(release.notes))
                    .frame(maxHeight: 260)
                Button("Installer et relancer") { updater.install(release) }
                    .buttonStyle(NacreButtonStyle(prominent: true))
                    .disabled(updater.isInstalling)
            }
                .settingsAnchor("Installer et relancer")
        }
        Section {
            Button("Voir les nouveautés de cette version") { updater.showCurrentNotes() }
            Text("La mise à jour est téléchargée depuis les versions publiées sur GitHub, puis installée à la place de l'app. macOS peut redemander certaines autorisations après une mise à jour.")
                .font(.system(size: 11)).foregroundStyle(.secondary)
        }
            .settingsAnchor("Voir les nouveautés de cette version")
    }

    // MARK: Lanceur

    @ViewBuilder private var launcher: some View {
        Section {
            LabeledContent("Ouvrir le lanceur") {
                KeyRecorder(value: bind(\.launcherShortcut), allowEmpty: false)
            }
            Button("Ouvrir le lanceur maintenant") { LauncherController.shared.show() }
        } footer: {
            Text("Tapez le nom d'une app, d'une commande de Leurenn, d'un réglage du Mac ou d'un fichier. ↑↓ pour choisir, ↩ pour ouvrir, ⌘↩ pour afficher dans le Finder, ⌘1 à ⌘9 pour aller vite. Ce que vous ouvrez souvent remonte en tête.")
        }
            .settingsAnchor("Ouvrir le lanceur")
        Section {
            Toggle("Chercher aussi dans les fichiers (Spotlight)", isOn: bind(\.launcherFiles))
            Toggle("Convertir les devises (taux de la BCE)", isOn: bind(\.launcherCurrency))
            Toggle("Créer un rendez-vous en l'écrivant", isOn: flag("agendaCreates"))
        } header: {
            Text("Recherche")
        } footer: {
            Text("Calculs : « 12*4,5 », « 150 + 10 % », « 3 h 20 en minutes », « 100 °F en °C », « 150 € en $ », « 22 mars + 45 jours », « jours jusqu'au 25 décembre ». ↩ copie le résultat, ⇧↩ le colle. Les taux de change sont téléchargés une fois par jour depuis la Banque centrale européenne.")
        }
            .settingsAnchor("Recherche")
        Section {
            Toggle("Outils PDF", isOn: flag(FileTool.Family.pdf.rawValue))
            Toggle("Outils pour les images", isOn: flag(FileTool.Family.images.rawValue))
            Toggle("Outils audio et vidéo", isOn: flag(FileTool.Family.media.rawValue))
            Picker("Ranger le résultat", selection: Binding(get: { FileWork.besideOriginal }, set: { UserDefaults.standard.set($0, forKey: "toolsBeside") })) {
                Text("À côté de l'original").tag(true)
                Text("Dans Téléchargements › Leurenn").tag(false)
            }
        } header: {
            Text("Outils de fichiers")
        } footer: {
            Text("Tapez « / » dans le lanceur : « /compresser », « /fusionner », « /transcrire »… puis le nom d'un fichier. Tout se fait sur ce Mac ; l'original n'est jamais modifié.")
        }
            .settingsAnchor("Outils de fichiers")
        WeatherSettings()
        Section {
            ForEach(s.appHotkeys.keys.sorted { AppNames.name($0) < AppNames.name($1) }, id: \.self) { id in
                HStack(spacing: 8) {
                    AppIconView(bundleID: id)
                    Text(AppNames.name(id))
                    Spacer()
                    KeyRecorder(value: Binding(
                        get: { Settings.shared.appHotkeys[id] ?? "" },
                        set: { value in
                            var all = Settings.shared.appHotkeys
                            all[id] = value.isEmpty ? nil : value
                            Settings.shared.appHotkeys = all
                        }), allowEmpty: true)
                    Button {
                        var all = s.appHotkeys
                        all[id] = nil
                        s.appHotkeys = all
                    } label: { Image(systemName: "minus.circle.fill").foregroundStyle(.secondary) }
                    .buttonStyle(.plain).named("Retirer")
                }
            }
            HStack {
                RunningAppMenu(title: "Ajouter une app ouverte…", exclude: Array(s.appHotkeys.keys)) { id in
                    var all = s.appHotkeys
                    all[id] = ""
                    s.appHotkeys = all
                }
                Button("Choisir une app…") { chooseApp() }
            }
        } header: {
            Text("Raccourcis par app")
        } footer: {
            Text("Un raccourci ouvre l'app, ou la masque si elle est déjà devant. Par exemple ⌃⌥⌘S pour Safari.")
        }
            .settingsAnchor("Raccourcis par app")
        Section {
            QuicklinkSettings()
        } header: {
            Text("Liens rapides")
        } footer: {
            Text("Tapez le mot-clé puis votre recherche : « yt lofi » cherche « lofi » sur YouTube. Sans {texte}, le lien s'ouvre tel quel (page Web, dossier, lien d'une app). « Partout » le propose sous toute recherche, après Google.")
        }
            .settingsAnchor("Liens rapides")
        Section {
            LauncherCustomSettings()
        } header: {
            Text("Alias et raccourcis des commandes")
        } footer: {
            Text("Dans le lanceur, choisissez une ligne, appuyez sur ⌥ puis « Donner un alias… » ou « Donner un raccourci… ».")
        }
            .settingsAnchor("Alias et raccourcis des commandes")
    }

    @ViewBuilder private var clipboard: some View {
        let history = ClipboardHistory.shared
        Section {
            Toggle("Garder l'historique du presse-papiers", isOn: bind(\.clipboardHistory))
            Picker("Garder pendant", selection: bind(\.clipboardDays)) {
                Text("1 jour").tag(1)
                Text("7 jours").tag(7)
                Text("1 mois").tag(30)
                Text("3 mois").tag(90)
                Text("1 an").tag(365)
            }
            Picker("Éléments au maximum", selection: bind(\.clipboardMax)) {
                ForEach([100, 300, 1000, 3000], id: \.self) { Text("\($0)").tag($0) }
            }
            HStack {
                Button(String(localized: "Ouvrir l'historique") + Shortcut.clipboard.hint) { LauncherController.shared.show(mode: .clipboard) }
                Spacer()
                (history.items.count > 1 ? Text("\(history.items.count) éléments") : Text("\(history.items.count) élément"))
                    .foregroundStyle(.secondary)
            }
        } footer: {
            Text("L'historique reste sur ce Mac. Les mots de passe copiés depuis un gestionnaire de mots de passe ne sont jamais enregistrés. Les éléments épinglés (⌘P) sont gardés pour toujours.")
        }
            .settingsAnchor("Garder l'historique du presse-papiers")
        Section {
            Toggle("Remplacer les mots-clés pendant la frappe", isOn: bind(\.snippetsEnabled))
            SnippetSettings()
        } header: {
            Text("Raccourcis de texte")
        } footer: {
            Text("Tapez le mot-clé n'importe où (par exemple « ;mail ») : il est remplacé par le texte. Aussi dans le lanceur. Variables : {date}, {heure}, {presse-papiers}. Demande « Surveillance de l'entrée » et « Accessibilité » ; les champs de mot de passe ne sont jamais lus.")
        }
            .settingsAnchor("Raccourcis de texte")
        Section {
            Toggle("Garder le texte des fenêtres que je lis", isOn: Binding(
                get: { s.screenMemoryEnabled },
                set: { s.screenMemoryEnabled = $0; ScreenMemory.shared.refresh() }))
            if s.screenMemoryEnabled {
                ForEach(s.screenMemoryApps, id: \.self) { id in
                    HStack(spacing: 8) {
                        AppIconView(bundleID: id)
                        Text(AppNames.name(id))
                        Spacer()
                        Button {
                            s.screenMemoryApps.removeAll { $0 == id }
                            ScreenMemory.shared.refresh()
                        } label: {
                            Image(systemName: "minus.circle.fill").foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain).named("Retirer")
                    }
                }
                RunningAppMenu(title: "Lire aussi cette app…", exclude: s.screenMemoryApps) {
                    s.screenMemoryApps.append($0)
                    ScreenMemory.shared.refresh()
                }
                Picker("Garder pendant", selection: bind(\.screenMemoryDays)) {
                    Text("1 jour").tag(1)
                    Text("7 jours").tag(7)
                    Text("1 mois").tag(30)
                }
                HStack {
                    Button("Rechercher…") { ScreenMemory.shared.showSearch() }
                    Spacer()
                    Button("Tout effacer…", role: .destructive) {
                        let alert = NSAlert()
                        alert.messageText = String(localized: "Effacer la mémoire de l'écran ?")
                        alert.informativeText = String(localized: "Tout le texte gardé est supprimé de ce Mac. Cette action est définitive.")
                        alert.addButton(withTitle: String(localized: "Effacer"))
                        alert.addButton(withTitle: String(localized: "Annuler"))
                        alert.buttons.first?.hasDestructiveAction = true
                        if alert.runModal() == .alertFirstButtonReturn { ScreenMemory.shared.eraseAll() }
                    }
                }
            }
        } header: {
            Text("Mémoire de l'écran")
        } footer: {
            Text("Toutes les 45 secondes, le texte de la fenêtre au premier plan est lu sur ce Mac, seulement dans les apps de cette liste. Aucune image n'est gardée, rien ne quitte le Mac, et les fenêtres de mots de passe ou de navigation privée sont ignorées. Retrouvez-le dans le lanceur : « Mémoire de l'écran ».")
        }
            .settingsAnchor("Mémoire de l'écran")
        Section {
            ForEach(s.clipboardExcluded, id: \.self) { id in
                HStack(spacing: 8) {
                    AppIconView(bundleID: id)
                    Text(AppNames.name(id))
                    Spacer()
                    Button { s.clipboardExcluded.removeAll { $0 == id } } label: {
                        Image(systemName: "minus.circle.fill").foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain).named("Retirer")
                }
            }
            RunningAppMenu(title: "Ajouter une app…", exclude: s.clipboardExcluded) { s.clipboardExcluded.append($0) }
        } header: {
            Text("Jamais enregistré depuis")
        }
            .settingsAnchor("Jamais enregistré depuis")
        Section {
            Button("Effacer l'historique (sauf les éléments épinglés)…", role: .destructive) {
                let alert = NSAlert()
                alert.messageText = String(localized: "Effacer l'historique du presse-papiers ?")
                alert.informativeText = String(localized: "Les éléments épinglés sont gardés. Cette action est définitive.")
                alert.addButton(withTitle: String(localized: "Effacer"))
                alert.addButton(withTitle: String(localized: "Annuler"))
                alert.buttons.first?.hasDestructiveAction = true
                if alert.runModal() == .alertFirstButtonReturn { history.clear() }
            }
        }
            .settingsAnchor("Effacer l'historique (sauf les éléments épinglés)…")
    }

    private func chooseApp() {
        let panel = NSOpenPanel()
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowedContentTypes = [.application]
        panel.prompt = String(localized: "Choisir")
        guard panel.runModal() == .OK, let url = panel.url, let id = Bundle(url: url)?.bundleIdentifier else { return }
        var all = s.appHotkeys
        if all[id] == nil { all[id] = "" }
        s.appHotkeys = all
    }

    // MARK: Présentation

    @ViewBuilder private var keys: some View {
        Section("Affichage") {
            Toggle("Afficher les touches", isOn: bind(\.showKeys))
            Picker("Afficher", selection: bind(\.shortcutsOnly)) {
                Text("Toutes les touches").tag(false)
                Text("Seulement les raccourcis").tag(true)
            }
            Picker("Position", selection: bind(\.hudAtTop)) {
                Text("En bas de l'écran").tag(false)
                Text("En haut de l'écran").tag(true)
            }
            Picker("Taille", selection: Binding(
                get: { [0.75, 1.0, 1.4].min { abs($0 - Double(s.hudScale)) < abs($1 - Double(s.hudScale)) } ?? 1 },
                set: { s.hudScale = CGFloat($0) })) {
                Text("Petite").tag(0.75)
                Text("Moyenne").tag(1.0)
                Text("Grande").tag(1.4)
            }
            .pickerStyle(.segmented)
            Toggle("Montrer ⌘ + clic, ⇧ + clic…", isOn: bind(\.showModifierClicks))
        }
            .settingsAnchor("Affichage")
        Section {
            ForEach(s.excludedApps, id: \.self) { id in
                HStack(spacing: 8) {
                    AppIconView(bundleID: id)
                    Text(AppNames.name(id))
                    Spacer()
                    Button { s.excludedApps.removeAll { $0 == id } } label: {
                        Image(systemName: "minus.circle.fill").foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain).named("Retirer")
                }
            }
            RunningAppMenu(title: "Ajouter une app…", exclude: s.excludedApps) { s.excludedApps.append($0) }
        } header: {
            Text("Jamais affichées dans")
        } footer: {
            Text("Gestionnaires de mots de passe, banque… Les touches tapées dans ces apps ne s'affichent jamais.")
        }
            .settingsAnchor("Jamais affichées dans")
    }

    @ViewBuilder private var cursor: some View {
        Section {
            Toggle("Surligner le curseur", isOn: bind(\.highlightCursor))
            Toggle("Montrer les clics", isOn: bind(\.showClicks))
            LabeledContent("Couleur") {
                HStack(spacing: 8) {
                    ForEach(Palette.colors.indices, id: \.self) { i in
                        Button { s.cursorColorIndex = i } label: {
                            Circle()
                                .fill(Color(nsColor: Palette.colors[i].color))
                                .frame(width: 18, height: 18)
                                .padding(3)
                                .overlay(Circle().stroke(Color.primary.opacity(s.cursorColorIndex == i ? 0.9 : 0), lineWidth: 1.5))
                        }
                        .buttonStyle(.plain)
                        .named(Palette.colors[i].name)
                    }
                }
            }
        }
            .settingsAnchor("Surligner le curseur")
    }

    @ViewBuilder private var drawing: some View {
        Section {
            Toggle("Effacer les dessins après 3 s", isOn: bind(\.autoFade))
            Toggle("Garder les dessins en quittant le mode dessin", isOn: bind(\.keepDrawings))
            Toggle("Faire suivre les dessins quand la page défile", isOn: bind(\.followScroll))
        }
            .settingsAnchor("Effacer les dessins après 3 s")
    }

    @ViewBuilder private var effects: some View {
        Section {
            Picker("Projecteur", selection: Binding(get: { Double(s.spotlightRadius) }, set: { s.spotlightRadius = CGFloat($0) })) {
                Text("Petit").tag(100.0)
                Text("Moyen").tag(150.0)
                Text("Grand").tag(220.0)
            }
            .pickerStyle(.segmented)
            Picker("Loupe", selection: Binding(get: { Double(s.magnifierZoom) }, set: { s.magnifierZoom = CGFloat($0) })) {
                Text("×2").tag(2.0)
                Text("×3").tag(3.0)
                Text("×4").tag(4.0)
            }
            .pickerStyle(.segmented)
            Picker("Minuteur", selection: bind(\.timerMinutes)) {
                Text("Chronomètre").tag(0)
                ForEach([5, 10, 15, 20, 30, 45, 60], id: \.self) { Text("Compte à rebours de \($0) min").tag($0) }
            }
        }
            .settingsAnchor("Projecteur")
        Section {
            HStack {
                Text("Vos notes défilent près de la caméra ; la fenêtre n'apparaît pas dans le partage d'écran ni dans les captures.")
                    .font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Spacer()
                Button("Ouvrir") { PrompterController.shared.show() }
            }
            Picker("Questions préparées par l'IA", selection: Binding(
                get: { UserDefaults.standard.object(forKey: "prompterQuestionCount") as? Int ?? 6 },
                set: { UserDefaults.standard.set($0, forKey: "prompterQuestionCount")
                       NotificationCenter.default.post(name: .settingsChanged, object: nil) })) {
                ForEach([4, 6, 8, 10], id: \.self) { Text("\($0)").tag($0) }
            }
            .pickerStyle(.segmented)
            Picker("Réponses tirées de", selection: Binding(
                get: { PrompterSource.current.rawValue },
                set: { UserDefaults.standard.set($0, forKey: "prompterAnswerSource")
                       NotificationCenter.default.post(name: .settingsChanged, object: nil) })) {
                ForEach(PrompterSource.allCases, id: \.rawValue) { Text($0.title).tag($0.rawValue) }
            }
            if PrompterSource.current != .ai, !LibraryStore.shared.enabled.isEmpty {
                Picker("Base de connaissances", selection: Binding(
                    get: { PrompterKnowledge.library?.uuidString ?? "" },
                    set: { UserDefaults.standard.set($0, forKey: "prompterLibrary")
                           NotificationCenter.default.post(name: .settingsChanged, object: nil) })) {
                    Text("Toutes les bibliothèques").tag("")
                    ForEach(LibraryStore.shared.enabled) { Text($0.name).tag($0.id.uuidString) }
                }
            }
            Toggle("Préparer d'avance les réponses aux questions du public", isOn: Binding(
                get: { PrompterModel.answersAudience },
                set: { UserDefaults.standard.set($0, forKey: "prompterAutoAnswer")
                       NotificationCenter.default.post(name: .settingsChanged, object: nil) }))
            Toggle("Écouter le son de l'ordinateur dès l'ouverture du prompteur", isOn: Binding(
                get: { PrompterListener.startsWithPrompter },
                set: { UserDefaults.standard.set($0, forKey: "prompterListen")
                       NotificationCenter.default.post(name: .settingsChanged, object: nil) }))
            Toggle("Demander la réponse à l'IA dès qu'une question est entendue", isOn: Binding(
                get: { PrompterModel.answersHeard },
                set: { UserDefaults.standard.set($0, forKey: "prompterListenAnswer")
                       NotificationCenter.default.post(name: .settingsChanged, object: nil) }))
        } header: {
            Text(verbatim: Shortcut.prompter.titled(String(localized: "Prompteur")))
        } footer: {
            Text("Espace : pause ou reprise · ↑ ↓ : vitesse · molette : à la main · ⌘E : modifier le texte. ✦ : l'IA anticipe les questions du public à partir de vos notes, cherche chaque réponse dans vos bibliothèques et note le document qui l'appuie ; sans passage qui réponde, elle répond d'elle-même et le signale « (à vérifier) ». ⇥ pendant la présentation : tapez quelques mots de la question posée, la réponse préparée la plus proche s'affiche ; ↩ (ou ⌘↩ pour la question exacte) en demande une nouvelle à vos bibliothèques et à l'IA. Les questions du public (QR code) y arrivent en tête ; avec le réglage « Préparer d'avance », leur réponse est préparée dès qu'elles arrivent (un appel à l'IA par question, 12 au plus). Écoute (bouton oreille ou ⌘L) : le son de l'ordinateur (une vidéo, les participants d'une visio) est transcrit dans la langue de la dictée, sur ce Mac quand la langue le permet, sans rien enregistrer ; chaque question entendue affiche la réponse préparée la plus proche, et ↩ en demande une nouvelle. Votre micro n'est pas écouté. L'IA est Claude, ou Gemini à défaut (Réglages › IA) : elle ne reçoit que vos notes et les passages retenus. Certaines apps de visio récentes capturent l'écran autrement et peuvent montrer la fenêtre : faites un essai avant de présenter.")
        }
            .settingsAnchor("Prompteur")
        ListeningSettings(memory: SuggestionDesk.shared.memory)
        Section {
            Toggle("Dévoiler les schémas pas à pas", isOn: Binding(
                get: { SlideShow.reveals },
                set: { SlideShow.reveals = $0
                       NotificationCenter.default.post(name: .settingsChanged, object: nil) }))
        } header: {
            Text("Diaporama")
        } footer: {
            Text("Un bloc ```mermaid ou un tableau Markdown dans un post-it devient un dessin sur la diapo. Pas à pas : chaque clic dévoile la suite du schéma, avant la diapo suivante. E change ce réglage pendant le diaporama.")
        }
            .settingsAnchor("Diaporama")
        Section {
            CaptionTranslationSetting()
        } header: {
            Text("Sous-titres en direct")
        } footer: {
            Text("Vous parlez dans votre langue, le public lit dans la sienne, moins d'une seconde après. La traduction d'Apple se fait sur ce Mac : rien n'est envoyé. La langue parlée est celle de la dictée.")
        }
            .settingsAnchor("Sous-titres en direct")
        Section {
            Toggle("Lancer le mode Démo quand je partage mon écran", isOn: bind(\.demoOnScreenShare))
            Toggle("Garder le Mac éveillé pendant une présentation", isOn: flag("awakeDuringShows"))
            ForEach(DemoMode.Option.allCases, id: \.rawValue) { option in
                Toggle(option.title, isOn: Binding(get: { option.enabled },
                                                    set: { UserDefaults.standard.set($0, forKey: option.rawValue)
                                                        NotificationCenter.default.post(name: .settingsChanged, object: nil) }))
            }
        } header: {
            Text(verbatim: Shortcut.demo.titled(String(localized: "Mode Démo")))
        } footer: {
            Text("Un raccourci prépare l'écran avant de le partager ; un second appui remet tout comme avant. Lancé par un partage d'écran (Zoom, Meet, Teams, Webex…), il s'arrête tout seul à la fin du partage. Ne pas déranger se règle dans le Centre de contrôle : macOS ne permet pas aux apps de l'activer.")
        }
            .settingsAnchor("Mode Démo")
    }

    // MARK: Notes et voix

    @ViewBuilder private var notes: some View {
        Section {
            LabeledContent("Dossier", value: NotesStorage.displayPath)
            HStack {
                Button("Changer de dossier…") { chooseNotesFolder() }
                Button("Afficher dans le Finder") {
                    NotesStorage.ensureFolders()
                    NSWorkspace.shared.activateFileViewerSelecting([NotesStorage.folder])
                }
                if !s.notesFolder.isEmpty {
                    Button("Dossier par défaut") { s.notesFolder = ""; reloadNotes() }
                }
            }
        } footer: {
            Text("Post-it, tâches, journal, comptes rendus et facturation sont de simples fichiers Markdown : choisissez un dossier synchronisé (Google Drive, iCloud Drive, Dropbox…) pour les retrouver partout.")
        }
            .settingsAnchor("Dossier")
        Section {
            Toggle("Rappeler une tâche à son heure", isOn: bind(\.taskReminders))
            Button("Ouvrir la liste") { TodoPanelController.shared.show() }
        } header: {
            Text(verbatim: Shortcut.todo.titled(String(localized: "Tâches")))
        } footer: {
            Text("Écrivez comme vous parlez : « Envoyer le devis vendredi à 14h #refonte !! ». L'échéance, l'heure, la répétition, le projet et la priorité sont reconnus. Pendant une présentation, les rappels attendent la fin. Dans « Tâches.md », les dates suivent l'écriture du module Tasks d'Obsidian.")
        }
    }

    @ViewBuilder private var dictation: some View {
        let selected = TranscriptionModel(rawValue: s.dictationModel) ?? .parakeetUltra
        Section("Raccourci") {
            Picker("Dicter avec", selection: bind(\.dictationShortcut)) {
                ForEach(DictationShortcut.allCases) { Text($0.title).tag($0.rawValue) }
            }
            if DictationController.shared.needsInputMonitoring {
                Text("Une touche seule demande l'autorisation « Surveillance de l'entrée ».")
                    .font(.system(size: 11)).foregroundStyle(.orange)
            }
            Text("Maintenez et parlez, relâchez pour coller. Un appui bref passe en mains libres ; Échap annule. ⇥ pendant la dictée : corriger, mettre en e-mail ou en liste, traduire, créer un post-it ou une tâche, ou chercher dans le lanceur.")
                .font(.system(size: 11)).foregroundStyle(.secondary)
        }
            .settingsAnchor("Raccourci")
        Section("Logo pendant la dictée") {
            DictationLogoPicker(selection: bind(\.dictationLogo))
        }
            .settingsAnchor("Logo pendant la dictée")
        Section("Modèle de transcription") {
            ForEach(TranscriptionModel.recommended) { m in
                ModelRow(model: m, selected: selected == m) { s.dictationModel = m.rawValue }
            }
        }
            .settingsAnchor("Modèle de transcription")
        Section("Autres modèles") {
            ForEach(otherModels) { m in
                ModelRow(model: m, selected: selected == m) { s.dictationModel = m.rawValue }
            }
        }
            .settingsAnchor("Autres modèles")
        Section("Langue et collage") {
            Picker("Langue", selection: bind(\.dictationLanguage)) {
                Text("Français").tag("fr-FR")
                Text("Anglais").tag("en-US")
                Text("Espagnol").tag("es-ES")
                Text("Allemand").tag("de-DE")
                Text("Italien").tag("it-IT")
                Text("Portugais").tag("pt-PT")
                if selected.detectsLanguage { Text("Détection automatique").tag("auto") }
            }
            Toggle("Sons au début et à la fin", isOn: bind(\.dictationSounds))
            Toggle("Remettre le presse-papiers après le collage", isOn: bind(\.restoreClipboard))
            HStack {
                Button("Historique des dictées") { DictationHistoryController.shared.show(tab: 0) }
                Button("Dossier des modèles") {
                    try? FileManager.default.createDirectory(at: TranscriptionModel.modelsFolder, withIntermediateDirectories: true)
                    NSWorkspace.shared.open(TranscriptionModel.modelsFolder)
                }
            }
        }
            .settingsAnchor("Langue et collage")
    }

    @ViewBuilder private var meetings: some View {
        Section {
            Toggle("Proposer d'enregistrer les appels (Zoom, Meet, Teams…)", isOn: bind(\.detectMeetings))
            Toggle("Proposer une fiche avant mes rendez-vous", isOn: flag("meetingPrep"))
            if MeetingPrep.enabled {
                Picker("Fiche affichée", selection: Binding(get: { MeetingPrep.lead },
                                                          set: { UserDefaults.standard.set($0, forKey: "meetingPrepLead")
                                                              NotificationCenter.default.post(name: .settingsChanged, object: nil) })) {
                    ForEach([5, 10, 15, 30], id: \.self) { Text("\($0) min avant").tag($0) }
                }
            }
            Toggle("Résumé par Apple Intelligence", isOn: bind(\.meetingSummary))
            Toggle("Sinon, résumer avec Claude ou Gemini (la transcription leur est envoyée)", isOn: bind(\.meetingOnlineSummary))
            Toggle("Créer un post-it avec les actions à faire", isOn: bind(\.meetingTasksPostIt))
            Toggle("Ajouter les actions à ma liste de tâches", isOn: bind(\.meetingTasksList))
            Toggle("Garder l'audio (m4a)", isOn: bind(\.keepMeetingAudio))
            HStack {
                Button("Comptes rendus") { DictationHistoryController.shared.show(tab: 1) }
                Button("Ouvrir le dossier") { MeetingRecorder.revealFolder() }
            }
        } footer: {
            Text(verbatim: (Shortcut.meeting.keys.isEmpty ? "" : String(localized: "\(Shortcut.meeting.keys) lance ou arrête l'enregistrement.") + " ")
                 + String(localized: "Votre micro est noté « Moi », le son de l'ordinateur « Participants » (autorisation « Enregistrement de l'écran »). La transcription utilise le modèle de la dictée."))
        }
            .settingsAnchor("Proposer d'enregistrer les appels (Zoom, Meet, Teams…)")
    }

    // MARK: Temps et concentration

    @ViewBuilder private var tracking: some View {
        Section {
            Toggle("Suivre le temps passé dans les apps et les sites", isOn: bind(\.trackTime))
            Toggle("Historique détaillé (titres des fenêtres et adresses)", isOn: bind(\.recordTitles))
            Toggle("Synthèse du jour en Markdown (\(NotesStorage.cloudName))", isOn: bind(\.dailySummary))
        }
            .settingsAnchor("Suivre le temps passé dans les apps et les sites")
        Section {
            Toggle("Suivre seulement pendant mes horaires", isOn: bind(\.workHoursOnly))
            LabeledContent("Jours") { WeekdayPicker(days: bind(\.workDays)) }
                .disabled(!s.workHoursOnly)
            DatePicker("Début", selection: minutes(\.workStart), displayedComponents: .hourAndMinute)
                .disabled(!s.workHoursOnly)
            DatePicker("Fin", selection: minutes(\.workEnd), displayedComponents: .hourAndMinute)
                .disabled(!s.workHoursOnly)
        } header: {
            Text("Horaires de travail")
        } footer: {
            Text("En dehors de ces horaires, rien n'est noté : vos soirées et week-ends restent à vous.")
        }
            .settingsAnchor("Horaires de travail")
        Section("Objectifs du jour") {
            Stepper(value: bind(\.workGoalHours), in: 0...14, step: 0.5) {
                LabeledContent("Temps actif", value: hours(s.workGoalHours))
            }
            Stepper(value: bind(\.focusGoalHours), in: 0...10, step: 0.5) {
                LabeledContent("Temps de concentration", value: hours(s.focusGoalHours))
            }
        }
            .settingsAnchor("Objectifs du jour")
        Section {
            Picker("Pause après", selection: bind(\.idleMinutes)) {
                ForEach([1, 2, 3, 5, 10, 15], id: \.self) { Text("\($0) min sans activité").tag($0) }
            }
            Picker("Pendant une réunion ou une vidéo", selection: bind(\.passiveIdleMinutes)) {
                ForEach([10, 20, 30, 45, 60, 90], id: \.self) { Text("\($0) min").tag($0) }
            }
        } header: {
            Text("Inactivité")
        } footer: {
            Text("Sans clavier ni souris pendant ce temps, le suivi s'arrête. Pendant une visio ou une vidéo, on attend plus longtemps.")
        }
            .settingsAnchor("Inactivité")
        Section {
            Picker("Un bloc dure au moins", selection: bind(\.minBlockMinutes)) {
                ForEach([10, 15, 20, 25, 30, 45], id: \.self) { Text("\($0) min").tag($0) }
            }
            Picker("Interruption tolérée", selection: bind(\.interruptionMinutes)) {
                ForEach([1, 2, 3, 5], id: \.self) { Text("\($0) min").tag($0) }
            }
        } header: {
            Text("Blocs de concentration")
        } footer: {
            Text("Un bloc de concentration est une période de travail sans interruption plus longue que celle tolérée. Ils font le score de la journée.")
        }
            .settingsAnchor("Blocs de concentration")
        Section {
            ForEach(s.trackingExclusions, id: \.self) { id in
                HStack(spacing: 8) {
                    if id.contains(".") && !id.contains(" ") && NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) != nil {
                        AppIconView(bundleID: id)
                        Text(AppNames.name(id))
                    } else {
                        Image(systemName: "globe").frame(width: 18)
                        Text(id)
                    }
                    Spacer()
                    Button { s.trackingExclusions.removeAll { $0 == id } } label: {
                        Image(systemName: "minus.circle.fill").foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain).named("Retirer")
                }
            }
            Menu("Ajouter une app ou un site récent…") {
                ForEach(model.recent.filter { !s.trackingExclusions.contains(exclusionID($0.key)) }.prefix(30)) { item in
                    Button(item.key.title) { s.trackingExclusions.append(exclusionID(item.key)) }
                }
            }
            .fixedSize()
        } header: {
            Text("Jamais suivis")
        } footer: {
            Text("Ces apps et sites ne sont ni comptés ni enregistrés.")
        }
            .settingsAnchor("Jamais suivis")
    }

    @ViewBuilder private var focus: some View {
        Section(verbatim: String(localized: "Sessions de concentration") + Shortcut.focus.hint) {
            Picker("Durée d'une session", selection: bind(\.focusMinutes)) {
                ForEach([15, 25, 45, 50, 60, 90], id: \.self) { Text("\($0) min").tag($0) }
            }
        }
            .settingsAnchor("Durée d'une session")
        Section("Pauses") {
            Picker("Rappel de pause", selection: bind(\.breakReminderMinutes)) {
                Text("Jamais").tag(0)
                ForEach([30, 45, 50, 60, 90], id: \.self) { Text("après \($0) min de travail").tag($0) }
            }
            Picker("Durée de la pause", selection: bind(\.breakMinutes)) {
                ForEach([3, 5, 10, 15, 20], id: \.self) { Text("\($0) min").tag($0) }
            }
        }
            .settingsAnchor("Pauses")
        Section {
            Toggle("Intercepter les distractions pendant une session", isOn: bind(\.blockDistractions))
            Picker("Attente avant de continuer", selection: bind(\.distractionDelay)) {
                ForEach([5, 10, 15, 30, 60], id: \.self) { Text("\($0) s").tag($0) }
            }
            .disabled(!s.blockDistractions)
            Button("Choisir ce qui distrait…") { model.pane = .categories }
                .buttonStyle(.link)
        } header: {
            Text("Anti-distraction")
        } footer: {
            Text("Ouvrir une app ou un site de la catégorie « distraction » affiche « Revenir au travail », avec une attente avant de pouvoir continuer 5 min.")
        }
            .settingsAnchor("Anti-distraction")
    }

    @ViewBuilder private var categories: some View {
        Section {
            ForEach(ActivityCategory.allCases, id: \.self) { category in
                Picker(selection: Binding(
                    get: { s.categoryKinds[category.rawValue] ?? kindID(category.defaultKind) },
                    set: { value in
                        var kinds = s.categoryKinds
                        kinds[category.rawValue] = value == kindID(category.defaultKind) ? nil : value
                        s.categoryKinds = kinds
                    })) {
                    Text("Travail").tag("work")
                    Text("Neutre").tag("neutral")
                    Text("Distraction").tag("distraction")
                } label: {
                    HStack(spacing: 8) {
                        Circle().fill(category.color).frame(width: 10, height: 10)
                        Text(category.title)
                    }
                }
            }
        } header: {
            Text("Type de chaque catégorie")
        } footer: {
            Text("Le travail compte pour la concentration et le score ; les distractions sont bloquées pendant une session.")
        }
            .settingsAnchor("Type de chaque catégorie")
        Section {
            if model.recent.isEmpty {
                Text("Aucune activité enregistrée pour le moment.").foregroundStyle(.secondary)
            }
            ForEach(model.recent) { item in
                Picker(selection: Binding(
                    get: { item.key.category },
                    set: { DashboardModel.shared.setCategory($0, for: item.key) })) {
                    ForEach(ActivityCategory.allCases, id: \.self) { Text($0.title).tag($0) }
                } label: {
                    HStack(spacing: 8) {
                        if item.key.site == nil { AppIconView(bundleID: item.key.bundleID) } else {
                            Image(systemName: "globe").frame(width: 18)
                        }
                        Text(item.key.title)
                        Text(DayStats.format(item.time)).font(.system(size: 11)).foregroundStyle(.secondary)
                        if Settings.shared.categoryOverrides[item.key.id] != nil {
                            Image(systemName: "pencil").font(.system(size: 9)).foregroundStyle(.secondary)
                        }
                    }
                }
            }
        } header: {
            Text("Apps et sites des 30 derniers jours")
        }
            .settingsAnchor("Apps et sites des 30 derniers jours")
    }

    @ViewBuilder private var projects: some View {
        Section {
            LabeledContent("Projets actifs", value: "\(ProjectStore.shared.projects.filter { !$0.archived }.count)")
            Button("Gérer les projets et les règles…") {
                DashboardController.shared.show()
                DashboardModel.shared.tab = .projects
            }
            Button("Exporter la facturation du mois") {
                DashboardController.shared.show()
                DashboardModel.shared.tab = .projects
            }
        } footer: {
            Text("Un projet regroupe des règles (site « github.com/client », app ou mot du titre de la fenêtre), un client et un taux horaire. Le temps est compté tout seul et s'exporte en Markdown et CSV.")
        }
            .settingsAnchor("Projets actifs")
    }

    @ViewBuilder private var privacy: some View {
        Section {
            Toggle("Historique détaillé (titres des fenêtres et adresses)", isOn: bind(\.recordTitles))
            LabeledContent("Historique", value: String(localized: "Sur ce Mac uniquement"))
            Button("Afficher les fichiers d'historique") {
                NSWorkspace.shared.activateFileViewerSelecting([ActivityStore.folder])
            }
        } footer: {
            Text("Les titres des fenêtres demandent « Enregistrement de l'écran » ; l'adresse des sites, « Automatisation » du navigateur. Les apps ignorées et la navigation privée ne sont jamais détaillées. Rien n'est envoyé sur Internet.")
        }
            .settingsAnchor("Historique détaillé (titres des fenêtres et adresses)")
        Section("Données") {
            Button("Exporter l'historique des 90 derniers jours (CSV)…") { HistoryExport.run() }
            Button("Effacer tout l'historique du temps…", role: .destructive) { confirmErase() }
        }
            .settingsAnchor("Données")
    }

    // MARK: Outils

    private var otherModels: [TranscriptionModel] {
        let apple: [TranscriptionModel] = TranscriptionModel.appleModels.filter { $0.state != .unsupported }
        return apple + TranscriptionModel.whisperModels
    }

    private func bind<T>(_ keyPath: ReferenceWritableKeyPath<Settings, T>) -> Binding<T> {
        Binding(get: { Settings.shared[keyPath: keyPath] }, set: { Settings.shared[keyPath: keyPath] = $0 })
    }

    /// Heure (en minutes depuis minuit) liée à un sélecteur d'heure.
    private func minutes(_ keyPath: ReferenceWritableKeyPath<Settings, Int>) -> Binding<Date> {
        Binding(get: { Calendar.current.startOfDay(for: Date()).addingTimeInterval(TimeInterval(Settings.shared[keyPath: keyPath] * 60)) },
                set: { date in
                    let c = Calendar.current.dateComponents([.hour, .minute], from: date)
                    Settings.shared[keyPath: keyPath] = (c.hour ?? 0) * 60 + (c.minute ?? 0)
                })
    }

    private func hours(_ h: Double) -> String {
        if h == 0 { return String(localized: "Aucun") }
        return h.truncatingRemainder(dividingBy: 1) == 0 ? String(localized: "\(Int(h)) h") : String(localized: "\(Int(h)) h 30")
    }

    private func kindID(_ kind: ActivityCategory.Kind) -> String {
        switch kind { case .work: return "work"; case .neutral: return "neutral"; case .distraction: return "distraction" }
    }

    private func exclusionID(_ key: ActivityKey) -> String {
        if key.site != nil, let domain = ActivityTracker.shared.segments.last(where: { $0.key.id == key.id })?.domain {
            return domain
        }
        return key.site ?? key.bundleID
    }

    private func chooseNotesFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = String(localized: "Utiliser ce dossier")
        panel.message = String(localized: "Choisissez un dossier synchronisé (Google Drive, iCloud Drive, Dropbox…)")
        panel.directoryURL = NotesStorage.folder.deletingLastPathComponent()
        if panel.runModal() == .OK, let url = panel.url {
            s.notesFolder = url.path
            reloadNotes()
        }
    }

    private func reloadNotes() {
        PostItController.shared.loadAll()
        TodoStore.shared.load()
    }

    private func confirmErase() {
        let alert = NSAlert()
        alert.messageText = String(localized: "Effacer l'historique du temps ?")
        alert.informativeText = String(localized: "Toutes les journées enregistrées sur ce Mac vont dans la corbeille. Les résumés Markdown déjà écrits ne sont pas touchés.")
        alert.addButton(withTitle: String(localized: "Effacer"))
        alert.addButton(withTitle: String(localized: "Annuler"))
        alert.buttons.first?.hasDestructiveAction = true
        if alert.runModal() == .alertFirstButtonReturn { ActivityTracker.shared.eraseHistory() }
    }
}

// MARK: - Éléments

private struct ShortcutLine: View {
    let keys: String
    let text: LocalizedStringKey
    var body: some View {
        HStack {
            Text(text)
            Spacer()
            KeyCap(text: keys)
        }
    }
}

/// Jours de la semaine, du lundi au dimanche, en pastilles.
private struct WeekdayPicker: View {
    @Binding var days: [Int]
    /// Initiales des jours (lundi → dimanche) : « M » sert deux fois en français, d'où deux listes plutôt qu'une traduction.
    private let order: [(Int, String)] = AppLanguage.isEnglish
        ? [(2, "M"), (3, "T"), (4, "W"), (5, "T"), (6, "F"), (7, "S"), (1, "S")]
        : [(2, "L"), (3, "M"), (4, "M"), (5, "J"), (6, "V"), (7, "S"), (1, "D")]

    var body: some View {
        HStack(spacing: 5) {
            ForEach(order, id: \.0) { day, letter in
                let on = days.contains(day)
                Button {
                    if on { days.removeAll { $0 == day } } else { days.append(day) }
                } label: {
                    Text(letter).font(.system(size: 11, weight: .semibold))
                        .frame(width: 24, height: 24)
                        .foregroundStyle(on ? Color.white : Color.primary)
                        .background(Circle().fill(on ? AnyShapeStyle(brandColor.gradient) : AnyShapeStyle(Color.primary.opacity(0.08))))
                }
                .buttonStyle(.plain)
            }
        }
    }
}

/// Une ligne de modèle : nom, description, état (prêt / télécharger / progression), sélection.
private struct ModelRow: View {
    let model: TranscriptionModel
    let selected: Bool
    let choose: () -> Void
    @ObservedObject private var downloader = ModelDownloader.shared

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                .font(.system(size: 16))
                .foregroundStyle(selected ? brandColor : Color.secondary)
                .padding(.top, 1)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(model.title).font(.system(size: 13, weight: .medium))
                    if model == .parakeetUltra {
                        Text("Recommandé").font(.system(size: 9.5, weight: .semibold))
                            .padding(.horizontal, 6).padding(.vertical, 1.5)
                            .background(Capsule().fill(brandColor.opacity(0.25)))
                    }
                    if selected, model != TranscriptionModel.current {
                        Text("indisponible : \(TranscriptionModel.current.title) est utilisé")
                            .font(.system(size: 10)).foregroundStyle(.orange)
                    }
                }
                Text(model.detail).font(.system(size: 11)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if let progress = downloader.progress[model.rawValue] {
                    HStack {
                        ProgressView(value: progress).frame(maxWidth: 220)
                        Text("\(Int(progress * 100)) %").font(.system(size: 11).monospacedDigit())
                        Button("Annuler") { downloader.cancel(model) }.buttonStyle(.link).font(.system(size: 11))
                    }
                }
                if let error = downloader.errors[model.rawValue] {
                    Text(error).font(.system(size: 11)).foregroundStyle(.red)
                }
                if model.state == .needsWhisper {
                    Text("Demande whisper.cpp : brew install whisper-cpp").font(.system(size: 11)).foregroundStyle(.orange)
                        .textSelection(.enabled)
                } else if let file = model.modelFile, !file.path.hasPrefix(TranscriptionModel.modelsFolder.path) {
                    Text("Déjà présent : \(file.deletingLastPathComponent().deletingLastPathComponent().lastPathComponent)")
                        .font(.system(size: 10.5)).foregroundStyle(.tertiary)
                }
            }
            Spacer(minLength: 8)
            if model.state == .needsDownload, downloader.progress[model.rawValue] == nil {
                Button("Télécharger · \(model.downloadSize)") { downloader.download(model) }
                    .controlSize(.small)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { choose() }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { choose() }
    }
}

struct AppIconView: View {
    let bundleID: String
    var body: some View {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable().frame(width: 18, height: 18)
        } else {
            Image(systemName: "app.dashed").frame(width: 18, height: 18)
        }
    }
}

enum AppNames {
    static func name(_ bundleID: String) -> String {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            return FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
        }
        let known = ["com.1password.1password": "1Password", "com.agilebits.onepassword7": "1Password 7",
                     "com.bitwarden.desktop": "Bitwarden", "com.apple.keychainaccess": String(localized: "Trousseaux d'accès"),
                     "com.apple.Passwords": String(localized: "Mots de passe")]
        return known[bundleID] ?? bundleID
    }
}

/// Menu des apps ouvertes, pour en ajouter une à une liste.
private struct RunningAppMenu: View {
    let title: LocalizedStringKey
    let exclude: [String]
    let add: (String) -> Void

    var body: some View {
        Menu(title) {
            let apps = NSWorkspace.shared.runningApplications
                .filter { $0.activationPolicy == .regular && $0.bundleIdentifier != nil
                    && $0.bundleIdentifier != Bundle.main.bundleIdentifier && !exclude.contains($0.bundleIdentifier!) }
                .sorted { ($0.localizedName ?? "") < ($1.localizedName ?? "") }
            ForEach(apps, id: \.processIdentifier) { app in
                Button(app.localizedName ?? app.bundleIdentifier!) { add(app.bundleIdentifier!) }
            }
        }
        .fixedSize()
    }
}

/// Enregistreur de raccourci : cliquer, puis taper la combinaison (Échap annule, ⌫ efface).
struct KeyRecorder: View {
    @Binding var value: String
    var allowEmpty = true
    /// Ce qu'on lit quand il n'y a pas de raccourci.
    var emptyTitle = String(localized: "Enregistrer un raccourci")
    @StateObject private var state = RecorderState()

    var body: some View {
        let combo = KeyCombo(string: value)
        Button {
            state.recording ? state.stop() : state.start { new in
                if let new { value = new.string } else if allowEmpty { value = "" }
            }
        } label: {
            Group {
                if let combo, !state.recording {
                    KeyCap(text: combo.display)
                } else {
                    Text(state.recording ? String(localized: "Tapez le raccourci…") : emptyTitle)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(state.recording ? Nacre.glow : Color.secondary)
                }
            }
            .frame(minWidth: 150, minHeight: 20)
        }
        .onDisappear { state.stop() }
    }
}

final class RecorderState: ObservableObject {
    @Published private(set) var recording = false
    private var monitor: Any?

    /// Rappelle avec la combinaison, ou nil pour ⌫ (effacer). Échap annule sans rien changer.
    func start(_ done: @escaping (KeyCombo?) -> Void) {
        stop()
        recording = true
        // Les raccourcis de l'app sont relâchés le temps de la saisie : la combinaison arrive ici au lieu d'agir.
        ShortcutStore.shared.suspend()
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            switch event.keyCode {
            case 53: self.stop()
            case 51, 117: self.stop(); done(nil)
            default:
                guard let combo = KeyCombo.from(event) else { NSSound.beep(); return nil }
                self.stop()
                done(combo)
            }
            return nil
        }
    }

    func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        if recording { recording = false }
        ShortcutStore.shared.resume()
    }
}

// MARK: - Raccourcis modifiables

/// Réglages › Raccourcis : chaque raccourci global se change (clic, puis la combinaison), se désactive (⌫)
/// ou revient à sa valeur par défaut.
struct ShortcutsEditor: View {
    @ObservedObject var model: SettingsModel
    @ObservedObject private var store = ShortcutStore.shared
    /// Refus affiché sous la ligne : la combinaison tapée sert déjà à autre chose dans l'app.
    @ViewState private var refusals: [Shortcut: String] = [:]

    var body: some View {
        Section {
            LabeledContent("Lanceur") {
                KeyRecorder(value: Binding(get: { Settings.shared.launcherShortcut },
                                           set: { Settings.shared.launcherShortcut = $0 }), allowEmpty: false)
            }
            LabeledContent("Dictée") {
                HStack(spacing: 10) {
                    KeyCap(text: DictationShortcut.current.title)
                    Button("Changer…") { model.pane = .dictation }
                }
            }
        } footer: {
            Text("Cliquez sur un raccourci, puis tapez la nouvelle combinaison : avec ⌘, ⌃ ou ⌥, ou une touche de fonction seule. ⌫ le désactive, Échap annule.")
                .font(.system(size: 11)).foregroundStyle(.secondary)
        }
            .settingsAnchor("Lanceur")
        ForEach(Shortcut.Group.allCases) { group in
            Section(verbatim: group.title) {
                ForEach(group.shortcuts) { shortcut in row(shortcut) }
            }
        }
        Section {
            HStack {
                Button("Rétablir tous les raccourcis par défaut") {
                    store.resetAll()
                    refusals = [:]
                }
                .disabled(!store.hasCustom)
                Spacer()
                Button("Tous les raccourcis…") { (NSApp.delegate as? AppDelegate)?.showShortcuts() }
                    .buttonStyle(.link)
            }
        }
            .settingsAnchor("Rétablir tous les raccourcis par défaut")
    }

    private func note(_ shortcut: Shortcut) -> String? {
        if let refusal = refusals[shortcut] { return refusal }
        if store.unavailable.contains(shortcut), let combo = store.combo(shortcut) {
            return String(localized: "\(combo.display) est réservé par macOS ou déjà pris : choisissez-en un autre.")
        }
        return nil
    }

    private func row(_ shortcut: Shortcut) -> some View {
        LabeledContent {
            HStack(spacing: 8) {
                if store.isCustom(shortcut) {
                    Button {
                        if let owner = store.reset(shortcut) {
                            refusals[shortcut] = String(localized: "\(shortcut.defaultCombo.display) sert maintenant à « \(owner) ».")
                        } else {
                            refusals[shortcut] = nil
                        }
                    } label: {
                        Image(systemName: "arrow.uturn.backward")
                    }
                    .buttonStyle(.borderless)
                    .named("Revenir à \(shortcut.defaultCombo.display)")
                }
                KeyRecorder(value: Binding(get: { store.combo(shortcut)?.string ?? "" },
                                           set: { change(shortcut, to: $0) }),
                            emptyTitle: String(localized: "Désactivé"))
            }
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(shortcut.title)
                if let note = note(shortcut) {
                    Text(note).font(.system(size: 11)).foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private func change(_ shortcut: Shortcut, to value: String) {
        let combo = KeyCombo(string: value)
        if let combo, let owner = store.set(shortcut, to: combo) {
            refusals[shortcut] = String(localized: "\(combo.display) sert déjà à « \(owner) ».")
        } else {
            if combo == nil { store.set(shortcut, to: nil) }
            refusals[shortcut] = nil
        }
    }
}

// MARK: - Export de l'historique

enum HistoryExport {
    /// Écrit les 90 derniers jours en CSV dans « Leurenn/Exports » et l'affiche dans le Finder.
    static func run() {
        let tracker = ActivityTracker.shared
        let segments = PeriodStats.lastDays(90, today: tracker.log, todaySegments: tracker.segments)
        let day = DateFormatter(), time = DateFormatter()
        day.dateFormat = "yyyy-MM-dd"
        time.dateFormat = "HH:mm:ss"
        func field(_ s: String?) -> String {
            let v = (s ?? "").replacingOccurrences(of: "\"", with: "\"\"")
            return v.contains(";") || v.contains("\"") || v.contains("\n") ? "\"\(v)\"" : v
        }
        var lines = [String(localized: "date;début;fin;minutes;app;site;titre;adresse;catégorie;type;projet")]
        for seg in segments {
            let category = seg.key.category
            let kind: String
            switch category.kind { case .work: kind = String(localized: "travail"); case .neutral: kind = String(localized: "neutre"); case .distraction: kind = String(localized: "distraction") }
            lines.append([day.string(from: seg.start), time.string(from: seg.start), time.string(from: seg.end),
                          String(format: "%.1f", seg.duration / 60).replacingOccurrences(of: ".", with: ","),
                          field(seg.app), field(seg.site), field(seg.title), field(seg.url ?? seg.domain),
                          category.title, kind, field(ProjectStore.shared.project(for: seg)?.name)].joined(separator: ";"))
        }
        let folder = NotesStorage.folder.appendingPathComponent("Exports", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent("Historique \(day.string(from: Date())).csv")
        try? lines.joined(separator: "\n").write(to: url, atomically: true, encoding: .utf8)
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }
}

// MARK: - Bibliothèques

/// Ajout d'un dossier en trois temps (choisir, nommer, importer), puis la liste des bibliothèques.
/// Rien n'est indexé avant « Importer ».
final class LibraryDraft: ObservableObject {
    @Published var path: String?
    @Published var name = ""
    @Published var keyword = ""
    @Published var types = DocLibrary.defaultTypes
    @Published var found: Int?

    func choose(_ url: URL) {
        path = url.path
        name = url.lastPathComponent
        keyword = DocLibrary.keyword(from: url.lastPathComponent)
        recount()
    }

    func recount() {
        guard let path else { return }
        found = nil
        let types = self.types
        DispatchQueue.global(qos: .userInitiated).async {
            let n = LibraryStore.count(path: path, types: types)
            DispatchQueue.main.async { if self.path == path && self.types == types { self.found = n } }
        }
    }

    func reset() { path = nil; name = ""; keyword = ""; types = DocLibrary.defaultTypes; found = nil }
}

private struct LibrariesSettings: View {
    @ObservedObject var store: LibraryStore
    @StateObject private var draft = LibraryDraft()

    var body: some View {
        if draft.path != nil {
            Section {
                LabeledContent("Dossier") {
                    Text(ShellSession.abbreviate(draft.path ?? "")).font(.system(size: 12, design: .monospaced))
                        .lineLimit(1).truncationMode(.middle)
                }
                LabeledContent("Fichiers trouvés") {
                    if let found = draft.found { Text("\(found)") } else { ProgressView().controlSize(.small) }
                }
                LabeledContent("Nom") {
                    TextField("", text: $draft.name).textFieldStyle(.roundedBorder).frame(width: 240)
                }
                LabeledContent("Mot-clé dans le lanceur") {
                    TextField("", text: $draft.keyword).textFieldStyle(.roundedBorder).frame(width: 140)
                        .font(.system(size: 12, design: .monospaced))
                }
                HStack(spacing: 8) {
                    Text("Types de fichiers")
                    Spacer()
                    ForEach(DocLibrary.kinds, id: \.id) { kind in
                        let on = draft.types.contains(kind.id)
                        Button {
                            if on { draft.types.removeAll { $0 == kind.id } } else { draft.types.append(kind.id) }
                            draft.recount()
                        } label: {
                            Text(kind.title).font(.system(size: 12, weight: .semibold))
                                .padding(.horizontal, 10).frame(height: 26)
                                .background(Capsule().fill(on ? brandColor.opacity(0.55) : Color.white.opacity(0.08)))
                        }
                        .buttonStyle(.plain)
                    }
                }
                HStack {
                    Spacer()
                    Button("Annuler") { draft.reset() }
                    Button("Importer") {
                        if let path = draft.path {
                            store.add(path: path, name: draft.name, keyword: draft.keyword, types: draft.types)
                        }
                        draft.reset()
                    }
                    .keyboardShortcut(.defaultAction)
                    .disabled(draft.types.isEmpty || draft.found == 0)
                }
            } header: {
                Text("Nouvelle bibliothèque")
            } footer: {
                Text("L'indexation tourne en arrière-plan. Vous pouvez chercher dès les premiers fichiers ; les fichiers eux-mêmes ne sont ni copiés ni modifiés.")
            }
                .settingsAnchor("Nouvelle bibliothèque")
        }

        Section {
            if store.libraries.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "folder.badge.plus").font(.system(size: 22, weight: .semibold))
                        .frame(width: 48, height: 48).background(Circle().fill(Color.white.opacity(0.08)))
                    Text("Aucune bibliothèque pour l'instant").font(Nacre.display(15))
                    Text("Glissez un dossier ici ou choisissez-le : cours, documentation, notes.")
                        .font(.system(size: 12)).foregroundStyle(.secondary)
                    chooseButton
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 14)
            } else {
                ForEach(store.libraries) { lib in LibraryRow(store: store, library: lib) }
                HStack { chooseButton; Spacer() }
            }
        } header: {
            Text("Vos bibliothèques")
        } footer: {
            Text("Dans le lanceur : « ? » puis votre question cherche partout ; le mot-clé suivi d'une espace cherche dans une seule bibliothèque. Leurenn garde seulement un index local, sur ce Mac ; retirer une bibliothèque efface son index, jamais vos fichiers. Un fichier ajouté, modifié ou supprimé est pris en compte tout seul, en quelques secondes.")
        }
            .settingsAnchor("Vos bibliothèques")
        .onDrop(of: [.fileURL], isTargeted: nil) { providers in
            guard let provider = providers.first else { return false }
            _ = provider.loadObject(ofClass: URL.self) { url, _ in
                var isDir: ObjCBool = false
                guard let url, FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue else { return }
                DispatchQueue.main.async { draft.choose(url) }
            }
            return true
        }
    }

    private var chooseButton: some View {
        Button("Choisir un dossier…") {
            let panel = NSOpenPanel()
            panel.canChooseDirectories = true
            panel.canChooseFiles = false
            panel.allowsMultipleSelection = false
            panel.prompt = String(localized: "Choisir")
            panel.message = String(localized: "Choisissez le dossier à rendre consultable depuis le lanceur.")
            if panel.runModal() == .OK, let url = panel.url { draft.choose(url) }
        }
    }
}

private struct LibraryRow: View {
    @ObservedObject var store: LibraryStore
    let library: DocLibrary

    var body: some View {
        let progress = store.progress[library.id]
        HStack(spacing: 12) {
            Image(systemName: "books.vertical.fill").font(.system(size: 14, weight: .semibold)).foregroundStyle(.white)
                .frame(width: 34, height: 34).background(Circle().fill(Color.green.opacity(library.enabled ? 0.5 : 0.18)))
            VStack(alignment: .leading, spacing: 2) {
                Text(library.name).font(.system(size: 13.5, weight: .semibold))
                Text(ShellSession.abbreviate(library.path)).font(.system(size: 11)).foregroundStyle(.secondary)
                    .lineLimit(1).truncationMode(.middle)
                if let progress, progress.total > 0 {
                    ProgressView(value: Double(progress.done), total: Double(max(progress.total, 1))).frame(width: 180)
                }
                Text(LibraryStatus.text(library, progress)).font(.system(size: 11)).foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            WordTag(text: library.keyword)
            Toggle("", isOn: Binding(get: { library.enabled },
                                     set: { on in store.update(library.id) { $0.enabled = on }; if on { store.index(library.id) } }))
                .labelsHidden()
            Menu {
                Button("Réindexer maintenant") { store.index(library.id) }
                Menu("Types de fichiers") {
                    ForEach(DocLibrary.kinds, id: \.id) { kind in
                        Toggle(kind.title, isOn: Binding(
                            get: { library.types.contains(kind.id) },
                            set: { on in store.setTypes(library.id, on ? library.types + [kind.id] : library.types.filter { $0 != kind.id }) }))
                    }
                }
                Button("Afficher dans le Finder") {
                    NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: library.path)])
                }
                Divider()
                Button("Retirer la bibliothèque", role: .destructive) { store.remove(library.id) }
            } label: {
                Image(systemName: "ellipsis").frame(width: 24, height: 24)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
        }
    }
}

// MARK: - IA

/// Saisie d'une clé : jamais affichée une fois enregistrée.
final class KeyDraft: ObservableObject {
    let provider: AIProvider
    @Published var key = ""
    @Published var location: KeyVault.Location?
    @Published var replacing = false
    @Published var error: String?

    @Published var masked = ""

    init(_ provider: AIProvider) {
        self.provider = provider
        location = KeyVault.location(provider)
        if location != nil { mask(KeyVault.read(provider)) }
    }

    private func mask(_ key: String?) {
        guard let key, key.count > 8 else { masked = "••••"; return }
        let head = provider == .claude ? String(key.prefix(7)) : ""
        masked = head + "••••" + key.suffix(4)
    }

    func save() {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        if provider == .claude, !trimmed.hasPrefix("sk-ant-") {
            error = String(localized: "Une clé API Claude commence par « sk-ant- ».")
            return
        }
        guard trimmed.count >= (provider == .local ? 4 : 20) else { error = String(localized: "Cette clé paraît incomplète."); return }
        if let stored = KeyVault.save(trimmed, for: provider) {
            mask(trimmed); key = ""; location = stored; replacing = false; error = nil
        } else {
            error = String(localized: "Le Trousseau n'a pas accepté la clé.")
        }
    }

    func remove() { KeyVault.delete(provider); location = nil; replacing = false }
}

/// La clé du fournisseur choisi, juste sous le sélecteur : enregistrée dans le Trousseau,
/// puis affichée masquée avec Modifier et Supprimer.
private struct KeyField: View {
    @StateObject var draft: KeyDraft
    var optional = false

    init(_ provider: AIProvider, optional: Bool = false) {
        _draft = StateObject(wrappedValue: KeyDraft(provider))
        self.optional = optional
    }

    var body: some View {
        LabeledContent {
            HStack(spacing: 8) {
                if draft.location != nil, !draft.replacing {
                    Text(draft.masked).font(.system(size: 12, design: .monospaced)).foregroundStyle(.secondary)
                    Button("Modifier") { draft.replacing = true }
                    Button("Supprimer", role: .destructive) { draft.remove() }
                } else {
                    SecureField(draft.provider.placeholder, text: $draft.key).textFieldStyle(.roundedBorder)
                        .frame(minWidth: 150, idealWidth: 210, maxWidth: 230)
                        .onSubmit { draft.save() }
                    Button("Enregistrer") { draft.save() }.disabled(draft.key.isEmpty).fixedSize()
                        .buttonStyle(NacreButtonStyle(prominent: true))
                    if draft.replacing { Button("Annuler") { draft.replacing = false; draft.key = "" }.fixedSize() }
                }
            }
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(optional ? String(localized: "Clé (facultative)") : String(localized: "Clé API"))
                Group {
                    if let error = draft.error {
                        Text(error).foregroundStyle(.orange)
                    } else if let location = draft.location {
                        Label(location == .icloud ? String(localized: "Trousseau iCloud") : String(localized: "Trousseau de ce Mac"),
                              systemImage: location == .icloud ? "icloud.fill" : "key.fill")
                            .foregroundStyle(.secondary)
                    } else {
                        Text(draft.provider.console).foregroundStyle(.secondary)
                    }
                }
                .font(.system(size: 11))
            }
        }
    }
}

/// Résultat d'un bouton « Tester ».
final class ProviderTest: ObservableObject {
    @Published var running = false
    @Published var result: (ok: Bool, message: String)?

    func run(_ test: @escaping () async -> (ok: Bool, message: String)) {
        running = true
        result = nil
        Task {
            let outcome = await test()
            await MainActor.run { self.result = outcome; self.running = false }
        }
    }
}

private struct TestRow: View {
    let title: LocalizedStringKey
    let hint: LocalizedStringKey
    @ObservedObject var test: ProviderTest
    let action: () -> Void

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            if let result = test.result {
                Label(result.message, systemImage: result.ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                    .font(.system(size: 12)).foregroundStyle(result.ok ? Color.green : Color.orange)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text(test.running ? "Test en cours…" : hint)
                    .font(.system(size: 12)).foregroundStyle(.secondary)
            }
            Spacer()
            if test.running { ProgressView().controlSize(.small) }
            Button(title, action: action).disabled(test.running)
        }
    }
}

/// Modèles installés sur le serveur local, lus à la demande.
final class LocalModels: ObservableObject {
    @Published var names: [String] = []
    @Published var status: String?
    @Published var ok = false
    private let base: () -> String
    init(base: @escaping () -> String) { self.base = base }

    func refresh() {
        status = String(localized: "Connexion…")
        let base = base()
        Task {
            do {
                let found = try await LocalServer.models(base: base)
                await MainActor.run {
                    self.names = found; self.ok = true
                    self.status = found.isEmpty ? String(localized: "Serveur joignable, mais aucun modèle installé.")
                        : found.count > 1 ? String(localized: "Serveur joignable · \(found.count) modèles")
                        : String(localized: "Serveur joignable · \(found.count) modèle")
                }
            } catch {
                await MainActor.run { self.names = []; self.ok = false; self.status = error.localizedDescription }
            }
        }
    }
}

/// Ce que coûte une écoute : quand l'IA rédige, et avec quel modèle.
private struct ListeningSettings: View {
    @ObservedObject var memory: AnswerMemory
    @AppStorage(AnswerThrift.key) private var thrift = AnswerThrift.off.rawValue
    @AppStorage(ListeningModel.key) private var model = ""

    var body: some View {
        Section {
            Picker("Économiser l'IA", selection: $thrift) {
                ForEach(AnswerThrift.allCases, id: \.rawValue) { Text($0.title).tag($0.rawValue) }
            }
            if SuggestionDesk.usesClaude { Picker("Modèle de l'écoute", selection: $model) { ListeningModelChoices() } }
            if !memory.answers.isEmpty || memory.spared > 0 {
                LabeledContent("Réponses en mémoire", value: "\(memory.answers.count)")
                LabeledContent("Rédactions évitées", value: "\(memory.spared)")
                Button("Vider la mémoire") { memory.clear() }.disabled(memory.answers.isEmpty)
            }
        } header: {
            Text("Écoute")
        } footer: {
            Text("Mémoire : une question déjà posée retrouve sa réponse, même dite autrement. Au besoin, une petite demande à l'IA (Haiku, avec Claude) vérifie que c'est bien la même question. La réponse est oubliée si vos documents ont changé. Extraits : le passage qui en parle s'affiche tel quel, et l'IA ne rédige que si vous le demandez. La mémoire ne garde que des réponses appuyées sur vos documents ; elle reste sur ce Mac. Haiku suffit souvent pour l'écoute : c'est le plus rapide et de loin le moins cher.")
        }
            .settingsAnchor("Écoute")
    }
}

private struct AISettings: View {
    @ObservedObject var vectors: VectorStore
    @StateObject private var local = LocalModels { LocalServer.baseURL }
    @StateObject private var embedServer = LocalModels { LocalServer.embeddingURL }
    @AppStorage("localEmbeddingURL") private var localEmbeddingURL = ""
    @AppStorage("googleEmbeddingModel") private var googleEmbeddingModel = "gemini-embedding-2"
    @StateObject private var answerTest = ProviderTest()
    @StateObject private var rerankTest = ProviderTest()
    @AppStorage("answerMode") private var answerMode = "simple"
    @AppStorage("deepCheckQuotes") private var deepCheckQuotes = true
    @AppStorage("deepContradictor") private var deepContradictor = true
    @AppStorage("deepVerifyAI") private var deepVerifyAI = true
    @AppStorage("deepReport") private var deepReport = true
    @AppStorage("rerankProvider") private var rerankProvider = "off"
    @AppStorage("rerankURL") private var rerankURL = ""
    @AppStorage("rerankModel") private var rerankModel = "bge-reranker-v2-m3"
    @StateObject private var embedTest = ProviderTest()
    @AppStorage("claudeEnabled") private var answersEnabled = false
    @AppStorage("answerImages") private var answerImages = true
    @AppStorage("answerWeb") private var answerWeb = true
    @AppStorage("answerVisuals") private var answerVisuals = true
    @AppStorage("answerProjects") private var answerProjects = true
    @AppStorage("chatEnabled") private var chatEnabled = true
    @AppStorage("chatInstructions") private var chatInstructions = ""
    @AppStorage("answerLinks") private var answerLinks = true
    @AppStorage("answerProvider") private var answerProvider = "claude"
    @AppStorage("visionProvider") private var visionProvider = "auto"
    @AppStorage("claudeModel") private var claudeModel = ClaudeConfig.defaultModel
    @AppStorage("localChatModel") private var localChatModel = "qwen3:8b"
    @AppStorage("embeddingsEnabled") private var embeddingsEnabled = false
    @AppStorage("embeddingProvider") private var embeddingProvider = "local"
    @AppStorage("embeddingModel") private var embeddingModel = EmbeddingConfig.defaultModel
    @AppStorage("localEmbeddingModel") private var localEmbeddingModel = "mxbai-embed-large"
    @AppStorage("localURL") private var localURL = LocalServer.defaultURL

    var body: some View {
        Section {
            Toggle("Rédiger une réponse avec ses sources", isOn: $answersEnabled)
            if answersEnabled {
                LabeledContent("Fournisseur") {
                    Picker("", selection: $answerProvider) {
                        Text("Claude (API d'Anthropic)").tag("claude")
                        Text("Gemini (Google AI Studio)").tag("gemini")
                        Text("Modèle local").tag("local")
                    }
                    .labelsHidden().frame(width: 330)
                }
                if answerProvider == "local" {
                    addressField($localURL, placeholder: LocalServer.defaultURL, server: local)
                    KeyField(.local, optional: true)
                } else if answerProvider == "gemini" {
                    KeyField(.google)
                } else {
                    KeyField(.claude)
                }
                if answerProvider != "local" {
                    Toggle("Montrer à l'IA les images trouvées", isOn: $answerImages)
                        .help(String(localized: "Les images des deux premiers passages (un schéma, la capture d'une note) partent avec la question : l'IA les décrit au lieu de s'en tenir au texte lu dedans."))
                }
                if embeddingsEnabled {
                    Toggle("Ajouter les documents liés", isOn: $answerLinks)
                        .help(String(localized: "Deux passages au plus, pris dans d'autres documents qui traitent du même sujet que les premiers résultats, partent aussi avec la question."))
                }
                if answerProvider == "claude" {
                    Toggle("Chercher sur le Web quand vos documents ne répondent pas", isOn: $answerWeb)
                        .help(String(localized: "Pour une question posée depuis le lanceur sans passage à l'appui, Claude peut lancer jusqu'à \(ClaudeConfig.webSearchCount) recherches sur le Web et cite les pages. Anthropic facture chaque recherche environ 1 centime de dollar, en plus de la réponse."))
                }
                Toggle("Dessiner des schémas et des graphiques", isOn: $answerVisuals)
                    .help(String(localized: "Quand un dessin se comprend mieux qu'un texte, l'IA écrit un schéma Mermaid et Leurenn le dessine sur ce Mac. Demandez-le aussi vous-même : « fais-moi le schéma de… »."))
                Toggle("Répondre sur mes projets (réunions, tâches, documents, agenda)", isOn: $answerProjects)
                    .help(String(localized: "Quand votre question cite un projet, des extraits de ses réunions, tâches, post-it, documents et rendez-vous partent à l'IA choisie. Avec un modèle local, rien ne sort de chez vous."))
                LabeledContent("Modèle") {
                    if answerProvider == "claude" {
                        Picker("", selection: Binding(get: { ClaudeConfig.offered(claudeModel) }, set: { claudeModel = $0 })) {
                            ForEach(ClaudeConfig.models, id: \.id) { m in Text("\(m.name) — \(m.note)").tag(m.id) }
                        }
                        .labelsHidden().frame(width: 330)
                    } else if answerProvider == "gemini" {
                        Text(ClaudeConfig.geminiModel).foregroundStyle(.secondary)
                    } else {
                        modelField($localChatModel, choices: local.names.filter { !LocalServer.looksLikeEmbedder($0) })
                    }
                }
                if answerProvider == "local" { serverProblem(local) }
                TestRow(title: "Tester", hint: "Vérifie la clé ou le serveur, sans rien rédiger ni facturer.", test: answerTest) { answerTest.run { await ClaudeConfig.test() } }
                    .onChange(of: answerProvider) { _ in answerTest.result = nil }
            }
        } header: {
            Text("Réponses")
        } footer: {
            Text(answerProvider == "gemini"
                 ? String(localized: "Dans le lanceur, ⇥ envoie votre question et les \(ClaudeConfig.passageCount) meilleurs passages (jamais vos fichiers entiers) à Gemini par Google AI Studio : il rédige une réponse courte et cite ses sources par leur numéro. L'offre gratuite suffit ; Google peut alors utiliser les passages envoyés pour améliorer ses produits : préférez Claude ou un modèle local pour des documents confidentiels.")
                 : answerProvider == "claude"
                 ? String(localized: "Dans le lanceur, ⇥ envoie votre question et les \(ClaudeConfig.passageCount) meilleurs passages (jamais vos fichiers entiers) à l'API d'Anthropic : Claude rédige une réponse courte et cite ses sources. Facturé sur votre compte de la Console Claude.")
                 : String(localized: "Dans le lanceur, ⇥ fait rédiger la réponse par un modèle local (par exemple qwen3:8b), à partir des \(ClaudeConfig.passageCount) meilleurs passages numérotés. Gratuit et privé ; plus lent et moins précis que Claude sur un Mac portable. Adresse : Ollama (localhost:11434/v1), LM Studio (localhost:1234/v1), llama.cpp ou vLLM, sur ce Mac ou une machine de votre réseau."))
        }
            .settingsAnchor("Réponses")
        .onAppear {
            if local.status == nil { local.refresh() }
            if embedServer.status == nil { embedServer.refresh() }
        }

        if answersEnabled { modeSection }

        Section {
            Toggle("Discuter avec l'IA dans une fenêtre", isOn: $chatEnabled)
                .onChange(of: chatEnabled) { _ in
                    ShortcutStore.shared.register(.chat)
                    NotificationCenter.default.post(name: .settingsChanged, object: nil)
                }
            if chatEnabled {
                // Avec les réponses du lanceur, les clés se règlent dans la section du dessus.
                if !answersEnabled {
                    KeyField(.claude, optional: true)
                    KeyField(.google, optional: true)
                }
                LabeledContent("Ce que l'IA doit savoir de vous") {
                    TextField("", text: $chatInstructions, prompt: Text("Je suis architecte, réponds court…"), axis: .vertical).lineLimit(2...6).labelsHidden().frame(width: 330)
                }
                .help(String(localized: "Ajouté à chaque message de vos discussions."))
                LabeledContent("Historique") {
                    HStack {
                        Button("Ouvrir les discussions") { ChatWindowController.shared.show() }
                        Button("Afficher les fichiers") {
                            try? FileManager.default.createDirectory(at: ChatStore.folder, withIntermediateDirectories: true)
                            NSWorkspace.shared.open(ChatStore.folder)
                        }
                    }
                }
            }
        } header: {
            Text("Discussions")
        } footer: {
            Text("Une fenêtre pour échanger longuement avec Claude, Gemini ou un modèle local : images, documents, schémas, recherche Web. Le modèle se choisit sous chaque message et les clés sont celles de cette page. L'historique reste sur ce Mac ; à chaque message, la discussion repart au modèle choisi, avec ses images récentes. Un titre court est demandé au même fournisseur après la première réponse.")
        }
            .settingsAnchor("Discussions")

        Section {
            LabeledContent("Fournisseur") {
                Picker("", selection: $visionProvider) {
                    Text("Automatique : Claude, sinon Gemini").tag("auto")
                    Text("Claude (API d'Anthropic)").tag("claude")
                    Text("Gemini (Google AI Studio)").tag("gemini")
                }
                .labelsHidden().frame(width: 330)
            }
            switch visionProvider {
            case "claude": KeyField(.claude)
            case "gemini": KeyField(.google)
            default:
                LabeledContent("Utilisé") {
                    Text(KeyVault.has(.claude) ? "Claude" : KeyVault.has(.google) ? String(localized: "Gemini (pas de clé Claude)")
                         : String(localized: "Aucun : ajoutez une clé Claude ou Gemini"))
                        .foregroundStyle(.secondary)
                }
            }
        } header: {
            Text("Capture d'écran et prompteur")
        } footer: {
            Text(visionProvider == "gemini" || (visionProvider == "auto" && !KeyVault.has(.claude))
                 ? "Le bouton Capture du lanceur et la préparation des questions du prompteur passent par Gemini (\(ClaudeConfig.geminiModel)). L'offre gratuite d'AI Studio suffit ; Google peut alors utiliser captures et notes pour améliorer ses produits : évitez d'y mettre des données confidentielles."
                 : "Le bouton Capture du lanceur et la préparation des questions du prompteur passent par l'API d'Anthropic : Claude explique ce qu'il voit, ou anticipe les questions du public à partir de vos notes. Facturé sur votre compte de la Console Claude. Toujours une API en ligne, jamais le modèle local.")
        }
            .settingsAnchor("Capture d'écran et prompteur")

        Section {
            Toggle("Chercher aussi par le sens", isOn: $embeddingsEnabled)
                .onChange(of: embeddingsEnabled) { _ in changed() }
            if embeddingsEnabled {
                LabeledContent("Fournisseur") {
                    Picker("", selection: $embeddingProvider) {
                        Text("Modèle local").tag("local")
                        Text("Google AI Studio (Gemini)").tag("google")
                        Text("Voyage AI (MongoDB)").tag("voyage")
                    }
                    .labelsHidden().frame(width: 330)
                    .onChange(of: embeddingProvider) { _ in changed() }
                }
                switch embeddingProvider {
                case "local":
                    addressField($localEmbeddingURL, placeholder: LocalServer.defaultURL, server: embedServer)
                    KeyField(.local, optional: true)
                case "google": KeyField(.google).id("google")
                default: KeyField(.voyage).id("voyage")
                }
                LabeledContent("Modèle") {
                    if embeddingProvider == "voyage" {
                        Picker("", selection: $embeddingModel) {
                            ForEach(EmbeddingConfig.models, id: \.id) { m in Text("\(m.name) — \(m.note)").tag(m.id) }
                        }
                        .labelsHidden().frame(width: 330)
                        .onChange(of: embeddingModel) { _ in changed() }
                    } else if embeddingProvider == "google" {
                        Picker("", selection: $googleEmbeddingModel) {
                            ForEach(EmbeddingConfig.googleModels, id: \.id) { m in Text("\(m.name) — \(m.note)").tag(m.id) }
                        }
                        .labelsHidden().frame(width: 330)
                        .onChange(of: googleEmbeddingModel) { _ in changed() }
                    } else {
                        modelField($localEmbeddingModel, choices: embedServer.names.filter(LocalServer.looksLikeEmbedder))
                            .onChange(of: localEmbeddingModel) { _ in changed() }
                    }
                }
                if embeddingProvider == "local" { serverProblem(embedServer) }
                TestRow(title: "Tester", hint: "Vectorise une phrase d'essai avec ce modèle.", test: embedTest) { embedTest.run { await Embedder.test() } }
                    .onChange(of: embeddingProvider) { _ in embedTest.result = nil }
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(status).font(.system(size: 12.5))
                        if let p = vectors.progress, p.total > 0 {
                            ProgressView(value: Double(p.done), total: Double(p.total)).frame(width: 240)
                        }
                        if let error = vectors.lastError {
                            Text(error).font(.system(size: 11.5)).foregroundStyle(.orange)
                        }
                    }
                    Spacer()
                    if vectors.isRunning {
                        Button("Arrêter") { vectors.stop() }
                    } else {
                        Button("Vectoriser maintenant") { vectors.sync() }.disabled(!EmbeddingConfig.ready)
                            .buttonStyle(NacreButtonStyle(prominent: true))
                    }
                }
            }
        } header: {
            Text("Recherche par le sens")
        } footer: {
            Text(embeddingProvider == "google"
                 ? String(localized: "Retrouve un passage même quand vos mots diffèrent des siens. Chaque passage est envoyé une fois à la Gemini API de Google pour calculer son vecteur, puis seule votre question part. Avec l'offre gratuite d'AI Studio, Google peut utiliser ces textes pour améliorer ses produits et limite le nombre de demandes par minute (la vectorisation patiente puis reprend) : n'y mettez pas de documents confidentiels. L'offre payante n'a pas cette clause.")
                 : embeddingProvider == "voyage"
                 ? String(localized: "Retrouve un passage même quand vos mots diffèrent des siens. Chaque passage est envoyé une fois à Voyage AI (MongoDB) pour calculer son vecteur, puis seule votre question part, à chaque recherche. Les vecteurs restent sur ce Mac ; facturé sur votre compte Atlas.")
                 : String(localized: "Retrouve un passage même quand vos mots diffèrent des siens, sans rien envoyer hors de chez vous. Pour des documents en français, préférez un modèle multilingue comme bge-m3 : avec Ollama sur ce Mac (ollama pull bge-m3, adresse vide), ou sur une autre machine avec un serveur TEI (son adresse, par exemple http://192.168.1.20:8080/v1). Cette adresse peut différer de celle des réponses."))
        }
            .settingsAnchor("Recherche par le sens")

        Section {
            LabeledContent("Reranker") {
                Picker("", selection: $rerankProvider) {
                    Text("Aucun").tag("off")
                    Text("Serveur local (TEI, Infinity, llama.cpp…)").tag("local")
                    Text("Voyage AI (MongoDB)").tag("voyage")
                }
                .labelsHidden().frame(width: 330)
                .onChange(of: rerankProvider) { _ in rerankTest.result = nil }
            }
            if rerankProvider == "local" {
                LabeledContent("Adresse") {
                    TextField("http://192.168.1.20:8081", text: $rerankURL).textFieldStyle(.roundedBorder).frame(width: 330)
                        .font(.system(size: 12, design: .monospaced))
                }
                LabeledContent("Modèle") {
                    TextField("bge-reranker-v2-m3", text: $rerankModel).textFieldStyle(.roundedBorder).frame(width: 330)
                        .font(.system(size: 12, design: .monospaced))
                }
            } else if rerankProvider == "voyage" {
                KeyField(.voyage).id("voyage-rerank")
            }
            if rerankProvider != "off" {
                TestRow(title: "Tester", hint: "Classe trois passages d'essai : le bon doit passer premier.", test: rerankTest) {
                    rerankTest.run { await Reranker.test() }
                }
            }
        } header: {
            Text("Reclasser les meilleurs passages")
        } footer: {
            Text(rerankProvider == "voyage"
                 ? String(localized: "Voyage relit la question avec les \(RerankConfig.candidates) premiers passages et garde les plus pertinents pour la réponse. Seuls ces extraits et la question partent, à chaque recherche ; facturé sur votre compte Atlas.")
                 : String(localized: "Un reranker relit la question avec chacun des \(RerankConfig.candidates) premiers passages et les reclasse : la réponse s'appuie sur les plus pertinents, même sans recherche par le sens. Pour du français, bge-reranker-v2-m3 avec un serveur TEI sur une machine du réseau. Si le reranker ne répond pas, le classement habituel reste."))
        }
            .settingsAnchor("Reclasser les meilleurs passages")

        Section {
        } footer: {
            Text("Les clés API restent dans le Trousseau Apple, jamais dans les préférences ni dans le dépôt. Le Trousseau iCloud (synchronisé entre vos appareils) n'est ouvert par macOS qu'aux apps signées avec un compte développeur Apple ; sinon la clé reste dans le trousseau de ce Mac, sauvegardé par Time Machine. Vous la retrouvez dans l'app Mots de passe, sous « Leurenn ».")
        }
    }

    private var mode: AnswerMode { AnswerMode(rawValue: answerMode) ?? .simple }

    private var modeSection: some View {
        Section {
            LabeledContent("Mode") {
                Picker("", selection: $answerMode) {
                    ForEach(AnswerMode.allCases) { Text($0.title).tag($0.rawValue) }
                }
                .pickerStyle(.segmented).labelsHidden().frame(width: 330)
            }
            if mode != .simple {
                step("Analyste", "construit une réponse argumentée sur \(DeepConfig.passageCount) passages", on: .constant(true), fixed: true)
                step("Contrôle des extraits", "chaque citation retrouvée mot pour mot dans sa source, sans appel à l'IA", on: $deepCheckQuotes)
            }
            if mode == .expert {
                step("Contradicteur", "cherche ce qui fragilise la réponse : passages contraires, exceptions, sources datées", on: $deepContradictor)
                step("Vérification par l'IA", "relit chaque affirmation avec le passage cité", on: $deepVerifyAI)
                step("Rapport Markdown", "écrit dans le dossier Rapports de vos notes", on: $deepReport)
            }
        } header: {
            Text("Mode de réponse")
        } footer: {
            Text(mode == .simple
                 ? String(localized: "Une réponse courte sur les \(ClaudeConfig.passageCount) meilleurs passages, en un seul appel. Les commandes « Réponses : mode… » du lanceur changent de mode à tout moment. Dans la recherche, depuis:2025 ou avant:2024-06 ne garde que les fichiers modifiés dans l'intervalle.")
                 : DeepConfig.calls(mode) > 1
                 ? String(localized: "\(DeepConfig.calls(mode)) appels à l'IA par question, sur \(DeepConfig.passageCount) passages : plus lent et plus cher que le mode Simple (environ 30 s à 1 min). Les commandes « Réponses : mode… » du lanceur changent de mode à tout moment. Dans la recherche, depuis:2025 ou avant:2024-06 ne garde que les fichiers modifiés dans l'intervalle.")
                 : String(localized: "\(DeepConfig.calls(mode)) appel à l'IA par question, sur \(DeepConfig.passageCount) passages : plus lent et plus cher que le mode Simple (environ 30 s à 1 min). Les commandes « Réponses : mode… » du lanceur changent de mode à tout moment. Dans la recherche, depuis:2025 ou avant:2024-06 ne garde que les fichiers modifiés dans l'intervalle."))
        }
            .settingsAnchor("Mode de réponse")
    }

    private func step(_ title: LocalizedStringKey, _ detail: LocalizedStringKey, on: Binding<Bool>, fixed: Bool = false) -> some View {
        Toggle(isOn: on) {
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                Text(detail).font(.system(size: 11)).foregroundStyle(.secondary)
            }
        }
        .disabled(fixed)
    }

    /// Adresse d'un serveur local : la liste des modèles se relit dès qu'on valide.
    private func addressField(_ value: Binding<String>, placeholder: String, server: LocalModels) -> some View {
        LabeledContent("Adresse") {
            TextField(placeholder, text: value).textFieldStyle(.roundedBorder).frame(width: 330)
                .font(.system(size: 12, design: .monospaced))
                .onSubmit { server.refresh(); changed() }
        }
    }

    /// Seulement quand le serveur ne répond pas : le bouton Tester dit le reste.
    @ViewBuilder
    private func serverProblem(_ server: LocalModels) -> some View {
        if !server.ok, let status = server.status, status != String(localized: "Connexion…") {
            Label(status, systemImage: "exclamationmark.triangle.fill")
                .font(.system(size: 12)).foregroundStyle(.orange)
        }
    }

    /// Liste des modèles installés quand le serveur répond, sinon saisie libre.
    @ViewBuilder
    private func modelField(_ value: Binding<String>, choices: [String]) -> some View {
        if choices.isEmpty {
            TextField("nom du modèle", text: value).textFieldStyle(.roundedBorder).frame(width: 220)
                .font(.system(size: 12, design: .monospaced))
        } else {
            Picker("", selection: value) {
                ForEach(Array(Set(choices + [value.wrappedValue])).sorted(), id: \.self) { Text($0).tag($0) }
            }
            .labelsHidden().frame(width: 330)
        }
    }

    private func changed() {
        NotificationCenter.default.post(name: .aiSettingsChanged, object: nil)
    }

    private var status: String {
        if !EmbeddingConfig.ready {
            switch embeddingProvider {
            case "voyage": return String(localized: "Ajoutez d'abord une clé Voyage AI.")
            case "google": return String(localized: "Ajoutez d'abord une clé Google AI Studio.")
            default: return String(localized: "Indiquez l'adresse du serveur local.")
            }
        }
        if let p = vectors.progress { return String(localized: "Vectorisation : \(p.done) passages sur \(p.total)…") }
        if vectors.passageCount == 0 && vectors.vectorCount == 0 { return String(localized: "Prêt : les passages seront vectorisés au prochain passage.") }
        return String(localized: "\(vectors.vectorCount) passages vectorisés sur \(vectors.passageCount) · \(EmbeddingConfig.modelName)")
    }
}
