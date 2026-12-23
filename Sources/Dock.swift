import AppKit
import SwiftUI

/// Dock « Îlots » au bord droit de l'écran, en gouttes de verre séparées :
/// l'activité en direct et les notifications en haut, les post-it au milieu, les outils en bas.
/// ⌃⌥B l'affiche ou le masque.
final class DockController {
    static let shared = DockController()
    let model = DockModel()
    private var panel: DockPanel?
    private var observers: [Any] = []
    private var ticker: Timer?
    private var wasLive = false

    /// Largeur du rail et de sa marge : les post-it alignés ou aimantés au bord droit s'arrêtent avant.
    static let railWidth: CGFloat = 62
    /// Diamètre des pastilles du rail.
    static let bubble: CGFloat = 44
    /// Largeur de la bande transparente du dock : les étiquettes au survol s'y déploient vers la gauche.
    static let stripWidth: CGFloat = 580
    /// Largeur maximale du texte d'une étiquette : au-delà il est coupé par « … », jamais par le bord de la bande.
    static let hintWidth: CGFloat = 400
    static let edgeMargin: CGFloat = 10
    var reservedWidth: CGFloat { Settings.shared.dockEnabled ? Self.railWidth + Self.edgeMargin + 8 : 0 }
    /// Cadre du panneau à l'écran (nil s'il n'est pas affiché) : sert au masquage automatique.
    var panelFrame: NSRect? { panel?.isVisible == true ? panel?.frame : nil }

    func start() {
        let names: [Notification.Name] = [.captionsChanged, .settingsChanged, .drawingStateChanged, .dictationChanged, .focusChanged,
                                          .timersChanged]
        for name in names {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                self?.refresh()
            })
        }
        observers.append(NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                                                object: nil, queue: .main) { [weak self] _ in self?.place() })
        // Une fois par seconde : chronomètres de l'enregistrement, du minuteur et de la session.
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            guard let self, self.panel?.isVisible == true else { return }
            let live = self.model.hasLiveActivity
            // Une dernière fois quand tout s'arrête : la barre du bord reprend son rythme calme.
            guard live || self.wasLive else { return }
            self.wasLive = live
            self.model.tick = Date()
        }
        RunLoop.main.add(timer, forMode: .common)
        ticker = timer
        refresh()
        started = true
    }

    /// Faux tant que l'app démarre : au lancement, les post-it sont déjà rangés par `loadAll`.
    private var started = false

    func toggle() { Settings.shared.dockEnabled.toggle() }

    private func refresh() {
        if Settings.shared.dockEnabled {
            if panel?.isVisible != true, started { PostItController.shared.tuckIntoDock() }
            if panel == nil { build() }
            place()
            panel?.orderFrontRegardless()
        } else {
            panel?.orderOut(nil)
        }
        DockAutoHide.shared.sync()
        model.objectWillChange.send()
    }

    private func build() {
        let panel = DockPanel()
        let hosting = NSHostingView(rootView: DockView(model: model).environment(\.colorScheme, .dark))
        hosting.appearance = NSAppearance(named: .darkAqua)
        panel.contentView = hosting
        self.panel = panel
    }

    /// Bande transparente le long du bord droit de l'écran principal ; seules les gouttes reçoivent les clics.
    private func place() {
        guard let panel, let visible = NSScreen.main?.visibleFrame else { return }
        let width = Self.stripWidth
        panel.setFrame(NSRect(x: visible.maxX - width - Self.edgeMargin + 10, y: visible.minY + 24,
                              width: width, height: visible.height - 40), display: true)
    }

    /// Ouvre ou ferme le moniteur système, en bulle à gauche du bouton cliqué.
    func toggleMonitor() {
        guard let view = panel?.contentView, let window = view.window else { return }
        let mouse = window.convertPoint(fromScreen: NSEvent.mouseLocation)
        let point = view.convert(mouse, from: nil)
        let rect = NSRect(x: view.bounds.maxX - Self.railWidth - Self.edgeMargin - 4, y: point.y - Self.bubble / 2,
                          width: Self.railWidth, height: Self.bubble)
        MonitorPopover.shared.toggle(relativeTo: rect, of: view)
    }

    /// Notification qui sort du haut du dock (remplace le petit panneau en haut à droite).
    func notify(icon: String, title: String, message: String,
                primary: (String, () -> Void)?, secondary: (String, () -> Void)?, autoHide: TimeInterval) {
        let notice = DockNotice(icon: icon, title: title, message: message, primary: primary, secondary: secondary)
        withAnimation(.spring(response: 0.42, dampingFraction: 0.78)) { model.notice = notice }
        DispatchQueue.main.asyncAfter(deadline: .now() + autoHide) { [weak self] in
            guard let self, self.model.notice?.id == notice.id else { return }
            self.dismissNotice()
        }
    }

    func dismissNotice() {
        withAnimation(.spring(response: 0.38, dampingFraction: 0.85)) { model.notice = nil }
    }
}

final class DockPanel: NSPanel {
    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isFloatingPanel = true
        level = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue + 1)
        backgroundColor = .clear
        isOpaque = false
        hasShadow = false
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

struct DockNotice: Identifiable {
    let id = UUID()
    let icon: String
    let title: String
    let message: String
    let primary: (String, () -> Void)?
    let secondary: (String, () -> Void)?
}

final class DockModel: ObservableObject {
    @Published var notice: DockNotice?
    @Published var hovered: URL?
    @Published var tick = Date()
    /// Minuteur dont les commandes sont ouvertes (pause, +1 min, +5 min, arrêter).
    @Published var openTimer: ObjectIdentifier?
    /// Choix de la durée d'un nouveau minuteur, ouvert depuis le bouton des outils.
    @Published var presetsOpen = false
    /// Bulle du moniteur système ouverte.
    @Published var monitorOpen = false
    /// Décalage vertical du dock par rapport au milieu de l'écran (glissé avec la poignée, retenu).
    @Published var offset: CGFloat = CGFloat(UserDefaults.standard.double(forKey: "dockOffset"))
    @Published var drag: CGFloat = 0

    /// Fin du glissement : le dock reste dans l'écran, et sa place est retenue.
    func endDrag(_ translation: CGFloat) {
        let limit = max(0, (NSScreen.main?.visibleFrame.height ?? 900) / 2 - 160)
        offset = max(-limit, min(limit, offset + translation))
        drag = 0
        UserDefaults.standard.set(Double(offset), forKey: "dockOffset")
    }

    /// Nombre de post-it montrés dans le rail ; les autres sont regroupés dans « +N ».
    static let maxBubbles = 6

    var hasLiveActivity: Bool {
        MeetingRecorder.shared.isRecording || !TimerHub.shared.active.isEmpty
            || FocusController.shared.menuBarText != nil || DictationController.shared.isActive
            || LiveCaptions.shared.showsCaptions
    }
}

// MARK: - Vues

struct DockView: View {
    @ObservedObject var model: DockModel
    @StateObject private var postItMagnifier = DockMagnifier()
    @StateObject private var toolsMagnifier = DockMagnifier()

    var body: some View {
        let _ = model.tick
        let notes = PostItController.shared.notes
        GlassGroup(spacing: 4) {
            VStack(alignment: .trailing, spacing: 8) {
                DockGrip(model: model)
                if let notice = model.notice {
                    DockNoticeView(notice: notice, close: { DockController.shared.dismissNotice() })
                        .transition(.asymmetric(insertion: .scale(scale: 0.2, anchor: .topTrailing).combined(with: .opacity),
                                                removal: .scale(scale: 0.2, anchor: .topTrailing).combined(with: .opacity)))
                } else if model.hasLiveActivity {
                    liveIsland.transition(.scale(scale: 0.5, anchor: .top).combined(with: .opacity))
                }
                postItIsland(notes)
                toolsIsland
            }
            .padding(.trailing, DockController.edgeMargin)
            .padding(.vertical, 8)
            // Masquage automatique : la colonne glisse hors de l'écran, la souris sur la barre la fait revenir.
            .modifier(DockAutoHiding(model: model))
            .offset(y: model.offset + model.drag + postItMagnifier.shift + toolsMagnifier.shift)
        }
        // Au milieu du bord droit ; la poignée du haut le fait monter ou descendre.
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
        .overlay(alignment: .trailing) {
            if DockAutoHide.shared.enabled {
                DockEdgeBar(model: model).offset(y: model.offset + model.drag)
            }
        }
    }

    // Activité en direct : enregistrement, minuteur, session de concentration, dictée.
    private var liveIsland: some View {
        VStack(spacing: 8) {
            if MeetingRecorder.shared.isRecording {
                let elapsed = Int(Date().timeIntervalSince(MeetingRecorder.shared.startedAt ?? Date()))
                DockLiveButton(help: String(localized: "Réunion en cours d'enregistrement : cliquez pour arrêter"),
                               action: { MeetingRecorder.shared.toggle() }) {
                    VStack(spacing: 2) {
                        Circle().fill(Color.red).frame(width: 11, height: 11).shadow(color: .red, radius: 4)
                        Text(PresentationTimer.format(elapsed)).font(.system(size: 10, weight: .bold).monospacedDigit()).lineLimit(1).minimumScaleFactor(0.5)
                    }
                }
            }
            ForEach(TimerHub.shared.active, id: \.self.id) { timer in
                DockTimerBubble(timer: timer, model: model)
            }
            if let text = FocusController.shared.menuBarText {
                DockLiveButton(help: String(localized: "Session de concentration : ouvrir Ma journée"),
                               action: { DashboardController.shared.toggle() }) {
                    VStack(spacing: 1) {
                        Image(systemName: "scope").font(.system(size: 14, weight: .bold)).foregroundStyle(Color.teal)
                        Text(text).font(.system(size: 10, weight: .bold).monospacedDigit()).lineLimit(1).minimumScaleFactor(0.5)
                    }
                }
            }
            if DictationController.shared.isActive {
                DockLiveButton(help: String(localized: "Dictée en cours"), action: { DictationController.shared.toggleHandsFree() }) {
                    Image(systemName: "waveform").font(.system(size: 19, weight: .bold)).foregroundStyle(Color.red)
                }
            }
            if LiveCaptions.shared.showsCaptions {
                DockLiveButton(help: String(localized: "Sous-titres en direct : le micro est ouvert. Cliquez pour arrêter"),
                               action: { LiveCaptions.shared.stop() }) {
                    Image(systemName: "captions.bubble.fill").font(.system(size: 17, weight: .bold)).foregroundStyle(Color.blue)
                }
            }
        }
        .padding(.vertical, 8)
        .frame(width: DockController.railWidth)
        .nacreGlass(Capsule(), active: true)
    }

    private func postItIsland(_ notes: [PostIt]) -> some View {
        let shown = Array(notes.prefix(DockModel.maxBubbles))
        let rest = notes.count - shown.count
        return VStack(spacing: 8) {
            ForEach(Array(shown.enumerated()), id: \.element.url) { index, note in
                DockPostItBubble(note: note, model: model)
                    .dockMagnified(index, postItMagnifier, space: "dockPostIts")
            }
            if rest > 0 {
                Button { PostItController.shared.showAll() } label: {
                    Text("+\(rest)").font(.system(size: 11, weight: .bold, design: .rounded))
                        .padding(.horizontal, 9).padding(.vertical, 4)
                        .background(Capsule().fill(Color.white.opacity(0.1)))
                }
                .buttonStyle(.plain)
                .help("Afficher tous les post-it")
                .dockMagnified(shown.count, postItMagnifier, space: "dockPostIts", grows: false)
            }
            DockToolButton(symbol: "plus", color: .yellow, help: String(localized: "Nouveau post-it") + Shortcut.postit.hint, active: false) {
                PostItController.shared.newNote()
            }
            .dockMagnified(shown.count + 1, postItMagnifier, space: "dockPostIts")
        }
        .padding(.vertical, 8)
        .frame(width: DockController.railWidth)
        .nacreGlass(Capsule())
        .dockMagnifying(postItMagnifier, space: "dockPostIts")
    }

    private var toolsIsland: some View {
        VStack(spacing: 8) {
            DockToolButton(symbol: "pencil", color: brandColor, help: String(localized: "Dessiner sur l'écran") + Shortcut.draw.hint,
                           active: OverlayManager.shared.isDrawing) { OverlayManager.shared.toggleDrawing() }
                .dockMagnified(0, toolsMagnifier, space: "dockTools")
            DockToolButton(symbol: "camera.viewfinder", color: .cyan, help: String(localized: "Capturer une zone") + Shortcut.captureZone.hint, active: false) {
                OverlayManager.shared.captureSelection()
            }
            .dockMagnified(1, toolsMagnifier, space: "dockTools")
            DockToolButton(symbol: "timer", color: .orange, help: String(localized: "Nouveau minuteur (ils se cumulent)"),
                           active: model.presetsOpen, hint: !model.presetsOpen) {
                withAnimation(.easeOut(duration: 0.15)) { model.openTimer = nil; model.presetsOpen.toggle() }
            }
            .overlay(alignment: .trailing) {
                if model.presetsOpen {
                    DockChip {
                        Text("Minuteur").font(.system(size: 12, weight: .semibold)).padding(.horizontal, 4)
                        ForEach([5, 10, 15, 25, 45], id: \.self) { m in
                            DockChipButton(text: "\(m)", help: "\(m) minutes") { start(m) }
                        }
                        DockChipButton(symbol: "stopwatch", help: String(localized: "Chronomètre (compte le temps écoulé)")) { start(0) }
                    }
                    .offset(x: -(DockController.bubble + 18))
                    .transition(.opacity.combined(with: .move(edge: .trailing)))
                }
            }
            .dockMagnified(2, toolsMagnifier, space: "dockTools")
            DockToolButton(symbol: "waveform", color: .purple, help: String(localized: "Dicter en mains libres"),
                           active: DictationController.shared.isActive) { DictationController.shared.toggleHandsFree() }
                .dockMagnified(3, toolsMagnifier, space: "dockTools")
            DockMonitorButton(active: model.monitorOpen, hint: !model.monitorOpen) { DockController.shared.toggleMonitor() }
                .dockMagnified(4, toolsMagnifier, space: "dockTools")
            DockToolButton(symbol: "magnifyingglass", color: .pink, help: String(localized: "Lanceur (\(LauncherController.shared.shortcutTitle))"),
                           active: false) { LauncherController.shared.toggle() }
                .dockMagnified(5, toolsMagnifier, space: "dockTools")
            if ChatConfig.enabled {
                DockToolButton(symbol: "bubble.left.and.text.bubble.right", color: .orange, help: String(localized: "Discuter avec l'IA") + Shortcut.chat.hint,
                               active: false) { ChatWindowController.shared.toggle() }
                    .dockMagnified(6, toolsMagnifier, space: "dockTools")
            }
        }
        .padding(.vertical, 8)
        .frame(width: DockController.railWidth)
        .nacreGlass(Capsule())
        .dockMagnifying(toolsMagnifier, space: "dockTools")
    }
}

extension DockView {
    fileprivate func start(_ minutes: Int) {
        TimerHub.shared.add(minutes: minutes)
        withAnimation(.easeOut(duration: 0.15)) { model.presetsOpen = false }
    }
}

extension PresentationTimer {
    var id: ObjectIdentifier { ObjectIdentifier(self) }
}

/// Un minuteur dans la goutte du haut : anneau qui se vide, temps restant (ou écoulé).
/// Clic : ses commandes s'ouvrent à gauche (pause, +1 min, +5 min, arrêter).
private struct DockTimerBubble: View {
    let timer: PresentationTimer
    @ObservedObject var model: DockModel

    var body: some View {
        let open = model.openTimer == timer.id
        let display = timer.display()
        let text = (display?.text ?? "00:00").replacingOccurrences(of: "  ❚❚", with: "")
        // Blanc dans l'ancienne pastille : cyan ici ; orange la dernière minute, rouge en dépassement.
        let color = display.map { $0.color == .white ? Nacre.cyan : Color(nsColor: $0.color) } ?? Nacre.cyan
        DockLiveButton(help: timer.isCountdown ? String(localized: "Minuteur : cliquer pour pause, +1, +5, arrêter")
                                               : String(localized: "Chronomètre : cliquer pour pause ou arrêter"),
                       hint: !open,
                       action: { withAnimation(.easeOut(duration: 0.15)) { model.presetsOpen = false; model.openTimer = open ? nil : timer.id } }) {
            ZStack {
                Circle().stroke(Color.white.opacity(0.12), lineWidth: 2.5).padding(3)
                Circle().trim(from: 0, to: 1 - (timer.progress ?? 0))
                    .stroke(color, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                    .rotationEffect(.degrees(-90)).padding(3)
                    .shadow(color: color.opacity(0.6), radius: 3)
                Text(text).font(.system(size: 9, weight: .bold).monospacedDigit())
                    .lineLimit(1).minimumScaleFactor(0.5).padding(.horizontal, 6)
            }
            .opacity(timer.isRunning ? 1 : 0.55)
        }
        .overlay(alignment: .trailing) {
            if open {
                DockChip {
                    DockChipButton(symbol: timer.isRunning ? "pause.fill" : "play.fill",
                                   help: timer.isRunning ? String(localized: "Mettre en pause") : String(localized: "Reprendre")) { timer.toggle(); model.tick = Date() }
                    if timer.isCountdown {
                        DockChipButton(text: "+1", help: String(localized: "Ajouter une minute")) { timer.addTime(60); model.tick = Date() }
                        DockChipButton(text: "+5", help: String(localized: "Ajouter cinq minutes")) { timer.addTime(300); model.tick = Date() }
                    }
                    DockChipButton(symbol: "stop.fill", help: String(localized: "Arrêter ce minuteur"), tint: .red) {
                        model.openTimer = nil
                        TimerHub.shared.stop(timer)
                    }
                }
                .offset(x: -(DockController.bubble + 18))
                .transition(.opacity.combined(with: .move(edge: .trailing)))
            }
        }
    }
}

/// Petite capsule de commandes qui sort à gauche d'une pastille du dock.
private struct DockChip<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        HStack(spacing: 6) { content }
            .padding(.horizontal, 7).padding(.vertical, 6)
            .fixedSize()
            .nacreGlass(Capsule())
    }
}

private struct DockChipButton: View {
    var symbol: String? = nil
    var text: String? = nil
    let help: String
    var tint: Color = .white
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Group {
                if let symbol { Image(systemName: symbol).font(.system(size: 12, weight: .bold)) }
                else { Text(text ?? "").font(.system(size: 12.5, weight: .bold, design: .rounded).monospacedDigit()) }
            }
            .foregroundStyle(tint == .white ? Color.white : tint)
            .frame(minWidth: 32, minHeight: 32)
            .padding(.horizontal, text != nil && (text?.count ?? 0) > 2 ? 4 : 0)
            .background(Capsule().fill(tint == .white ? Color.white.opacity(0.1) : tint.opacity(0.22)))
            .nacreHover(Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help(help)
    }
}

/// Une pastille de post-it : sa couleur, l'initiale de son titre, le nombre de tâches à faire.
/// Clic : l'afficher (ou le masquer s'il est déjà affiché). Survol : son titre.
private struct DockPostItBubble: View {
    @ObservedObject var note: PostIt
    @ObservedObject var model: DockModel

    private var openTasks: Int {
        note.text.components(separatedBy: .newlines).filter {
            let t = $0.trimmingCharacters(in: .whitespaces)
            return t.hasPrefix("- [ ]") || t.hasPrefix("* [ ]")
        }.count
    }

    private var initial: String {
        let h = note.headline
        guard h != String(localized: "Post-it vide"), let c = h.first(where: { $0.isLetter || $0.isNumber }) else { return "•" }
        return String(c).uppercased()
    }

    var body: some View {
        let shown = PostItController.shared.isShown(note)
        let hovered = model.hovered == note.url
        Button { PostItController.shared.toggleFromDock(note) } label: {
            Text(initial)
                .font(.system(size: 17, weight: .bold, design: .rounded))
                .foregroundStyle(.white)
                .frame(width: DockController.bubble, height: DockController.bubble)
                .background(Circle().fill(note.color.opacity(shown ? 0.62 : 0.32)))
                .background(Circle().fill(Nacre.smokeFillColor))
                .overlay(Circle().inset(by: 0.5).stroke(LinearGradient(colors: [.white.opacity(0.4), .clear],
                                                                        startPoint: .top, endPoint: .center), lineWidth: 1))
                .overlay(Circle().fill(Color.white.opacity(hovered ? 0.12 : 0)))
                .overlay(alignment: .topTrailing) {
                    if note.pinned {
                        Image(systemName: "pin.fill").font(.system(size: 8, weight: .bold))
                            .frame(width: 15, height: 15)
                            .background(Circle().fill(Color(white: 0.17)))
                            .overlay(Circle().stroke(Color.black.opacity(0.6), lineWidth: 1.5))
                            .offset(x: 4, y: -3)
                    }
                }
                .overlay(alignment: .bottomTrailing) {
                    if openTasks > 0 {
                        Text("\(openTasks)").font(.system(size: 8.5, weight: .bold).monospacedDigit())
                            .padding(.horizontal, 3).frame(minWidth: 15, minHeight: 15)
                            .background(Capsule().fill(Color(white: 0.17)))
                            .overlay(Capsule().stroke(Color.black.opacity(0.6), lineWidth: 1.5))
                            .offset(x: 4, y: 3)
                    }
                }
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(note.headline)
        .onHover { inside in
            if inside { model.hovered = note.url } else if model.hovered == note.url { model.hovered = nil }
        }
        .overlay(alignment: .trailing) {
            if hovered {
                HStack(spacing: 9) {
                    Circle().fill(note.color).frame(width: 9, height: 9).shadow(color: note.color, radius: 5)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(note.headline).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                        Text(shown ? String(localized: "Affiché · cliquer pour masquer")
                                   : openTasks > 1 ? String(localized: "\(openTasks) tâches à faire")
                                   : openTasks == 1 ? String(localized: "1 tâche à faire") : String(localized: "Cliquer pour afficher"))
                            .font(.system(size: 11)).foregroundStyle(.secondary)
                    }
                }
                .padding(.leading, 12).padding(.trailing, 16).padding(.vertical, 9)
                .frame(maxWidth: 300, alignment: .leading)
                .fixedSize()
                .nacreGlass(Capsule())
                .offset(x: -(DockController.bubble + 22))
                .allowsHitTesting(false)
                .transition(.opacity.combined(with: .move(edge: .trailing)))
            }
        }
        .animation(.easeOut(duration: 0.15), value: hovered)
    }
}

private struct DockToolButton: View {
    let symbol: String
    let color: Color
    let help: String
    let active: Bool
    var hint = true
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            GlassIcon(symbol: symbol, color: color, size: DockController.bubble, active: active)
                .overlay(IridescentRim(shape: Circle(), strength: active ? Nacre.full : 0, period: Nacre.livePeriod))
                .nacreHover(Circle(), fill: false)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .dockHint(help, enabled: hint)
    }
}

/// Bouton Ressources : deux jauges en anneau, le processeur à l'extérieur et la mémoire à l'intérieur,
/// qui virent à l'orange puis au rouge quand la charge monte. Un clic ouvre le moniteur système.
private struct DockMonitorButton: View {
    @ObservedObject private var monitor = SystemMonitor.shared
    let active: Bool
    var hint = true
    let action: () -> Void

    static let cpuColor = Color.cyan
    static let memoryColor = Color.purple

    /// Couleur d'une jauge : la sienne, orange à partir de 75 %, rouge à partir de 90 %.
    static func tint(_ value: Double, _ base: Color) -> Color { value >= 0.9 ? .red : value >= 0.75 ? .orange : base }

    static func percent(_ value: Double) -> String { SystemMonitor.number(value * 100, 0) + (AppLanguage.isEnglish ? "%" : " %") }

    private var cpu: Double { min(1, max(0, monitor.cpuTotal)) }
    private var memory: Double { monitor.memory.total > 0 ? min(1, max(0, monitor.memory.used / monitor.memory.total)) : 0 }

    var body: some View {
        let size = DockController.bubble
        let line = size * 0.1
        Button(action: action) {
            ZStack {
                Circle().fill(Color.black.opacity(0.38))
                Circle().inset(by: 0.5).stroke(Color.indigo.opacity(active ? 0.7 : 0.35), lineWidth: active ? 1 : 0.6)
                ring(cpu, Self.tint(cpu, Self.cpuColor), inset: size * 0.14, line: line)
                ring(memory, Self.tint(memory, Self.memoryColor), inset: size * 0.14 + line + size * 0.055, line: line)
            }
            .frame(width: size, height: size)
            .shadow(color: active ? Color.indigo.opacity(0.45) : .black.opacity(0.35), radius: active ? 8 : 2, y: active ? 0 : 1)
            .overlay(IridescentRim(shape: Circle(), strength: active ? Nacre.full : 0, period: Nacre.livePeriod))
            .nacreHover(Circle(), fill: false)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .dockHint(String(localized: "Moniteur système") + " · CPU \(Self.percent(cpu)) · RAM \(Self.percent(memory))", enabled: hint)
    }

    /// Un anneau : sa piste, puis l'arc rempli à partir du haut.
    private func ring(_ value: Double, _ color: Color, inset: CGFloat, line: CGFloat) -> some View {
        ZStack {
            Circle().inset(by: inset).stroke(color.opacity(0.2), lineWidth: line)
            Circle().inset(by: inset).trim(from: 0, to: max(0.02, value))
                .stroke(color, style: StrokeStyle(lineWidth: line, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .shadow(color: color.opacity(0.6), radius: 2)
                .animation(.easeOut(duration: 0.6), value: value)
        }
    }
}

private struct DockLiveButton<Label: View>: View {
    let help: String
    var hint = true
    let action: () -> Void
    @ViewBuilder let label: Label

    var body: some View {
        Button(action: action) {
            label.frame(width: DockController.bubble, height: DockController.bubble)
                .background(Circle().fill(Color.white.opacity(0.08)))
                .nacreHover(Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .dockHint(help, enabled: hint)
    }
}

/// Poignée en haut du dock : glisser pour le monter ou le descendre, double-clic pour le recentrer.
private struct DockGrip: View {
    @ObservedObject var model: DockModel
    @StateObject private var hover = DockHoverState()

    var body: some View {
        let grabbed = hover.on || model.drag != 0
        // Posée hors du verre, sur n'importe quel fond : le cœur clair se voit sur du sombre, le bord sombre sur du clair.
        Capsule()
            .fill(Color.white.opacity(grabbed ? 0.95 : 0.6))
            .frame(width: hover.on ? 26 : 20, height: 4)
            .padding(1)
            .background(Capsule().fill(Color.black.opacity(grabbed ? 0.6 : 0.5)))
            .frame(width: DockController.railWidth, height: 14)
            .contentShape(Rectangle())
            .onHover { inside in
                withAnimation(.spring(response: 0.3, dampingFraction: 0.7)) { hover.on = inside }
                (inside ? NSCursor.openHand : NSCursor.arrow).set()
            }
            .gesture(DragGesture(minimumDistance: 2, coordinateSpace: .global)
                .onChanged { model.drag = $0.translation.height; NSCursor.closedHand.set() }
                .onEnded { value in
                    withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) { model.endDrag(value.translation.height) }
                })
            .onTapGesture(count: 2) {
                withAnimation(.spring(response: 0.4, dampingFraction: 0.8)) { model.endDrag(-model.offset) }
            }
            .dockHint(String(localized: "Déplacer le dock (double-clic : recentrer)"))
    }
}

final class DockHoverState: ObservableObject {
    @Published var on = false
}

/// Étiquette qui glisse à gauche d'un bouton du dock au survol : son nom et son raccourci.
/// « Dessiner sur l'écran (⌃⌥D) » devient le titre « Dessiner sur l'écran » et la touche ⌃⌥D.
private struct DockHint: ViewModifier {
    let text: String
    var enabled = true
    @StateObject private var hover = DockHoverState()

    private var parts: (title: String, keys: String?) {
        guard text.hasSuffix(")"), let open = text.range(of: " (", options: .backwards) else { return (text, nil) }
        let inside = String(text[open.upperBound..<text.index(before: text.endIndex)])
        // Seulement si la parenthèse est un raccourci (symboles de touches), pas une explication.
        let isKeys = inside.count <= 12 && inside.contains(where: { "⌃⌥⌘⇧↩⎋".contains($0) })
        return isKeys ? (String(text[..<open.lowerBound]), inside) : (text, nil)
    }

    func body(content: Content) -> some View {
        content
            .onHover { inside in withAnimation(.spring(response: 0.32, dampingFraction: 0.78)) { hover.on = inside } }
            .overlay(alignment: .trailing) {
                if hover.on && enabled {
                    HStack(spacing: 8) {
                        Text(parts.title).font(.system(size: 12.5, weight: .semibold)).lineLimit(1).truncationMode(.tail)
                            .frame(maxWidth: DockController.hintWidth)
                        if let keys = parts.keys { KeyCap(text: keys) }
                    }
                    .padding(.leading, 14).padding(.trailing, parts.keys == nil ? 14 : 6).padding(.vertical, 7)
                    .fixedSize()
                    .nacreGlass(Capsule())
                    .offset(x: -(DockController.bubble + 22))
                    .allowsHitTesting(false)
                    .transition(.asymmetric(
                        insertion: .scale(scale: 0.6, anchor: .trailing).combined(with: .opacity)
                            .combined(with: .offset(x: 14)),
                        removal: .opacity.combined(with: .offset(x: 8))))
                }
            }
            .accessibilityLabel(text)
    }
}

extension View {
    fileprivate func dockHint(_ text: String, enabled: Bool = true) -> some View {
        modifier(DockHint(text: text, enabled: enabled))
    }
}

/// La notification : la goutte du haut s'étire vers la gauche.
private struct DockNoticeView: View {
    let notice: DockNotice
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: notice.icon)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 40, height: 40)
                    .background(Circle().fill(brandColor.gradient))
                    .shadow(color: brandColor.opacity(0.6), radius: 10)
                VStack(alignment: .leading, spacing: 3) {
                    Text(notice.title).font(Nacre.display(14, .bold))
                    Text(notice.message).font(.system(size: 12)).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                Button(action: close) {
                    Image(systemName: "xmark").font(.system(size: 10, weight: .bold))
                        .frame(width: 24, height: 24).background(Circle().fill(Color.white.opacity(0.08)))
                }
                .buttonStyle(.plain).foregroundStyle(.secondary)
                .named("Fermer")
            }
            if notice.primary != nil || notice.secondary != nil {
                HStack(spacing: 8) {
                    Spacer()
                    if let secondary = notice.secondary {
                        Button { close(); secondary.1() } label: {
                            Text(secondary.0).font(.system(size: 12.5, weight: .semibold))
                                .padding(.horizontal, 16).frame(height: 32)
                                .background(Capsule().fill(Color.white.opacity(0.1)))
                                .nacreHover(Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                    if let primary = notice.primary {
                        Button { close(); primary.1() } label: {
                            Text(primary.0).font(.system(size: 12.5, weight: .semibold))
                                .padding(.horizontal, 16).frame(height: 32)
                                .background(Capsule().fill(brandColor))
                                .nacreHover(Capsule(), fill: false)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .padding(16)
        .frame(width: 380)
        .nacreGlass(RoundedRectangle(cornerRadius: 30, style: .continuous))
    }
}

// MARK: - Agrandissement au survol

/// Comme le Dock de macOS : l'icône sous le pointeur grossit, ses voisines un peu moins. La goutte
/// s'allonge pour les contenir (rien ne dépasse), en s'étirant autour du pointeur : l'icône visée reste
/// sous la souris. Les tailles se calculent d'après la place des icônes au repos, figée pendant le
/// survol, pour que l'agrandissement ne se nourrisse pas de lui-même.
final class DockMagnifier: ObservableObject {
    /// Position verticale du pointeur (coordonnées de la fenêtre), ou nil s'il n'est pas sur la goutte.
    @Published var pointer: CGFloat?
    /// Centre vertical de chaque icône au repos (coordonnées de la fenêtre).
    private(set) var centers: [Int: CGFloat] = [:]
    /// Icônes qui ne grossissent pas (« +3 »).
    var fixed: Set<Int> = []

    static let maxScale: CGFloat = 1.3
    /// Distance (en points) au-delà de laquelle une icône ne grossit plus.
    static let reach: CGFloat = 74

    private var reduceMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    /// Mesures de la mise en page : retenues seulement au repos.
    func measured(_ values: [Int: CGFloat]) {
        if pointer == nil { centers = values }
    }

    func scale(_ index: Int) -> CGFloat {
        guard !reduceMotion, !fixed.contains(index), let pointer, let center = centers[index] else { return 1 }
        let t = max(0, 1 - abs(pointer - center) / Self.reach)
        // Courbe douce : maximale sous le pointeur, nulle au bord de la zone.
        return 1 + (Self.maxScale - 1) * t * t * (3 - 2 * t)
    }

    /// Décalage du dock qui fait s'étirer la goutte autour du pointeur : vers le haut de la croissance
    /// des icônes au-dessus, vers le bas de celle des icônes en dessous.
    var shift: CGFloat {
        guard let pointer else { return 0 }
        var above: CGFloat = 0, total: CGFloat = 0
        for (index, center) in centers {
            let grow = (scale(index) - 1) * DockController.bubble
            let fractionAbove = max(0, min(1, (pointer - center) / DockController.bubble + 0.5))
            above += grow * fractionAbove
            total += grow
        }
        return (total - 2 * above) / 2
    }
}

private struct DockCenterKey: PreferenceKey {
    static var defaultValue: [Int: CGFloat] = [:]
    static func reduce(value: inout [Int: CGFloat], nextValue: () -> [Int: CGFloat]) {
        value.merge(nextValue()) { $1 }
    }
}

extension View {
    /// Une icône de la goutte : sa place grandit avec elle, la goutte s'allonge d'autant.
    fileprivate func dockMagnified(_ index: Int, _ magnifier: DockMagnifier, space: String, grows: Bool = true) -> some View {
        if grows { magnifier.fixed.remove(index) } else { magnifier.fixed.insert(index) }
        let scale = magnifier.scale(index)
        return self
            .background(GeometryReader { geo in
                Color.clear.preference(key: DockCenterKey.self, value: [index: geo.frame(in: .global).midY])
            })
            .scaleEffect(scale)
            .frame(height: grows ? DockController.bubble * scale : nil)
            .zIndex(Double(scale))
    }

    /// La goutte qui contient les icônes : suit le pointeur.
    fileprivate func dockMagnifying(_ magnifier: DockMagnifier, space: String) -> some View {
        self
            .onPreferenceChange(DockCenterKey.self) { magnifier.measured($0) }
            .onContinuousHover(coordinateSpace: .global) { phase in
                switch phase {
                case .active(let location):
                    withAnimation(.interactiveSpring(response: 0.22, dampingFraction: 0.85)) { magnifier.pointer = location.y }
                case .ended:
                    withAnimation(.spring(response: 0.32, dampingFraction: 0.82)) { magnifier.pointer = nil }
                }
            }
    }
}
