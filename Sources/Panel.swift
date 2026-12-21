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
        for name in [Notification.Name.settingsChanged, .drawingStateChanged, .focusChanged, .activityUpdated, .dictationChanged,
                     .screenRecordingChanged] {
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
        MainPage(model: model) { model.closeThen { SettingsWindowController.shared.show() } }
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

            GlassGroup(spacing: 14) {
              HStack(alignment: .top, spacing: 0) {
                RoundToggle(icon: "keyboard", title: String(localized: "Touches"), shortcut: Shortcut.keys.keys, isOn: settings.showKeys) {
                    settings.showKeys.toggle()
                }
                RoundToggle(icon: "cursorarrow.rays", title: String(localized: "Curseur"), shortcut: Shortcut.cursor.keys, isOn: settings.highlightCursor) {
                    settings.highlightCursor.toggle()
                }
                RoundToggle(icon: "flashlight.on.fill", title: String(localized: "Projecteur"), shortcut: Shortcut.spotlight.keys, isOn: manager.spotlightOn) {
                    model.closeThen { OverlayManager.shared.toggleSpotlight() }
                }
                RoundToggle(icon: "plus.magnifyingglass", title: String(localized: "Loupe"), shortcut: Shortcut.magnifier.keys, isOn: manager.magnifier.isActive) {
                    model.closeThen { OverlayManager.shared.toggleMagnifier() }
                }
              }
            }

            // Trois cartes de même style : fond discret, coins concentriques (18 = 12 des lignes + 6 de marge).
            section(String(localized: "Présenter")) {
                drawRow
                recordRow
                timerRow
            }
            section(String(localized: "Capturer et transcrire")) {
                captureRow
                dictationRow
                meetingRow
            }
            section(String(localized: "Organiser")) {
                focusRow
                postItRow
                todoRow
            }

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
        if manager.isDrawing { return String(localized: "Mode dessin actif") }
        var on: [String] = []
        if manager.spotlightOn { on.append(String(localized: "projecteur")) }
        if manager.magnifier.isActive { on.append(String(localized: "loupe")) }
        if manager.timer.isRunning { on.append(String(localized: "minuteur")) }
        if FocusController.shared.isInSession { on.append(String(localized: "concentration")) }
        if FocusController.shared.isOnBreak { on.append(String(localized: "pause")) }
        return on.isEmpty ? String(localized: "Prêt") : String(localized: "Actif : \(on.joined(separator: ", "))")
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

    private func section<Content: View>(_ title: String, @ViewBuilder _ rows: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
                .padding(.leading, 10)
            VStack(spacing: 2) { rows() }
                .padding(6)
                .modifier(GroupFill(cornerRadius: 18))
        }
    }

    // MARK: Outils

    /// Dessiner : une ligne comme les autres, teintée tant que le mode dessin est actif.
    private var drawRow: some View {
        let drawing = manager.isDrawing
        return ToolRow(model: model, id: "draw", icon: drawing ? "stop.fill" : "pencil.tip", color: brandColor,
                       title: drawing ? String(localized: "Arrêter de dessiner") : String(localized: "Dessiner sur l'écran"),
                       subtitle: drawing ? String(localized: "Échap pour quitter") : String(localized: "Stylo, formes et texte"),
                       shortcut: Shortcut.draw.keys, active: drawing,
                       action: { model.closeThen { OverlayManager.shared.toggleDrawing() } }) {
            EmptyView()
        }
    }

    private var recordRow: some View {
        let recorder = ScreenRecorder.shared
        let recording = recorder.isRecording
        let elapsed = recorder.startedAt.map { PresentationTimer.format(Int(Date().timeIntervalSince($0))) } ?? ""
        return ToolRow(model: model, id: "record", icon: recording ? "stop.fill" : "video.fill", color: .pink,
                       title: recording ? String(localized: "Vidéo \(elapsed)") : String(localized: "Vidéo de l'écran"),
                       subtitle: recording ? String(localized: "Cliquer pour arrêter") : String(localized: "Touches, dessins et son"),
                       shortcut: "", monospaced: recording, active: recording,
                       action: { model.closeThen { ScreenRecorder.shared.toggle() } }) {
            if !recording {
                RowAccessory(icon: "person.crop.circle", help: String(localized: "Avec ma caméra dans une bulle")) {
                    model.closeThen { ScreenRecorder.shared.toggle(camera: true) }
                }
            }
            RowAccessory(icon: "folder", help: String(localized: "Ouvrir le dossier des vidéos")) {
                model.closeThen {
                    try? FileManager.default.createDirectory(at: ScreenRecorder.folder, withIntermediateDirectories: true)
                    NSWorkspace.shared.open(ScreenRecorder.folder)
                }
            }
        }
    }

    private var focusRow: some View {
        let focus = FocusController.shared
        let tracker = ActivityTracker.shared
        let stats = DayStats(log: tracker.log, segments: tracker.segments)
        let title: String, subtitle: String
        if focus.isInSession {
            title = String(localized: "En concentration")
            subtitle = String(localized: "\(PresentationTimer.format(Int(focus.sessionRemaining.rounded(.up)))) restantes · \(focus.sessionMinutes) min")
        } else if focus.isOnBreak {
            title = String(localized: "En pause")
            subtitle = String(localized: "\(PresentationTimer.format(Int(focus.breakRemaining.rounded(.up)))) restantes")
        } else {
            title = String(localized: "Ma journée")
            subtitle = !settings.trackTime ? String(localized: "Suivi du temps en pause")
                : stats.activeTime < 300 ? String(localized: "Suivi du temps actif")
                : String(localized: "Score \(stats.score) · \(DayStats.format(stats.activeTime)) actives")
        }
        return ToolRow(model: model, id: "focus", icon: focus.isOnBreak ? "cup.and.saucer.fill" : "scope", color: .indigo,
                       title: title, subtitle: subtitle, shortcut: Shortcut.day.keys,
                       action: { model.closeThen { DashboardController.shared.show() } }) {
            if focus.isOnBreak {
                RowAccessory(icon: "play.fill", help: String(localized: "Terminer la pause")) { focus.endBreak(early: true) }
            } else {
                RowAccessory(icon: focus.isInSession ? "stop.fill" : "play.fill",
                             help: focus.isInSession ? String(localized: "Arrêter la session") + Shortcut.focus.hint
                                 : String(localized: "Session de concentration de \(settings.focusMinutes) min") + Shortcut.focus.hint) {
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
        case .recording: subtitle = dictation.locked ? String(localized: "Mains libres · appuyez pour coller") : String(localized: "Écoute…")
        case .transcribing: subtitle = String(localized: "Transcription…")
        case .idle: subtitle = String(localized: "Maintenir pour parler · \(TranscriptionModel.current.title)")
        }
        return ToolRow(model: model, id: "dictation", icon: "waveform", color: .purple,
                       title: String(localized: "Dictée"), subtitle: subtitle, shortcut: shortcut.title,
                       action: { model.closeThen { DictationHistoryController.shared.show() } }) {
            RowAccessory(icon: dictation.phase == .recording ? "stop.fill" : "mic.fill",
                         help: dictation.phase == .recording ? String(localized: "Arrêter et coller") : String(localized: "Dicter mains libres")) {
                model.closeThen { DictationController.shared.toggleHandsFree() }
            }
        }
    }

    private var meetingRow: some View {
        let meetings = MeetingRecorder.shared
        let subtitle = meetings.status ?? (meetings.isRecording ? String(localized: "Enregistrement en cours")
            : meetings.notes.isEmpty ? String(localized: "Enregistrer et transcrire un appel") : (meetings.notes.count == 1 ? String(localized: "1 compte rendu") : String(localized: "\(meetings.notes.count) comptes rendus")))
        return ToolRow(model: model, id: "meeting", icon: meetings.isRecording ? "stop.fill" : "record.circle", color: .red,
                       title: meetings.isRecording ? String(localized: "Réunion \(meetings.menuBarText ?? "")") : String(localized: "Réunion"),
                       subtitle: subtitle, shortcut: Shortcut.meeting.keys, monospaced: meetings.isRecording,
                       action: { meetings.toggle(); model.refresh() }) {
            RowAccessory(icon: "list.bullet", help: String(localized: "Comptes rendus")) {
                model.closeThen {
                    DictationHistoryController.shared.show(tab: 1)
                }
            }
        }
    }

    private var captureRow: some View {
        ToolRow(model: model, id: "capture", icon: "camera.viewfinder", color: .cyan,
                title: String(localized: "Capture"), subtitle: String(localized: "Zone copiée et épinglée"), shortcut: Shortcut.captureZone.keys,
                action: { model.closeThen { OverlayManager.shared.captureSelection() } }) {
            RowAccessory(icon: "rectangle.dashed", help: String(localized: "Capturer tout l'écran") + Shortcut.captureScreen.hint) {
                model.closeThen { OverlayManager.shared.captureScreen() }
            }
        }
    }

    private var timerRow: some View {
        let timer = manager.timer
        let subtitle = timer.isRunning ? String(localized: "En cours") : (timer.hasStarted ? String(localized: "En pause") :
            (settings.timerMinutes == 0 ? String(localized: "Chronomètre") : String(localized: "Compte à rebours \(settings.timerMinutes) min")))
        return ToolRow(model: model, id: "timer", icon: timer.isRunning ? "pause.fill" : "timer", color: .orange,
                       title: timer.hasStarted ? timer.shortText : String(localized: "Minuteur"), subtitle: subtitle, shortcut: Shortcut.timer.keys,
                       monospaced: timer.hasStarted, action: { timer.toggle() }) {
            if timer.hasStarted {
                RowAccessory(icon: "arrow.counterclockwise", help: String(localized: "Remettre à zéro")) { timer.reset() }
            }
        }
    }

    private var postItRow: some View {
        let notes = PostItController.shared
        return ToolRow(model: model, id: "postit", icon: "note.text", color: .yellow,
                       title: String(localized: "Post-it"), subtitle: notes.count == 0 ? String(localized: "Aucun post-it") : String(localized: "\(notes.count) post-it · \(NotesStorage.cloudName)"),
                       shortcut: Shortcut.postit.keys, action: { model.closeThen { PostItController.shared.newNote() } }) {
            if notes.visibleCount > 1 {
                RowAccessory(icon: "rectangle.grid.1x2", help: String(localized: "Aligner les post-it")) { notes.alignAll() }
                RowAccessory(icon: "rectangle.compress.vertical", help: String(localized: "Réduire / déplier tous les post-it")) {
                    notes.toggleCollapseAll()
                }
            }
            if notes.count > 0 {
                RowAccessory(icon: notes.areVisible ? "eye.slash" : "eye",
                             help: notes.areVisible ? String(localized: "Masquer les post-it") : String(localized: "Afficher les post-it")) { notes.toggleAll() }
            }
        }
    }

    private var todoRow: some View {
        let remaining = TodoStore.shared.remaining
        return ToolRow(model: model, id: "todo", icon: "checklist", color: .green,
                       title: String(localized: "Tâches"), subtitle: remaining == 0 ? String(localized: "Tout est fait") : String(localized: "\(remaining) à faire"),
                       shortcut: Shortcut.todo.keys, action: { model.closeThen { TodoPanelController.shared.toggle() } }) {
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
                    .modifier(GlassCard(cornerRadius: 25, tint: isOn ? brandColor.opacity(0.6) : nil, interactive: true,
                                        active: isOn))
                Text(title).font(.system(size: 11, weight: .medium))
                    .foregroundStyle(isOn ? Color.primary : Color.secondary)
            }
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(.plain)
        .help(shortcut.isEmpty ? title : "\(title) (\(shortcut))")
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
    /// Fonction en cours (dessin, enregistrement) : ligne teintée.
    var active = false
    let action: () -> Void
    @ViewBuilder let accessory: Accessory

    var body: some View {
        HStack(spacing: 10) {
            Button(action: action) {
                HStack(spacing: 11) {
                    GlassIcon(symbol: icon, color: color, size: 30)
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
            if !shortcut.isEmpty {
                ShortcutChip(shortcut)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 7)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(active ? color.opacity(model.hovered == id ? 0.3 : 0.22)
                             : Color.primary.opacity(model.hovered == id ? 0.08 : 0)))
        .overlay {
            if model.hovered == id {
                IridescentRim(shape: RoundedRectangle(cornerRadius: 12, style: .continuous), strength: Nacre.full)
                    .transition(.opacity)
            }
        }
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

// MARK: - Éléments visuels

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

