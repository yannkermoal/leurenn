import AppKit
import ServiceManagement
import SwiftUI

// MARK: - Rubriques

/// Rubriques de la fenêtre de réglages, comme dans les Réglages Système.
enum SettingsPane: String, CaseIterable, Identifiable {
    case general, updates
    case keys, cursor, drawing, effects
    case notes, dictation, meetings
    case tracking, focus, categories, projects, privacy

    var id: String { rawValue }

    var title: String {
        switch self {
        case .general: return "Général"
        case .updates: return "Mises à jour"
        case .keys: return "Touches"
        case .cursor: return "Curseur et clics"
        case .drawing: return "Dessin"
        case .effects: return "Projecteur, loupe, minuteur"
        case .notes: return "Post-it et tâches"
        case .dictation: return "Dictée"
        case .meetings: return "Réunions"
        case .tracking: return "Suivi du temps"
        case .focus: return "Concentration et pauses"
        case .categories: return "Catégories"
        case .projects: return "Projets et facturation"
        case .privacy: return "Confidentialité et données"
        }
    }

    var subtitle: String {
        switch self {
        case .general: return "Démarrage, raccourcis et dossier de vos notes."
        case .updates: return "Touch Present se tient à jour tout seul et vous montre les nouveautés."
        case .keys: return "Les touches tapées, affichées à l'écran pendant une présentation."
        case .cursor: return "Un halo autour du curseur et les clics bien visibles."
        case .drawing: return "Le comportement des dessins sur l'écran."
        case .effects: return "Les outils pour guider le regard du public."
        case .notes: return "Où sont enregistrés vos post-it et votre liste de tâches."
        case .dictation: return "Maintenez un raccourci, parlez, relâchez : le texte est collé là où vous écrivez."
        case .meetings: return "Enregistrez et transcrivez vos appels, avec un compte rendu résumé."
        case .tracking: return "Ce qui est compté dans Ma journée, et quand."
        case .focus: return "Sessions de concentration, pauses et écran anti-distraction."
        case .categories: return "Ce qui compte comme travail ou comme distraction."
        case .projects: return "Le temps passé par projet et client, prêt à facturer."
        case .privacy: return "Ce qui est enregistré, où, et comment l'effacer."
        }
    }

    var icon: String {
        switch self {
        case .general: return "gearshape.fill"
        case .updates: return "arrow.down.circle.fill"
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
        case .updates: return .blue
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
        ("Touch Present", [.general, .updates]),
        ("Présentation", [.keys, .cursor, .drawing, .effects]),
        ("Notes et voix", [.notes, .dictation, .meetings]),
        ("Temps et concentration", [.tracking, .focus, .categories, .projects, .privacy]),
    ]
}

// MARK: - Fenêtre

final class SettingsModel: ObservableObject {
    @Published var pane: SettingsPane? = .general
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
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 860, height: 620),
                             styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                             backing: .buffered, defer: false)
            w.title = "Réglages de Touch Present"
            w.titlebarAppearsTransparent = true
            w.titleVisibility = .hidden
            w.toolbar = NSToolbar(identifier: "TouchPresentSettings")
            w.toolbarStyle = .unified
            w.isReleasedWhenClosed = false
            w.minSize = NSSize(width: 720, height: 480)
            w.contentViewController = NSHostingController(rootView: SettingsRootView(model: model))
            w.setFrameAutosaveName("TouchPresentSettings")
            if !w.setFrameUsingName("TouchPresentSettings") { w.center() }
            w.delegate = self
            window = w
        }
        if #available(macOS 14.0, *) { NSApp.activate() } else { NSApp.activate(ignoringOtherApps: true) }
        window?.makeKeyAndOrderFront(nil)
    }
}

struct SettingsRootView: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        NavigationSplitView {
            List(selection: $model.pane) {
                ForEach(SettingsPane.groups, id: \.title) { group in
                    Section(group.title) {
                        ForEach(group.panes) { pane in
                            HStack(spacing: 9) {
                                PaneIcon(pane: pane, size: 22)
                                Text(pane.title).font(.system(size: 13))
                            }
                            .tag(pane)
                        }
                    }
                }
            }
            .listStyle(.sidebar)
            .navigationSplitViewColumnWidth(min: 210, ideal: 230, max: 280)
        } detail: {
            if let pane = model.pane {
                SettingsDetail(model: model, pane: pane)
                    .id(pane)
            } else {
                Text("Choisissez une rubrique").foregroundStyle(.secondary)
            }
        }
        .tint(brandColor)
    }
}

/// Icône colorée en carré arrondi, comme dans les Réglages Système.
private struct PaneIcon: View {
    let pane: SettingsPane
    let size: CGFloat

    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.27, style: .continuous)
            .fill(pane.color.gradient)
            .frame(width: size, height: size)
            .overlay(Image(systemName: pane.icon).font(.system(size: size * 0.5, weight: .semibold)).foregroundStyle(.white))
    }
}

// MARK: - Contenu d'une rubrique

private struct SettingsDetail: View {
    @ObservedObject var model: SettingsModel
    let pane: SettingsPane
    private var s: Settings { .shared }

    var body: some View {
        let _ = model.version
        Form {
            Section {
                HStack(spacing: 14) {
                    PaneIcon(pane: pane, size: 44)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(pane.title).font(.system(size: 17, weight: .semibold))
                        Text(pane.subtitle).font(.system(size: 12)).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(.vertical, 4)
            }
            content
        }
        .formStyle(.grouped)
        .toggleStyle(.switch)
        .navigationTitle(pane.title)
        .onAppear { if [.categories, .tracking].contains(pane) { model.loadRecent() } }
    }

    @ViewBuilder private var content: some View {
        switch pane {
        case .general: general
        case .updates: updates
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

    // MARK: Touch Present

    @ViewBuilder private var general: some View {
        Section("Démarrage") {
            Toggle("Ouvrir Touch Present au démarrage du Mac", isOn: Binding(
                get: { SMAppService.mainApp.status == .enabled },
                set: { on in
                    if on { try? SMAppService.mainApp.register() } else { try? SMAppService.mainApp.unregister() }
                    NotificationCenter.default.post(name: .settingsChanged, object: nil)
                }))
            Text("Conseillé : l'historique de Ma journée n'est complet que si l'app tourne toujours.")
                .font(.system(size: 11)).foregroundStyle(.secondary)
        }
        Section("Raccourcis") {
            ShortcutLine(keys: "⌃⌥D", text: "Dessiner sur l'écran")
            ShortcutLine(keys: "⌃⌥R", text: "Capturer une zone")
            ShortcutLine(keys: DictationShortcut.current.title, text: "Dicter (maintenir)")
            ShortcutLine(keys: "⌃⌥M", text: "Enregistrer une réunion")
            ShortcutLine(keys: "⌃⌥J", text: "Ma journée")
            ShortcutLine(keys: "⌃⌥F", text: "Session de concentration")
            Button("Tous les raccourcis…") { (NSApp.delegate as? AppDelegate)?.showShortcuts() }
                .buttonStyle(.link)
        }
        Section("À propos") {
            LabeledContent("Version", value: Updater.currentVersion)
            Button("Code source et licence MIT sur GitHub") { NSWorkspace.shared.open(Updater.repoURL) }
                .buttonStyle(.link)
        }
    }

    @ViewBuilder private var updates: some View {
        let updater = Updater.shared
        Section {
            LabeledContent("Version installée", value: Updater.currentVersion)
            Toggle("Rechercher les mises à jour automatiquement", isOn: bind(\.autoCheckUpdates))
            HStack {
                Button(updater.isChecking ? "Recherche…" : "Rechercher maintenant") { updater.check(manual: true) }
                    .disabled(updater.isChecking)
                Spacer()
                Text(updater.statusText).font(.system(size: 11)).foregroundStyle(.secondary)
            }
        }
        if let release = updater.available {
            Section("Touch Present \(release.version) est disponible") {
                ReleaseNotesView(markdown: release.notes)
                    .frame(maxHeight: 260)
                Button("Installer et relancer") { updater.install(release) }
                    .buttonStyle(.borderedProminent)
                    .disabled(updater.isInstalling)
            }
        }
        Section {
            Button("Voir les nouveautés de cette version") { updater.showCurrentNotes() }
            Text("La mise à jour est téléchargée depuis les versions publiées sur GitHub, puis installée à la place de l'app. macOS peut redemander certaines autorisations après une mise à jour.")
                .font(.system(size: 11)).foregroundStyle(.secondary)
        }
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
        Section {
            ForEach(s.excludedApps, id: \.self) { id in
                HStack(spacing: 8) {
                    AppIconView(bundleID: id)
                    Text(AppNames.name(id))
                    Spacer()
                    Button { s.excludedApps.removeAll { $0 == id } } label: {
                        Image(systemName: "minus.circle.fill").foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain).help("Retirer")
                }
            }
            RunningAppMenu(title: "Ajouter une app…", exclude: s.excludedApps) { s.excludedApps.append($0) }
        } header: {
            Text("Jamais affichées dans")
        } footer: {
            Text("Gestionnaires de mots de passe, banque… Les touches tapées dans ces apps ne s'affichent jamais.")
        }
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
                        .help(Palette.colors[i].name)
                    }
                }
            }
        }
    }

    @ViewBuilder private var drawing: some View {
        Section {
            Toggle("Effacer les dessins après 3 s", isOn: bind(\.autoFade))
            Toggle("Garder les dessins en quittant le mode dessin", isOn: bind(\.keepDrawings))
            Toggle("Faire suivre les dessins quand la page défile", isOn: bind(\.followScroll))
        }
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
            Text("Maintenez et parlez, relâchez pour coller. Un appui bref passe en mains libres ; Échap annule.")
                .font(.system(size: 11)).foregroundStyle(.secondary)
        }
        Section("Modèle de transcription") {
            ForEach(TranscriptionModel.recommended) { m in
                ModelRow(model: m, selected: selected == m) { s.dictationModel = m.rawValue }
            }
        }
        Section("Autres modèles") {
            ForEach(otherModels) { m in
                ModelRow(model: m, selected: selected == m) { s.dictationModel = m.rawValue }
            }
        }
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
    }

    @ViewBuilder private var meetings: some View {
        Section {
            Toggle("Proposer d'enregistrer les appels (Zoom, Meet, Teams…)", isOn: bind(\.detectMeetings))
            Toggle("Résumé par Apple Intelligence", isOn: bind(\.meetingSummary))
            Toggle("Garder l'audio (m4a)", isOn: bind(\.keepMeetingAudio))
            HStack {
                Button("Comptes rendus") { DictationHistoryController.shared.show(tab: 1) }
                Button("Ouvrir le dossier") { MeetingRecorder.revealFolder() }
            }
        } footer: {
            Text("⌃⌥M lance ou arrête l'enregistrement. Votre micro est noté « Moi », le son de l'ordinateur « Participants » (autorisation « Enregistrement de l'écran »). La transcription utilise le modèle de la dictée.")
        }
    }

    // MARK: Temps et concentration

    @ViewBuilder private var tracking: some View {
        Section {
            Toggle("Suivre le temps passé dans les apps et les sites", isOn: bind(\.trackTime))
            Toggle("Historique détaillé (titres des fenêtres et adresses)", isOn: bind(\.recordTitles))
            Toggle("Synthèse du jour en Markdown (\(NotesStorage.cloudName))", isOn: bind(\.dailySummary))
        }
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
        Section("Objectifs du jour") {
            Stepper(value: bind(\.workGoalHours), in: 0...14, step: 0.5) {
                LabeledContent("Temps actif", value: hours(s.workGoalHours))
            }
            Stepper(value: bind(\.focusGoalHours), in: 0...10, step: 0.5) {
                LabeledContent("Temps de concentration", value: hours(s.focusGoalHours))
            }
        }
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
                    .buttonStyle(.plain)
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
    }

    @ViewBuilder private var focus: some View {
        Section("Sessions de concentration (⌃⌥F)") {
            Picker("Durée d'une session", selection: bind(\.focusMinutes)) {
                ForEach([15, 25, 45, 50, 60, 90], id: \.self) { Text("\($0) min").tag($0) }
            }
        }
        Section("Pauses") {
            Picker("Rappel de pause", selection: bind(\.breakReminderMinutes)) {
                Text("Jamais").tag(0)
                ForEach([30, 45, 50, 60, 90], id: \.self) { Text("après \($0) min de travail").tag($0) }
            }
            Picker("Durée de la pause", selection: bind(\.breakMinutes)) {
                ForEach([3, 5, 10, 15, 20], id: \.self) { Text("\($0) min").tag($0) }
            }
        }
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
    }

    @ViewBuilder private var privacy: some View {
        Section {
            Toggle("Historique détaillé (titres des fenêtres et adresses)", isOn: bind(\.recordTitles))
            LabeledContent("Historique", value: "Sur ce Mac uniquement")
            Button("Afficher les fichiers d'historique") {
                NSWorkspace.shared.activateFileViewerSelecting([ActivityStore.folder])
            }
        } footer: {
            Text("Les titres des fenêtres demandent « Enregistrement de l'écran » ; l'adresse des sites, « Automatisation » du navigateur. Les apps ignorées et la navigation privée ne sont jamais détaillées. Rien n'est envoyé sur Internet.")
        }
        Section("Données") {
            Button("Exporter l'historique des 90 derniers jours (CSV)…") { HistoryExport.run() }
            Button("Effacer tout l'historique du temps…", role: .destructive) { confirmErase() }
        }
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
        if h == 0 { return "Aucun" }
        return h.truncatingRemainder(dividingBy: 1) == 0 ? "\(Int(h)) h" : "\(Int(h)) h 30"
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
        panel.prompt = "Utiliser ce dossier"
        panel.message = "Choisissez un dossier synchronisé (Google Drive, iCloud Drive, Dropbox…)"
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
        alert.messageText = "Effacer l'historique du temps ?"
        alert.informativeText = "Toutes les journées enregistrées sur ce Mac vont dans la corbeille. Les résumés Markdown déjà écrits ne sont pas touchés."
        alert.addButton(withTitle: "Effacer")
        alert.addButton(withTitle: "Annuler")
        alert.buttons.first?.hasDestructiveAction = true
        if alert.runModal() == .alertFirstButtonReturn { ActivityTracker.shared.eraseHistory() }
    }
}

// MARK: - Éléments

private struct ShortcutLine: View {
    let keys: String
    let text: String
    var body: some View {
        LabeledContent(text) {
            Text(keys).font(.system(size: 12, weight: .medium).monospaced())
                .padding(.horizontal, 7).padding(.vertical, 2)
                .background(Capsule().fill(Color.primary.opacity(0.08)))
        }
    }
}

/// Jours de la semaine, du lundi au dimanche, en pastilles.
private struct WeekdayPicker: View {
    @Binding var days: [Int]
    private let order: [(Int, String)] = [(2, "L"), (3, "M"), (4, "M"), (5, "J"), (6, "V"), (7, "S"), (1, "D")]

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
    }
}

private struct AppIconView: View {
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
                     "com.bitwarden.desktop": "Bitwarden", "com.apple.keychainaccess": "Trousseaux d'accès",
                     "com.apple.Passwords": "Mots de passe"]
        return known[bundleID] ?? bundleID
    }
}

/// Menu des apps ouvertes, pour en ajouter une à une liste.
private struct RunningAppMenu: View {
    let title: String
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

// MARK: - Export de l'historique

enum HistoryExport {
    /// Écrit les 90 derniers jours en CSV dans « Touch Present/Exports » et l'affiche dans le Finder.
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
        var lines = ["date;début;fin;minutes;app;site;titre;adresse;catégorie;type;projet"]
        for seg in segments {
            let category = seg.key.category
            let kind: String
            switch category.kind { case .work: kind = "travail"; case .neutral: kind = "neutre"; case .distraction: kind = "distraction" }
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
