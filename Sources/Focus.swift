import AppKit
import SwiftUI

/// Sessions de concentration, rappels de pause et écran anti-distraction (comme Rize).
final class FocusController: ObservableObject {
    static let shared = FocusController()

    @Published private(set) var sessionStart: Date?
    @Published private(set) var sessionMinutes = 50
    /// Titre de la tâche sur laquelle porte la session.
    @Published private(set) var task: String?
    @Published private(set) var breakEnd: Date?
    @Published private(set) var now = Date()
    private var sessionDistractions = 0
    private var ticker: Timer?

    /// Début du travail sans interruption (remis à zéro après 5 min d'inactivité ou une pause).
    private(set) var workingSince: Date?
    private var snoozeUntil = Date.distantPast
    /// Apps ou sites autorisés quelques minutes pendant la session (« continuer quand même »).
    private var allowedUntil: [String: Date] = [:]
    /// Dernière app de travail, pour y revenir depuis l'écran anti-distraction.
    private weak var lastWorkApp: NSRunningApplication?

    private var toast: OverlayPanel?
    private var shield: OverlayPanel?
    private var breakWindows: [OverlayPanel] = []

    var isInSession: Bool { sessionStart != nil }
    var isOnBreak: Bool { breakEnd != nil }

    var sessionRemaining: TimeInterval {
        guard let start = sessionStart else { return 0 }
        return max(0, Double(sessionMinutes * 60) - now.timeIntervalSince(start))
    }

    var breakRemaining: TimeInterval { max(0, breakEnd?.timeIntervalSince(now) ?? 0) }

    /// Texte pour la barre des menus (« 24:10 » pendant une session ou une pause).
    var menuBarText: String? {
        if isOnBreak { return "☕︎ " + PresentationTimer.format(Int(breakRemaining.rounded(.up))) }
        if isInSession { return PresentationTimer.format(Int(sessionRemaining.rounded(.up))) }
        return nil
    }

    // MARK: Sessions

    func toggleSession() { isInSession ? stopSession() : startSession() }

    func startSession(minutes: Int? = nil, task: String? = nil) {
        // Changer de tâche en cours de route : le temps déjà passé compte.
        stopSession()
        endBreak(early: true)
        self.task = task
        sessionMinutes = minutes ?? Settings.shared.focusMinutes
        sessionStart = Date()
        sessionDistractions = 0
        allowedUntil = [:]
        hideToast()
        startTicker()
        showToast(icon: "scope", title: String(localized: "Session de concentration · \(sessionMinutes) min"),
                  message: task ?? (Settings.shared.blockDistractions
                    ? String(localized: "Les apps et sites qui distraient seront interceptés.")
                    : String(localized: "Bon travail ! Leurenn compte le temps pour vous.")),
                  autoHide: 4)
        changed()
    }

    func stopSession(completed: Bool = false) {
        guard let start = sessionStart else { return }
        ActivityTracker.shared.addSession(FocusRecord(
            start: start, end: Date(), plannedMinutes: sessionMinutes,
            completed: completed, distractions: sessionDistractions))
        sessionStart = nil
        task = nil
        hideShield()
        stopTickerIfIdle()
        changed()
    }

    // MARK: Pauses

    func startBreak(minutes: Int? = nil) {
        if isInSession { stopSession(completed: sessionRemaining <= 0) }
        hideToast()
        breakEnd = Date().addingTimeInterval(Double((minutes ?? Settings.shared.breakMinutes) * 60))
        workingSince = nil
        showBreakScreen()
        startTicker()
        changed()
    }

    func endBreak(early: Bool = false) {
        guard breakEnd != nil else { return }
        breakEnd = nil
        workingSince = nil
        breakWindows.forEach { $0.orderOut(nil) }
        breakWindows = []
        stopTickerIfIdle()
        if !early {
            showToast(icon: "figure.walk", title: String(localized: "Fin de la pause"),
                      message: String(localized: "Prêt à reprendre ? Lancez une session pour rester concentré."),
                      primary: (String(localized: "Session \(Settings.shared.focusMinutes) min"), { [weak self] in self?.startSession() }),
                      autoHide: 20)
        }
        changed()
    }

    private func snoozeBreak() {
        snoozeUntil = Date().addingTimeInterval(10 * 60)
        hideToast()
    }

    // MARK: Observations du suivi (toutes les 5 s)

    func observe(key: ActivityKey?, idle: TimeInterval, app: NSRunningApplication?) {
        let now = Date()
        if idle >= 300 || key == nil {
            workingSince = nil
        } else if workingSince == nil {
            workingSince = now.addingTimeInterval(-idle)
        }
        guard let key else { return }
        if key.category.kind == .work { lastWorkApp = app }
        checkBreak(now)
        checkDistraction(key, app: app, now: now)
    }

    private func checkBreak(_ now: Date) {
        let limit = Settings.shared.breakReminderMinutes
        guard limit > 0, let since = workingSince, now.timeIntervalSince(since) >= Double(limit * 60),
              now >= snoozeUntil, !isOnBreak, toast == nil, !isPresenting else { return }
        let worked = Int(now.timeIntervalSince(since) / 60)
        showToast(icon: "cup.and.saucer.fill", title: String(localized: "Faites une pause"),
                  message: String(localized: "\(DayStats.format(Double(worked * 60))) de travail sans arrêt. Quelques minutes loin de l'écran aident à rester concentré."),
                  primary: (String(localized: "Pause \(Settings.shared.breakMinutes) min"), { [weak self] in self?.startBreak() }),
                  secondary: (String(localized: "Plus tard"), { [weak self] in self?.snoozeBreak() }),
                  autoHide: 60, onAutoHide: { [weak self] in self?.snoozeBreak() })
    }

    /// Pas de rappel ni d'interception en plein dessin ou pendant le minuteur de présentation.
    private var isPresenting: Bool {
        OverlayManager.shared.isDrawing || OverlayManager.shared.timer.isRunning
    }

    private func checkDistraction(_ key: ActivityKey, app: NSRunningApplication?, now: Date) {
        guard isInSession, Settings.shared.blockDistractions, key.category.kind == .distraction,
              shield == nil, !isPresenting, (allowedUntil[key.id] ?? .distantPast) < now else { return }
        sessionDistractions += 1
        showShield(for: key, app: app)
    }

    // MARK: Minuterie

    private func startTicker() {
        now = Date()
        guard ticker == nil else { return }
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(timer, forMode: .common)
        ticker = timer
    }

    private func stopTickerIfIdle() {
        guard !isInSession, !isOnBreak else { return }
        ticker?.invalidate()
        ticker = nil
    }

    private func tick() {
        now = Date()
        if isInSession, sessionRemaining <= 0 {
            let minutes = sessionMinutes, task = task.flatMap(TodoStore.shared.open(titled:))
            stopSession(completed: true)
            NSSound(named: "Glass")?.play()
            let pause: (String, () -> Void) = (String(localized: "Pause \(Settings.shared.breakMinutes) min"), { [weak self] in self?.startBreak() })
            showToast(icon: "checkmark.seal.fill", title: String(localized: "Session terminée"),
                      message: task.map { String(localized: "\(minutes) min sur « \($0.info.title) ».") }
                        ?? String(localized: "\(minutes) min de concentration. Une courte pause avant la suite ?"),
                      primary: task.map { item in (String(localized: "Marquer comme faite"), { TodoStore.shared.toggle(item.id) }) } ?? pause,
                      secondary: task == nil ? (String(localized: "Fermer"), { [weak self] in self?.hideToast() }) : pause, autoHide: 60)
        }
        if isOnBreak, breakRemaining <= 0 {
            NSSound(named: "Glass")?.play()
            endBreak()
        }
        changed()
    }

    private func changed() {
        NotificationCenter.default.post(name: .focusChanged, object: nil)
    }

    // MARK: Fenêtres

    private func showToast(icon: String, title: String, message: String,
                           primary: (String, () -> Void)? = nil, secondary: (String, () -> Void)? = nil,
                           autoHide: TimeInterval, onAutoHide: (() -> Void)? = nil) {
        hideToast()
        let view = FocusToastView(icon: icon, title: title, message: message,
                                  primary: primary.map { p in (p.0, { [weak self] in self?.hideToast(); p.1() }) },
                                  secondary: secondary.map { s in (s.0, { [weak self] in self?.hideToast(); s.1() }) },
                                  close: { [weak self] in self?.hideToast() })
        let screen = NSScreen.main?.visibleFrame ?? .zero
        let size = NSSize(width: 340, height: primary == nil ? 84 : 132)
        let panel = OverlayPanel(rect: NSRect(x: screen.maxX - size.width - 16, y: screen.maxY - size.height - 12,
                                              width: size.width, height: size.height),
                                 content: view, cornerRadius: 22, level: .statusBar)
        panel.alphaValue = 0
        panel.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { $0.duration = 0.25; panel.animator().alphaValue = 1 }
        toast = panel
        DispatchQueue.main.asyncAfter(deadline: .now() + autoHide) { [weak self, weak panel] in
            guard let self, let panel, self.toast === panel else { return }
            self.hideToast()
            onAutoHide?()
        }
    }

    func hideToast() {
        guard let panel = toast else { return }
        toast = nil
        NSAnimationContext.runAnimationGroup({ $0.duration = 0.2; panel.animator().alphaValue = 0 },
                                             completionHandler: { panel.orderOut(nil) })
    }

    private func showShield(for key: ActivityKey, app: NSRunningApplication?) {
        let screen = NSScreen.main?.frame ?? .zero
        let model = ShieldModel(title: key.title, remaining: { [weak self] in self?.sessionRemaining ?? 0 })
        let view = DistractionShieldView(
            model: model,
            backToWork: { [weak self] in
                self?.hideShield()
                if let work = self?.lastWorkApp, !work.isTerminated {
                    work.activate()
                } else {
                    app?.hide()
                }
            },
            allow: { [weak self] in
                self?.allowedUntil[key.id] = Date().addingTimeInterval(5 * 60)
                self?.hideShield()
            },
            endSession: { [weak self] in self?.stopSession() })
        let panel = OverlayPanel(rect: screen, content: view, cornerRadius: 0, level: .screenSaver, dim: true)
        panel.onEscape = { [weak self] in self?.hideShield() }
        panel.alphaValue = 0
        panel.orderFrontRegardless()
        panel.makeKey()
        NSAnimationContext.runAnimationGroup { $0.duration = 0.3; panel.animator().alphaValue = 1 }
        shield = panel
        model.start()
    }

    private func hideShield() {
        guard let panel = shield else { return }
        shield = nil
        NSAnimationContext.runAnimationGroup({ $0.duration = 0.2; panel.animator().alphaValue = 0 },
                                             completionHandler: { panel.orderOut(nil) })
    }

    private func showBreakScreen() {
        breakWindows.forEach { $0.orderOut(nil) }
        breakWindows = NSScreen.screens.map { screen in
            let view = BreakScreenView(controller: self, primary: screen == NSScreen.main)
            let panel = OverlayPanel(rect: screen.frame, content: view, cornerRadius: 0, level: .screenSaver, dim: true)
            panel.onEscape = { [weak self] in self?.endBreak(early: true) }
            panel.alphaValue = 0
            panel.orderFrontRegardless()
            NSAnimationContext.runAnimationGroup { $0.duration = 0.4; panel.animator().alphaValue = 1 }
            return panel
        }
        breakWindows.first?.makeKey()
    }
}

// MARK: - Fenêtre en verre sans bordure

/// Panneau flottant sans bordure, en verre (rappels) ou plein écran assombri (pause, distraction).
final class OverlayPanel: NSPanel {
    var onEscape: (() -> Void)?

    init<V: View>(rect: NSRect, content: V, cornerRadius: CGFloat, level: NSWindow.Level, dim: Bool = false) {
        super.init(contentRect: rect, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        self.level = level
        isFloatingPanel = true
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        backgroundColor = .clear
        isOpaque = false
        hasShadow = !dim
        hidesOnDeactivate = false
        isReleasedWhenClosed = false

        let hosting = NSHostingView(rootView: content.environment(\.colorScheme, .dark))
        hosting.translatesAutoresizingMaskIntoConstraints = false
        let container: NSView
        if dim {
            let backdrop = NSVisualEffectView()
            backdrop.material = .fullScreenUI
            backdrop.blendingMode = .behindWindow
            backdrop.state = .active
            backdrop.appearance = NSAppearance(named: .darkAqua)
            let shade = NSView()
            shade.wantsLayer = true
            shade.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.35).cgColor
            shade.translatesAutoresizingMaskIntoConstraints = false
            backdrop.addSubview(shade)
            backdrop.addSubview(hosting)
            pin(shade, to: backdrop)
            pin(hosting, to: backdrop)
            container = backdrop
        } else {
            let glass = GlassView(cornerRadius: cornerRadius, tint: Nacre.smoke,
                                  fill: NSColor.black.withAlphaComponent(0.3))
            glass.contentView.addSubview(hosting)
            pin(hosting, to: glass.contentView)
            container = glass
        }
        contentView = container
    }

    private func pin(_ view: NSView, to parent: NSView) {
        NSLayoutConstraint.activate([
            view.leadingAnchor.constraint(equalTo: parent.leadingAnchor),
            view.trailingAnchor.constraint(equalTo: parent.trailingAnchor),
            view.topAnchor.constraint(equalTo: parent.topAnchor),
            view.bottomAnchor.constraint(equalTo: parent.bottomAnchor),
        ])
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func cancelOperation(_ sender: Any?) { onEscape?() }
}

// MARK: - Vues

struct FocusToastView: View {
    let icon: String
    let title: String
    let message: String
    let primary: (String, () -> Void)?
    let secondary: (String, () -> Void)?
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: icon)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 34, height: 34)
                    .background(Circle().fill(brandColor.gradient))
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.system(size: 13, weight: .semibold))
                    Text(message).font(.system(size: 11.5)).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                Button(action: close) { Image(systemName: "xmark").font(.system(size: 10, weight: .bold)) }
                    .buttonStyle(.plain).named("Fermer").foregroundStyle(.secondary)
            }
            if primary != nil || secondary != nil {
                HStack(spacing: 8) {
                    Spacer()
                    if let secondary {
                        Button(secondary.0, action: secondary.1).modifier(FocusButton(prominent: false))
                    }
                    if let primary {
                        Button(primary.0, action: primary.1).modifier(FocusButton(prominent: true))
                    }
                }
            }
        }
        .padding(14)
    }
}

/// Bouton en verre (Liquid Glass sur macOS 26), teinté pour l'action principale.
struct FocusButton: ViewModifier {
    var prominent: Bool
    var large = false

    func body(content: Content) -> some View {
        let sized = content
            .font(.system(size: large ? 14 : 12, weight: .semibold))
            .controlSize(large ? .large : .regular)
            .tint(brandColor)
        if #available(macOS 26.0, *) {
            if prominent { sized.buttonStyle(.glassProminent) } else { sized.buttonStyle(.glass) }
        } else {
            if prominent { sized.buttonStyle(.borderedProminent) } else { sized.buttonStyle(.bordered) }
        }
    }
}

/// Compte à rebours (10 s par défaut) avant de pouvoir continuer vers la distraction (« urge surfing »).
final class ShieldModel: ObservableObject {
    let title: String
    let remaining: () -> TimeInterval
    @Published var wait = Settings.shared.distractionDelay
    private var timer: Timer?

    init(title: String, remaining: @escaping () -> TimeInterval) {
        self.title = title
        self.remaining = remaining
    }

    func start() {
        let t = Timer(timeInterval: 1, repeats: true) { [weak self] timer in
            guard let self else { timer.invalidate(); return }
            self.wait -= 1
            if self.wait <= 0 { timer.invalidate() }
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    deinit { timer?.invalidate() }
}

private struct DistractionShieldView: View {
    @ObservedObject var model: ShieldModel
    let backToWork: () -> Void
    let allow: () -> Void
    let endSession: () -> Void

    var body: some View {
        VStack(spacing: 22) {
            Image(systemName: "scope")
                .font(.system(size: 34, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 76, height: 76)
                .modifier(GlassCard(cornerRadius: 38, tint: brandColor.opacity(0.8)))
            VStack(spacing: 8) {
                Text("Vous êtes en session de concentration")
                    .font(.system(size: 26, weight: .bold))
                Text("« \(model.title) » fait partie de vos distractions. Encore \(DayStats.format(model.remaining())) avant la fin de la session.")
                    .font(.system(size: 15))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 460)
            }
            HStack(spacing: 12) {
                Button(action: allow) {
                    (model.wait > 0 ? Text("Continuer dans \(model.wait) s") : Text("Continuer 5 min")).frame(minWidth: 150)
                }
                .modifier(FocusButton(prominent: false, large: true))
                .disabled(model.wait > 0)
                Button(action: backToWork) { Text("Revenir au travail").frame(minWidth: 150) }
                    .modifier(FocusButton(prominent: true, large: true))
                    .keyboardShortcut(.defaultAction)
            }
            Button("Arrêter la session", action: endSession)
                .buttonStyle(.borderless)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
        }
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct BreakScreenView: View {
    @ObservedObject var controller: FocusController
    let primary: Bool

    var body: some View {
        VStack(spacing: 18) {
            Image(systemName: "cup.and.saucer.fill")
                .font(.system(size: 30, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 72, height: 72)
                .modifier(GlassCard(cornerRadius: 36, tint: Color.teal.opacity(0.7)))
            Text("Pause")
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(.secondary)
            Text(PresentationTimer.format(Int(controller.breakRemaining.rounded(.up))))
                .font(.system(size: 84, weight: .bold, design: .rounded).monospacedDigit())
            Text(primary ? String(localized: "Levez-vous, étirez-vous, regardez au loin. Vous reprendrez plus frais.") : "")
                .font(.system(size: 15))
                .foregroundStyle(.secondary)
            if primary {
                Button { controller.endBreak(early: true) } label: { Text("Terminer la pause").frame(minWidth: 160) }
                    .modifier(FocusButton(prominent: false, large: true))
                    .padding(.top, 8)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
