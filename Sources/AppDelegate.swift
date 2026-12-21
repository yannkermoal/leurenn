import ServiceManagement
import AppKit
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate {
    private var statusItem: NSStatusItem!
    private let popover = NSPopover()
    private let panelModel = PanelModel()
    private let keyMonitor = KeyMonitor()
    private var mouseMonitors: [Any] = []
    private var meetingClock: Timer?
    /// Faux si l'app s'est arrêtée tout de suite pour se ranger dans Applications : rien à enregistrer.
    private var launched = false
    private let settings = Settings.shared
    private var overlays: OverlayManager { OverlayManager.shared }

    // Codes physiques des touches (identiques en AZERTY et QWERTY)
    private enum Key { static let d = 2, k = 40, c = 8, x = 7, s = 1, l = 37, p = 35, r = 15, t = 17, n = 45, o = 31, f = 3, j = 38, m = 46, b = 11, e = 14, g = 5 }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Lancée depuis l'image disque ou les Téléchargements : proposer de se ranger dans Applications.
        if AppMover.offerIfNeeded() { return }
        launched = true
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.target = self
        statusItem.button?.action = #selector(togglePanel)
        setUpPanel()
        updateIcon()

        overlays.rebuild()
        NotesStorage.migrateLegacyFolder()
        PostItController.shared.loadAll()
        PinnedCapture.warmUpTextRecognition()
        ActivityTracker.shared.start()
        enableLoginItemOnce()
        installMouseMonitors()
        registerHotKeys()
        DictationController.shared.installShortcut()
        DictationController.shared.offerModelDownloadOnce()
        Updater.shared.start()
        installEditMenu()
        ClipboardHistory.shared.start()
        LauncherController.shared.installShortcut()
        AppHotkeys.shared.reload()
        MeetingRecorder.shared.startDetection()
        DockController.shared.start()
        SecureInputWatcher.shared.start()
        ScreenShareWatcher.shared.ownCaptureActive = {
            OverlayManager.shared.magnifier.isActive || MeetingRecorder.shared.isRecording || ScreenRecorder.shared.isRecording
        }
        ScreenShareWatcher.shared.start()
        SnippetExpander.shared.start()
        ScreenMemory.shared.refresh()
        // Bibliothèques déjà ajoutées par l'utilisateur : seuls les fichiers modifiés sont relus.
        DispatchQueue.main.asyncAfter(deadline: .now() + 20) {
            LibraryStore.shared.refreshAll()
            VectorStore.shared.scheduleSync(after: 10)
        }
        meetingClock = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            if MeetingRecorder.shared.isRecording { self?.updateIcon() }
        }

        keyMonitor.onKey = { OverlayManager.shared.showKey($0) }
        // Le raccourci de la dictée, et ⇥ pendant la dictée (choix du traitement), ne s'affichent pas.
        keyMonitor.ignore = { DictationShortcut.current.matches($0) || (DictationController.shared.isActive && $0.keyCode == 48) }
        keyMonitor.onStateChange = { [weak self] in
            self?.updateIcon()
            self?.panelModel.refresh()
        }

        NotificationCenter.default.addObserver(forName: .settingsChanged, object: nil, queue: .main) { [weak self] _ in
            self?.applyKeyMonitorState()
            OverlayManager.shared.settingsChanged()
            DictationController.shared.refreshShortcut()
            LauncherController.shared.installShortcut()
            AppHotkeys.shared.reload()
        }
        NotificationCenter.default.addObserver(forName: .drawingStateChanged, object: nil, queue: .main) { [weak self] _ in
            self?.updateIcon()
        }
        NotificationCenter.default.addObserver(forName: .focusChanged, object: nil, queue: .main) { [weak self] _ in
            self?.updateIcon()
        }
        NotificationCenter.default.addObserver(forName: .dictationChanged, object: nil, queue: .main) { [weak self] _ in
            self?.updateIcon()
        }

        if settings.didOnboard {
            applyKeyMonitorState()
        } else {
            showWelcome()
        }
    }

    /// L'historique n'est complet que si l'app tourne toujours : on l'ouvre au démarrage du Mac
    /// (une seule fois ; désactivable dans Réglages › Général).
    private func enableLoginItemOnce() {
        guard !settings.loginItemSet else { return }
        settings.loginItemSet = true
        if SMAppService.mainApp.status != .enabled { try? SMAppService.mainApp.register() }
    }

    func applicationWillTerminate(_ notification: Notification) {
        guard launched else { return }
        if FocusController.shared.isInSession { FocusController.shared.stopSession() }
        PostItController.shared.saveAll()
        ActivityTracker.shared.save()
        ActivityTracker.shared.writeSummary()
        GGUFEngine.shared.shutdown()
        // Mise à jour téléchargée : elle remplace l'app pendant l'arrêt, la nouvelle version démarre au prochain lancement.
        Updater.shared.applyStaged(relaunch: false)
    }

    // MARK: Panneau en verre

    private func setUpPanel() {
        panelModel.keysNeedPermission = { [weak self] in
            guard let self else { return false }
            return self.settings.showKeys && !self.keyMonitor.isRunning
        }
        panelModel.requestKeyPermission = { [weak self] in
            self?.popover.performClose(nil)
            self?.requestKeyPermission()
            self?.keyMonitor.start()
        }
        panelModel.showHelp = { [weak self] in
            self?.popover.performClose(nil)
            self?.showHelp()
        }
        panelModel.close = { [weak self] in self?.popover.performClose(nil) }

        let hosting = NSHostingController(rootView: ControlPanel(model: panelModel))
        hosting.sizingOptions = [.preferredContentSize]
        popover.contentViewController = hosting
        popover.behavior = .transient
        popover.animates = true
        popover.delegate = self
    }

    /// En fermant le panneau, on rend la main à l'app où l'on travaillait.
    func popoverDidClose(_ notification: Notification) {
        guard !overlays.isDrawing, NSApp.isActive, NSApp.modalWindow == nil, !AppFront.holdsFront,
              let app = panelModel.frontApp, app.processIdentifier != ProcessInfo.processInfo.processIdentifier
        else { return }
        app.activate()
    }

    @objc private func togglePanel() {
        guard let button = statusItem.button else { return }
        if popover.isShown {
            popover.performClose(nil)
        } else {
            panelModel.frontApp = NSWorkspace.shared.frontmostApplication
            panelModel.showSettings = false
            panelModel.refresh()
            activate() // sinon le panneau s'affiche comme une fenêtre inactive (grisé)
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            popover.contentViewController?.view.window?.makeKey()
        }
    }

    // MARK: Démarrage

    private func showWelcome() {
        settings.didOnboard = true
        activate()
        let alert = NSAlert()
        alert.messageText = String(localized: "Bienvenue dans Touch Present")
        alert.informativeText = String(localized: """
        Cliquez sur l'icône en haut à droite de l'écran pour ouvrir le panneau de contrôle.

        Raccourcis à retenir :
        ⌃⌥D  dessiner sur l'écran (Échap pour arrêter)
        ⌃⌥K  afficher / masquer les touches
        ⌃⌥S  projecteur      ⌃⌥L  loupe

        Pour afficher les touches, macOS va vous demander l'autorisation « Surveillance de l'entrée ». \
        Activez Touch Present dans Réglages Système, l'affichage démarrera tout seul.
        """)
        alert.addButton(withTitle: String(localized: "Autoriser l'affichage des touches"))
        alert.addButton(withTitle: String(localized: "Plus tard"))
        if alert.runModal() == .alertFirstButtonReturn {
            requestKeyPermission()
        }
        applyKeyMonitorState()
    }

    private func applyKeyMonitorState() {
        if settings.showKeys { keyMonitor.start() } else { keyMonitor.stop() }
        SnippetExpander.shared.refresh()
        updateIcon()
    }

    private func installMouseMonitors() {
        let types: NSEvent.EventTypeMask = [
            .mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged,
            .leftMouseDown, .rightMouseDown, .leftMouseUp, .rightMouseUp, .scrollWheel,
        ]
        // Moniteur global : événements reçus par les autres apps.
        // Moniteur local : événements reçus par Touch Present (ses fenêtres transparentes).
        let handler: (Bool) -> (NSEvent) -> Void = { isGlobal in { event in
            let m = OverlayManager.shared
            switch event.type {
            case .scrollWheel: m.scrolled(event, reachedContent: isGlobal)
            case .leftMouseDown, .rightMouseDown: m.mouseDown(event)
            case .leftMouseUp, .rightMouseUp: m.mouseUp()
            default: m.mouseMoved()
            }
        } }
        let global = handler(true), local = handler(false)
        if let g = NSEvent.addGlobalMonitorForEvents(matching: types, handler: global) { mouseMonitors.append(g) }
        if let l = NSEvent.addLocalMonitorForEvents(matching: types, handler: { local($0); return $0 }) {
            mouseMonitors.append(l)
        }
    }

    private func registerHotKeys() {
        let hk = HotKeyCenter.shared
        hk.register(keyCode: Key.d) { OverlayManager.shared.toggleDrawing() }
        hk.register(keyCode: Key.x) { OverlayManager.shared.clearDrawings() }
        hk.register(keyCode: Key.k) { Settings.shared.showKeys.toggle() }
        hk.register(keyCode: Key.c) { Settings.shared.highlightCursor.toggle() }
        hk.register(keyCode: Key.s) { OverlayManager.shared.toggleSpotlight() }
        hk.register(keyCode: Key.l) { OverlayManager.shared.toggleMagnifier() }
        hk.register(keyCode: Key.p) { OverlayManager.shared.captureScreen() }
        hk.register(keyCode: Key.r) { OverlayManager.shared.captureSelection() }
        hk.register(keyCode: Key.t) { OverlayManager.shared.timer.toggle() }
        hk.register(keyCode: Key.n) { PostItController.shared.newNote() }
        hk.register(keyCode: Key.o) { TodoPanelController.shared.toggle() }
        hk.register(keyCode: Key.f) { FocusController.shared.toggleSession() }
        hk.register(keyCode: Key.j) { DashboardController.shared.toggle() }
        hk.register(keyCode: Key.m) { MeetingRecorder.shared.toggle() }
        hk.register(keyCode: Key.b) { DockController.shared.toggle() }
        hk.register(keyCode: Key.e) { PrompterController.shared.toggle() }
        hk.register(keyCode: Key.g) { DemoMode.shared.toggle() }
        WindowManager.registerShortcuts()
    }

    /// Menu Édition invisible : ⌘C, ⌘V, ⌘X, ⌘A, ⌘Z dans les champs de texte (lanceur, post-it, tâches).
    private func installEditMenu() {
        let main = NSMenu()
        let editItem = NSMenuItem()
        let edit = NSMenu(title: String(localized: "Édition"))
        edit.addItem(withTitle: String(localized: "Annuler la frappe", defaultValue: "Annuler"), action: Selector(("undo:")), keyEquivalent: "z")
        let redo = edit.addItem(withTitle: String(localized: "Rétablir"), action: Selector(("redo:")), keyEquivalent: "z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        edit.addItem(.separator())
        edit.addItem(withTitle: String(localized: "Couper"), action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: String(localized: "Copier"), action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: String(localized: "Coller"), action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: String(localized: "Tout sélectionner"), action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = edit
        main.addItem(editItem)
        NSApp.mainMenu = main
    }

    private func updateIcon() {
        guard let button = statusItem?.button else { return }
        let symbol: String
        let focus = FocusController.shared
        let meeting = MeetingRecorder.shared
        if let text = meeting.menuBarText ?? focus.menuBarText {
            statusItem.length = NSStatusItem.variableLength
            button.attributedTitle = NSAttributedString(string: " " + text, attributes: [
                .font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium)])
            button.imagePosition = .imageLeading
        } else if statusItem.length != NSStatusItem.squareLength {
            statusItem.length = NSStatusItem.squareLength
            button.title = ""
            button.imagePosition = .imageOnly
        }
        if meeting.isRecording {
            symbol = "record.circle.fill"
        } else if DictationController.shared.isActive {
            symbol = "waveform"
        } else if overlays.isDrawing {
            symbol = "pencil.tip.crop.circle.fill"
        } else if settings.showKeys && !keyMonitor.isRunning {
            symbol = "exclamationmark.triangle"
        } else if focus.isOnBreak {
            symbol = "cup.and.saucer.fill"
        } else if focus.isInSession {
            symbol = "scope"
        } else {
            symbol = "cursorarrow.rays"
        }
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: "Touch Present")
        image?.isTemplate = true
        button.image = image
        button.toolTip = "Touch Present"
    }

    // MARK: Autorisations et aide

    private func requestKeyPermission() {
        if !CGRequestListenEventAccess(),
           let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent") {
            NSWorkspace.shared.open(url)
        }
    }

    /// Fenêtre des raccourcis (aussi ouverte depuis les réglages).
    func showShortcuts() { showHelp() }

    /// Fenêtre des raccourcis, en cartes (style Nacre noire).
    private func showHelp() { ShortcutsWindowController.shared.show() }

    private func activate() {
        AppFront.activate()
    }
}
