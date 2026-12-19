import ServiceManagement
import SwiftUI

/// Fait le lien entre le panneau SwiftUI et le reste de l'app.
final class PanelModel: ObservableObject {
    @Published private(set) var version = 0
    /// Page « Réglages » affichée dans le panneau.
    @Published var showSettings = false
    /// Ligne survolée dans la carte « Outils ».
    @Published var hovered: String?
    /// App au premier plan quand on a ouvert le panneau (pour « ignorer cette app »).
    var frontApp: NSRunningApplication?
    var keysNeedPermission: () -> Bool = { false }
    var requestKeyPermission: () -> Void = {}
    var showHelp: () -> Void = {}
    var close: () -> Void = {}
    private var observers: [Any] = []

    init() {
        for name in [Notification.Name.settingsChanged, .drawingStateChanged, .focusChanged, .activityUpdated, .dictationChanged] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) {
                [weak self] _ in self?.version += 1
            })
        }
    }

    func refresh() { version += 1 }

    /// Ferme le panneau puis lance l'action (pour qu'il n'apparaisse pas à l'écran ou dans une capture).
    func closeThen(_ action: @escaping () -> Void) {
        close()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: action)
    }
}

// MARK: - Panneau

struct ControlPanel: View {
    @ObservedObject var model: PanelModel

    var body: some View {
        Group {
            if model.showSettings {
                SettingsPage(model: model) { withAnimation(.snappy) { model.showSettings = false } }
                    .transition(.move(edge: .trailing).combined(with: .opacity))
            } else {
                MainPage(model: model) { withAnimation(.snappy) { model.showSettings = true } }
                    .transition(.move(edge: .leading).combined(with: .opacity))
            }
        }
        .frame(width: 340)
    }
}

private struct MainPage: View {
    @ObservedObject var model: PanelModel
    let openSettings: () -> Void

    private var settings: Settings { .shared }
    private var manager: OverlayManager { .shared }

    var body: some View {
        let _ = model.version
        VStack(spacing: 16) {
            header
            if model.keysNeedPermission() { permissionBanner }
            drawButton

            GlassGroup(spacing: 14) {
              HStack(alignment: .top, spacing: 0) {
                RoundToggle(icon: "keyboard", title: "Touches", shortcut: "⌃⌥K", isOn: settings.showKeys) {
                    settings.showKeys.toggle()
                }
                RoundToggle(icon: "cursorarrow.rays", title: "Curseur", shortcut: "⌃⌥C", isOn: settings.highlightCursor) {
                    settings.highlightCursor.toggle()
                }
                RoundToggle(icon: "flashlight.on.fill", title: "Projecteur", shortcut: "⌃⌥S", isOn: manager.spotlightOn) {
                    model.closeThen { OverlayManager.shared.toggleSpotlight() }
                }
                RoundToggle(icon: "plus.magnifyingglass", title: "Loupe", shortcut: "⌃⌥L", isOn: manager.magnifier.isActive) {
                    model.closeThen { OverlayManager.shared.toggleMagnifier() }
                }
              }
            }

            // Contenu : fond discret, coins concentriques (18 = 12 des lignes + 6 de marge).
            VStack(spacing: 2) {
                focusRow
                dictationRow
                meetingRow
                captureRow
                timerRow
                postItRow
                todoRow
            }
            .padding(6)
            .modifier(GroupFill(cornerRadius: 18))

            footer
        }
        .padding(16)
    }

    private var header: some View {
        HStack(spacing: 11) {
            AppBadge()
            VStack(alignment: .leading, spacing: 1) {
                Text("Touch Present").font(.system(size: 15, weight: .semibold))
                HStack(spacing: 5) {
                    Circle().fill(isBusy ? Color.green : Color.secondary.opacity(0.6)).frame(width: 6, height: 6)
                    Text(status)
                }
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            }
            Spacer()
            Button(action: openSettings) {
                Image(systemName: "gearshape").font(.system(size: 13, weight: .medium))
                    .frame(width: 26, height: 26)
            }
            .modifier(GlassButton(circle: true))
            .help("Réglages")
        }
    }

    private var isBusy: Bool {
        manager.isDrawing || manager.spotlightOn || manager.magnifier.isActive || manager.timer.isRunning
            || FocusController.shared.isInSession || FocusController.shared.isOnBreak
    }

    private var status: String {
        if manager.isDrawing { return "Mode dessin actif" }
        var on: [String] = []
        if manager.spotlightOn { on.append("projecteur") }
        if manager.magnifier.isActive { on.append("loupe") }
        if manager.timer.isRunning { on.append("minuteur") }
        if FocusController.shared.isInSession { on.append("concentration") }
        if FocusController.shared.isOnBreak { on.append("pause") }
        return on.isEmpty ? "Prêt" : "Actif : " + on.joined(separator: ", ")
    }

    private var permissionBanner: some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            VStack(alignment: .leading, spacing: 1) {
                Text("Touches non autorisées").font(.system(size: 12, weight: .semibold))
                Text("Autorisez la surveillance de l'entrée.").font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 4)
            Button("Autoriser") { model.requestKeyPermission() }.controlSize(.small)
        }
        .padding(10)
        .modifier(GroupFill(cornerRadius: 18, color: .orange.opacity(0.14)))
    }

    private var drawButton: some View {
        Button {
            model.closeThen { OverlayManager.shared.toggleDrawing() }
        } label: {
            HStack(spacing: 8) {
                Image(systemName: manager.isDrawing ? "stop.fill" : "pencil.tip.crop.circle")
                    .font(.system(size: 15, weight: .semibold))
                Text(manager.isDrawing ? "Arrêter de dessiner" : "Dessiner sur l'écran")
                Spacer()
                ShortcutChip("⌃⌥D", onAccent: true)
            }
            .font(.system(size: 14, weight: .semibold))
            .padding(.vertical, 6)
            .padding(.horizontal, 4)
            .frame(maxWidth: .infinity)
        }
        .modifier(ProminentButton())
        .tint(brandColor)
        .controlSize(.large)
    }

    // MARK: Outils

    private var focusRow: some View {
        let focus = FocusController.shared
        let tracker = ActivityTracker.shared
        let stats = DayStats(log: tracker.log, segments: tracker.segments)
        let title: String, subtitle: String
        if focus.isInSession {
            title = "En concentration"
            subtitle = PresentationTimer.format(Int(focus.sessionRemaining.rounded(.up))) + " restantes · \(focus.sessionMinutes) min"
        } else if focus.isOnBreak {
            title = "En pause"
            subtitle = PresentationTimer.format(Int(focus.breakRemaining.rounded(.up))) + " restantes"
        } else {
            title = "Ma journée"
            subtitle = !settings.trackTime ? "Suivi du temps en pause"
                : stats.activeTime < 300 ? "Suivi du temps actif"
                : "Score \(stats.score) · \(DayStats.format(stats.activeTime)) actives"
        }
        return ToolRow(model: model, id: "focus", icon: focus.isOnBreak ? "cup.and.saucer.fill" : "scope", color: .indigo,
                       title: title, subtitle: subtitle, shortcut: "⌃⌥J",
                       action: { model.closeThen { DashboardController.shared.show() } }) {
            if focus.isOnBreak {
                RowAccessory(icon: "play.fill", help: "Terminer la pause") { focus.endBreak(early: true) }
            } else {
                RowAccessory(icon: focus.isInSession ? "stop.fill" : "play.fill",
                             help: focus.isInSession ? "Arrêter la session (⌃⌥F)"
                                 : "Session de concentration de \(settings.focusMinutes) min (⌃⌥F)") {
                    focus.toggleSession()
                }
            }
        }
    }

    private var dictationRow: some View {
        let dictation = DictationController.shared
        let shortcut = DictationShortcut.current
        let subtitle: String
        switch dictation.phase {
        case .recording: subtitle = dictation.locked ? "Mains libres · appuyez pour coller" : "Écoute…"
        case .transcribing: subtitle = "Transcription…"
        case .idle: subtitle = "Maintenir pour parler · \(TranscriptionModel.current.title)"
        }
        return ToolRow(model: model, id: "dictation", icon: "waveform", color: .purple,
                       title: "Dictée", subtitle: subtitle, shortcut: shortcut.title,
                       action: { model.closeThen { DictationHistoryController.shared.show() } }) {
            RowAccessory(icon: dictation.phase == .recording ? "stop.fill" : "mic.fill",
                         help: dictation.phase == .recording ? "Arrêter et coller" : "Dicter mains libres") {
                model.closeThen { DictationController.shared.toggleHandsFree() }
            }
        }
    }

    private var meetingRow: some View {
        let meetings = MeetingRecorder.shared
        let subtitle = meetings.status ?? (meetings.isRecording ? "Enregistrement en cours"
            : meetings.notes.isEmpty ? "Enregistrer et transcrire un appel" : (meetings.notes.count == 1 ? "1 compte rendu" : "\(meetings.notes.count) comptes rendus"))
        return ToolRow(model: model, id: "meeting", icon: meetings.isRecording ? "stop.fill" : "record.circle", color: .red,
                       title: meetings.isRecording ? "Réunion " + (meetings.menuBarText ?? "") : "Réunion",
                       subtitle: subtitle, shortcut: "⌃⌥M", monospaced: meetings.isRecording,
                       action: { meetings.toggle(); model.refresh() }) {
            RowAccessory(icon: "list.bullet", help: "Comptes rendus") {
                model.closeThen {
                    DictationHistoryController.shared.show(tab: 1)
                }
            }
        }
    }

    private var captureRow: some View {
        ToolRow(model: model, id: "capture", icon: "camera.viewfinder", color: .cyan,
                title: "Capture", subtitle: "Zone copiée et épinglée", shortcut: "⌃⌥R",
                action: { model.closeThen { OverlayManager.shared.captureSelection() } }) {
            RowAccessory(icon: "rectangle.dashed", help: "Capturer tout l'écran (⌃⌥P)") {
                model.closeThen { OverlayManager.shared.captureScreen() }
            }
        }
    }

    private var timerRow: some View {
        let timer = manager.timer
        let subtitle = timer.isRunning ? "En cours" : (timer.hasStarted ? "En pause" :
            (settings.timerMinutes == 0 ? "Chronomètre" : "Compte à rebours \(settings.timerMinutes) min"))
        return ToolRow(model: model, id: "timer", icon: timer.isRunning ? "pause.fill" : "timer", color: .orange,
                       title: timer.hasStarted ? timer.shortText : "Minuteur", subtitle: subtitle, shortcut: "⌃⌥T",
                       monospaced: timer.hasStarted, action: { timer.toggle() }) {
            if timer.hasStarted {
                RowAccessory(icon: "arrow.counterclockwise", help: "Remettre à zéro") { timer.reset() }
            }
        }
    }

    private var postItRow: some View {
        let notes = PostItController.shared
        return ToolRow(model: model, id: "postit", icon: "note.text", color: .yellow,
                       title: "Post-it", subtitle: notes.count == 0 ? "Aucun post-it" : "\(notes.count) post-it · \(NotesStorage.cloudName)",
                       shortcut: "⌃⌥N", action: { model.closeThen { PostItController.shared.newNote() } }) {
            if notes.visibleCount > 1 {
                RowAccessory(icon: "rectangle.grid.1x2", help: "Aligner les post-it") { notes.alignAll() }
                RowAccessory(icon: "rectangle.compress.vertical", help: "Réduire / déplier tous les post-it") {
                    notes.toggleCollapseAll()
                }
            }
            if notes.count > 0 {
                RowAccessory(icon: notes.areVisible ? "eye.slash" : "eye",
                             help: notes.areVisible ? "Masquer les post-it" : "Afficher les post-it") { notes.toggleAll() }
            }
        }
    }

    private var todoRow: some View {
        let remaining = TodoStore.shared.remaining
        return ToolRow(model: model, id: "todo", icon: "checklist", color: .green,
                       title: "Tâches", subtitle: remaining == 0 ? "Tout est fait" : "\(remaining) à faire",
                       shortcut: "⌃⌥O", action: { model.closeThen { TodoPanelController.shared.toggle() } }) {
            EmptyView()
        }
    }

    private var footer: some View {
        HStack {
            Button { model.showHelp() } label: { Label("Raccourcis", systemImage: "command") }
            Spacer()
            Button { NSApp.terminate(nil) } label: { Label("Quitter", systemImage: "power") }
        }
        .buttonStyle(.borderless)
        .font(.system(size: 12))
        .foregroundStyle(.secondary)
        .padding(.horizontal, 6)
    }
}

// MARK: - Contrôles

/// Interrupteur rond façon Centre de contrôle.
private struct RoundToggle: View {
    let icon: String
    let title: String
    let shortcut: String
    let isOn: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 7) {
                Image(systemName: icon)
                    .font(.system(size: 18, weight: .semibold))
                    .frame(width: 50, height: 50)
                    .foregroundStyle(isOn ? Color.white : Color.primary)
                    .contentShape(Circle())
                    .modifier(GlassCard(cornerRadius: 25, tint: isOn ? brandColor : nil, interactive: true))
                Text(title).font(.system(size: 11, weight: .medium))
                    .foregroundStyle(isOn ? Color.primary : Color.secondary)
            }
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(.plain)
        .help("\(title) (\(shortcut))")
    }
}

/// Ligne de la carte « Outils ».
private struct ToolRow<Accessory: View>: View {
    @ObservedObject var model: PanelModel
    let id: String
    let icon: String
    let color: Color
    let title: String
    let subtitle: String
    let shortcut: String
    var monospaced = false
    let action: () -> Void
    @ViewBuilder let accessory: Accessory

    var body: some View {
        HStack(spacing: 10) {
            Button(action: action) {
                HStack(spacing: 11) {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(color.gradient)
                        .frame(width: 30, height: 30)
                        .overlay(Image(systemName: icon).font(.system(size: 13, weight: .semibold)).foregroundStyle(.white))
                    VStack(alignment: .leading, spacing: 1) {
                        Text(title).font(monospaced ? .system(size: 13, weight: .semibold).monospacedDigit()
                                                    : .system(size: 13, weight: .semibold))
                        Text(subtitle).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer(minLength: 4)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            accessory
            ShortcutChip(shortcut)
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 7)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.primary.opacity(model.hovered == id ? 0.08 : 0)))
        .onHover { inside in
            if inside { model.hovered = id } else if model.hovered == id { model.hovered = nil }
        }
    }
}

private struct RowAccessory: View {
    let icon: String
    let help: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 11, weight: .semibold))
                .frame(width: 24, height: 24)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(.secondary)
        .help(help)
    }
}

// MARK: - Réglages

private struct SettingsPage: View {
    @ObservedObject var model: PanelModel
    let back: () -> Void
    private var s: Settings { .shared }

    var body: some View {
        let _ = model.version
        VStack(spacing: 0) {
            ZStack {
                Text("Réglages").font(.system(size: 14, weight: .semibold))
                HStack {
                    Button(action: back) {
                        Image(systemName: "chevron.left").font(.system(size: 13, weight: .semibold))
                            .frame(width: 28, height: 28)
                    }
                    .modifier(GlassButton(circle: true))
                    Spacer()
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 14)
            .padding(.bottom, 8)

            // Formulaire natif groupé : contrôles et sections au style système (Liquid Glass sur macOS 26).
            Form {
                keysSection
                cursorSection
                drawingSection
                effectsSection
                notesSection
                dictationSection
                focusSection
                generalSection
            }
            .formStyle(.grouped)
            .scrollContentBackground(.hidden)
            .toggleStyle(.switch)
            .controlSize(.small)
            .tint(brandColor)
            .frame(height: 500)
        }
    }

    private var keysSection: some View {
        SettingsSection(title: "Touches", icon: "keyboard") {
            Toggle("Afficher les touches", isOn: bind(\.showKeys))
            LabeledRow("Afficher") {
                Picker("", selection: bind(\.shortcutsOnly)) {
                    Text("Tout").tag(false)
                    Text("Raccourcis").tag(true)
                }
            }
            LabeledRow("Position") {
                Picker("", selection: bind(\.hudAtTop)) {
                    Text("En bas").tag(false)
                    Text("En haut").tag(true)
                }
            }
            LabeledRow("Taille") {
                Picker("", selection: Binding(
                    get: { [0.75, 1.0, 1.4].min { abs($0 - Double(s.hudScale)) < abs($1 - Double(s.hudScale)) } ?? 1 },
                    set: { s.hudScale = CGFloat($0) })) {
                    Text("S").tag(0.75)
                    Text("M").tag(1.0)
                    Text("L").tag(1.4)
                }
            }
            Toggle("Montrer ⌘ + clic, ⇧ + clic…", isOn: bind(\.showModifierClicks))
            Text("Jamais affichées dans").foregroundStyle(.secondary)
            ForEach(s.excludedApps, id: \.self) { id in
                HStack(spacing: 8) {
                    AppIcon(bundleID: id)
                    Text(appName(id)).font(.system(size: 12))
                    Spacer()
                    Button {
                        s.excludedApps.removeAll { $0 == id }
                    } label: {
                        Image(systemName: "minus.circle.fill").foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .help("Retirer")
                }
            }
            if let front = model.frontApp, let id = front.bundleIdentifier, !s.excludedApps.contains(id),
               id != Bundle.main.bundleIdentifier {
                Button {
                    s.excludedApps.append(id)
                } label: {
                    Label("Ignorer « \(front.localizedName ?? id) »", systemImage: "plus.circle")
                }
                .buttonStyle(.borderless)
                .font(.system(size: 12))
            }
        }
    }

    private var cursorSection: some View {
        SettingsSection(title: "Curseur", icon: "cursorarrow.rays") {
            Toggle("Surligner le curseur", isOn: bind(\.highlightCursor))
            Toggle("Montrer les clics", isOn: bind(\.showClicks))
            LabeledRow("Couleur") {
                HStack(spacing: 8) {
                    ForEach(Palette.colors.indices, id: \.self) { i in
                        Button { s.cursorColorIndex = i } label: {
                            Circle()
                                .fill(Color(nsColor: Palette.colors[i].color))
                                .frame(width: 16, height: 16)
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

    private var drawingSection: some View {
        SettingsSection(title: "Dessin", icon: "pencil.and.scribble") {
            Toggle("Effacer les dessins après 3 s", isOn: bind(\.autoFade))
            Toggle("Garder les dessins en quittant", isOn: bind(\.keepDrawings))
            Toggle("Suivre le défilement de la page", isOn: bind(\.followScroll))
        }
    }

    private var effectsSection: some View {
        SettingsSection(title: "Projecteur, loupe et minuteur", icon: "sparkles") {
            LabeledRow("Projecteur") {
                Picker("", selection: Binding(get: { Double(s.spotlightRadius) }, set: { s.spotlightRadius = CGFloat($0) })) {
                    Text("Petit").tag(100.0)
                    Text("Moyen").tag(150.0)
                    Text("Grand").tag(220.0)
                }
            }
            LabeledRow("Loupe") {
                Picker("", selection: Binding(get: { Double(s.magnifierZoom) }, set: { s.magnifierZoom = CGFloat($0) })) {
                    Text("×2").tag(2.0)
                    Text("×3").tag(3.0)
                    Text("×4").tag(4.0)
                }
            }
            LabeledRow("Minuteur") {
                Picker("", selection: bind(\.timerMinutes)) {
                    Text("Chronomètre").tag(0)
                    ForEach([5, 10, 15, 20, 30, 45, 60], id: \.self) { Text("\($0) min").tag($0) }
                }
                .pickerStyle(.menu)
            }
        }
    }

    private var notesSection: some View {
        SettingsSection(title: "Post-it et tâches", icon: "icloud") {
            Text("Sauvegardés en Markdown dans").font(.system(size: 12))
            Text(NotesStorage.displayPath)
                .font(.system(size: 12, weight: .semibold))
                .lineLimit(2)
            HStack(spacing: 12) {
                Button("Changer de dossier…") { model.closeThen { chooseNotesFolder() } }
                Button("Afficher dans le Finder") {
                    NotesStorage.ensureFolders()
                    NSWorkspace.shared.activateFileViewerSelecting([NotesStorage.folder])
                }
                if !s.notesFolder.isEmpty {
                    Button("Par défaut") { s.notesFolder = ""; reloadNotes() }
                }
            }
            .buttonStyle(.borderless)
            .font(.system(size: 12))
        }
    }

    private func chooseNotesFolder() {
        if #available(macOS 14.0, *) { NSApp.activate() } else { NSApp.activate(ignoringOtherApps: true) }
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

    private var dictationSection: some View {
        let selected = TranscriptionModel(rawValue: s.dictationModel) ?? .apple
        return SettingsSection(title: "Dictée et réunions", icon: "waveform") {
            LabeledRow("Raccourci") {
                Picker("", selection: bind(\.dictationShortcut)) {
                    ForEach(DictationShortcut.allCases) { Text($0.title).tag($0.rawValue) }
                }
                .pickerStyle(.menu)
            }
            if DictationController.shared.needsInputMonitoring {
                Text("Une touche seule demande l'autorisation « Surveillance de l'entrée ».")
                    .font(.system(size: 11)).foregroundStyle(.orange)
            }
            LabeledRow("Modèle") {
                Picker("", selection: bind(\.dictationModel)) {
                    ForEach(TranscriptionModel.allCases.filter { $0.state != .unsupported }) { m in
                        Text(m.title + (m.state == .ready ? "" : " ↓")).tag(m.rawValue)
                    }
                }
                .pickerStyle(.menu)
            }
            ModelStatusRow(model: selected)
            LabeledRow("Langue") {
                Picker("", selection: bind(\.dictationLanguage)) {
                    Text("Français").tag("fr-FR")
                    Text("Anglais").tag("en-US")
                    Text("Espagnol").tag("es-ES")
                    Text("Allemand").tag("de-DE")
                    Text("Italien").tag("it-IT")
                    Text("Portugais").tag("pt-PT")
                    if selected.isWhisper { Text("Détection automatique").tag("auto") }
                }
                .pickerStyle(.menu)
            }
            Toggle("Sons au début et à la fin", isOn: bind(\.dictationSounds))
            Toggle("Remettre le presse-papiers après le collage", isOn: bind(\.restoreClipboard))
            Toggle("Proposer d'enregistrer les appels (Zoom, Meet, Teams…)", isOn: bind(\.detectMeetings))
            Toggle("Résumé des réunions par Apple Intelligence", isOn: bind(\.meetingSummary))
            Toggle("Garder l'audio des réunions", isOn: bind(\.keepMeetingAudio))
            Text("Maintenez le raccourci et parlez, relâchez pour coller ; un appui bref passe en mains libres, Échap annule. Tout est transcrit sur ce Mac. Le collage automatique demande « Accessibilité » ; le son des participants, « Enregistrement de l'écran ».")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            HStack(spacing: 12) {
                Button("Dictées") { model.closeThen { DictationHistoryController.shared.show(tab: 0) } }
                Button("Comptes rendus") { model.closeThen { DictationHistoryController.shared.show(tab: 1) } }
                Button("Modèles") {
                    try? FileManager.default.createDirectory(at: TranscriptionModel.modelsFolder, withIntermediateDirectories: true)
                    NSWorkspace.shared.open(TranscriptionModel.modelsFolder)
                }
            }
            .buttonStyle(.borderless)
            .font(.system(size: 12))
        }
    }

    private var focusSection: some View {
        SettingsSection(title: "Temps et concentration", icon: "scope") {
            Toggle("Suivre le temps passé dans les apps", isOn: bind(\.trackTime))
            LabeledRow("Session") {
                Picker("", selection: bind(\.focusMinutes)) {
                    ForEach([25, 50, 90], id: \.self) { Text("\($0) min").tag($0) }
                }
            }
            LabeledRow("Rappel de pause") {
                Picker("", selection: bind(\.breakReminderMinutes)) {
                    Text("Jamais").tag(0)
                    ForEach([30, 50, 60, 90], id: \.self) { Text("après \($0) min").tag($0) }
                }
                .pickerStyle(.menu)
            }
            LabeledRow("Durée de la pause") {
                Picker("", selection: bind(\.breakMinutes)) {
                    ForEach([3, 5, 10, 15], id: \.self) { Text("\($0) min").tag($0) }
                }
                .pickerStyle(.menu)
            }
            Toggle("Historique détaillé (fenêtres et sites)", isOn: bind(\.recordTitles))
            Toggle("Intercepter les distractions en session", isOn: bind(\.blockDistractions))
            Toggle("Résumé du jour en Markdown (\(NotesStorage.cloudName))", isOn: bind(\.dailySummary))
            Text("L'historique reste sur ce Mac. Le titre des fenêtres demande l'autorisation « Enregistrement de l'écran » ; l'adresse des sites, l'autorisation « Automatisation » de votre navigateur (demandée une fois). Les apps ignorées et la navigation privée ne sont jamais détaillées.")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            HStack(spacing: 12) {
                Button("Ouvrir Ma journée") { model.closeThen { DashboardController.shared.show() } }
                Button("Projets") {
                    model.closeThen {
                        DashboardController.shared.show()
                        DashboardModel.shared.tab = .projects
                    }
                }
                Button("Effacer l'historique…") { model.closeThen { confirmErase() } }
            }
            .buttonStyle(.borderless)
            .font(.system(size: 12))
        }
    }

    private func confirmErase() {
        if #available(macOS 14.0, *) { NSApp.activate() } else { NSApp.activate(ignoringOtherApps: true) }
        let alert = NSAlert()
        alert.messageText = "Effacer l'historique du temps ?"
        alert.informativeText = "Toutes les journées enregistrées sur ce Mac vont dans la corbeille. Les résumés Markdown déjà écrits ne sont pas touchés."
        alert.addButton(withTitle: "Effacer")
        alert.addButton(withTitle: "Annuler")
        alert.buttons.first?.hasDestructiveAction = true
        if alert.runModal() == .alertFirstButtonReturn { ActivityTracker.shared.eraseHistory() }
    }

    private var generalSection: some View {
        SettingsSection(title: "Général", icon: "gearshape") {
            Toggle("Ouvrir au démarrage du Mac", isOn: Binding(
                get: { SMAppService.mainApp.status == .enabled },
                set: { on in
                    if on { try? SMAppService.mainApp.register() } else { try? SMAppService.mainApp.unregister() }
                    model.refresh()
                }))
            Button { model.showHelp() } label: { Label("Tous les raccourcis", systemImage: "command") }
                .buttonStyle(.borderless)
                .font(.system(size: 12))
        }
    }

    private func bind<T>(_ keyPath: ReferenceWritableKeyPath<Settings, T>) -> Binding<T> {
        Binding(get: { Settings.shared[keyPath: keyPath] }, set: { Settings.shared[keyPath: keyPath] = $0 })
    }

    private func appName(_ bundleID: String) -> String {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            return FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
        }
        let known = ["com.1password.1password": "1Password", "com.agilebits.onepassword7": "1Password 7",
                     "com.bitwarden.desktop": "Bitwarden", "com.apple.keychainaccess": "Trousseaux d'accès",
                     "com.apple.Passwords": "Mots de passe"]
        return known[bundleID] ?? bundleID
    }
}

// MARK: - Éléments visuels

/// État du modèle de transcription choisi : prêt, à télécharger (avec progression), ou whisper.cpp manquant.
private struct ModelStatusRow: View {
    let model: TranscriptionModel
    @ObservedObject private var downloader = ModelDownloader.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(model.detail).font(.system(size: 11)).foregroundStyle(.secondary)
            if let progress = downloader.progress[model.rawValue] {
                HStack {
                    ProgressView(value: progress).controlSize(.small)
                    Text("\(Int(progress * 100)) %").font(.system(size: 11).monospacedDigit())
                    Button("Annuler") { downloader.cancel(model) }.buttonStyle(.borderless).font(.system(size: 11))
                }
            } else {
                switch model.state {
                case .needsDownload:
                    Button("Télécharger le modèle") { downloader.download(model) }
                        .buttonStyle(.borderless).font(.system(size: 12))
                case .needsWhisper:
                    Text("Whisper demande whisper.cpp : brew install whisper-cpp")
                        .font(.system(size: 11)).foregroundStyle(.orange).textSelection(.enabled)
                case .unsupported:
                    Text("Non disponible sur ce Mac.").font(.system(size: 11)).foregroundStyle(.orange)
                case .ready:
                    if model != TranscriptionModel.current {
                        Text("Indisponible : \(TranscriptionModel.current.title) est utilisé.")
                            .font(.system(size: 11)).foregroundStyle(.orange)
                    } else if let file = model.modelFile, !file.path.hasPrefix(TranscriptionModel.modelsFolder.path) {
                        Text("Modèle trouvé : \(file.deletingLastPathComponent().deletingLastPathComponent().lastPathComponent)")
                            .font(.system(size: 11)).foregroundStyle(.secondary)
                    }
                }
            }
            if let error = downloader.errors[model.rawValue] {
                Text(error).font(.system(size: 11)).foregroundStyle(.red)
            }
        }
    }
}

private struct SettingsSection<Content: View>: View {
    let title: String
    let icon: String
    @ViewBuilder let content: Content

    var body: some View {
        Section {
            content
        } header: {
            Label(title, systemImage: icon)
        }
    }
}

private struct LabeledRow<Content: View>: View {
    let label: String
    @ViewBuilder let content: Content
    init(_ label: String, @ViewBuilder content: () -> Content) {
        self.label = label
        self.content = content()
    }

    var body: some View {
        LabeledContent(label) {
            content.pickerStyle(.segmented).labelsHidden().fixedSize()
        }
    }
}

private struct AppIcon: View {
    let bundleID: String
    var body: some View {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable().frame(width: 18, height: 18)
        } else {
            Image(systemName: "app.dashed").frame(width: 18, height: 18).foregroundStyle(.secondary)
        }
    }
}

private struct AppBadge: View {
    var body: some View {
        RoundedRectangle(cornerRadius: 9, style: .continuous)
            .fill(LinearGradient(colors: [Color(red: 0.36, green: 0.33, blue: 0.97), Color(red: 0.94, green: 0.34, blue: 0.56)],
                                 startPoint: .topLeading, endPoint: .bottomTrailing))
            .frame(width: 34, height: 34)
            .overlay(Image(systemName: "cursorarrow.rays").font(.system(size: 16, weight: .semibold)).foregroundStyle(.white))
    }
}

private struct ShortcutChip: View {
    let text: String
    var onAccent = false
    init(_ text: String, onAccent: Bool = false) {
        self.text = text
        self.onAccent = onAccent
    }

    var body: some View {
        Text(text)
            .font(.system(size: 11, weight: .semibold, design: .rounded))
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(Capsule().fill(onAccent ? Color.white.opacity(0.22) : Color.primary.opacity(0.08)))
    }
}

private struct GlassButton: ViewModifier {
    var circle = false
    func body(content: Content) -> some View {
        if #available(macOS 26.0, *) {
            if circle {
                content.buttonStyle(.glass).buttonBorderShape(.circle)
            } else {
                content.buttonStyle(.glass)
            }
        } else {
            content.buttonStyle(.bordered)
        }
    }
}

private struct ProminentButton: ViewModifier {
    func body(content: Content) -> some View {
        if #available(macOS 26.0, *) {
            content.buttonStyle(.glassProminent)
        } else {
            content.buttonStyle(.borderedProminent)
        }
    }
}
