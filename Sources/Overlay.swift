import AppKit

/// Fenêtre transparente qui couvre un écran entier, au-dessus de tout.
final class OverlayWindow: NSWindow {
    let overlayView: OverlayView

    init(screen: NSScreen) {
        overlayView = OverlayView(frame: NSRect(origin: .zero, size: screen.frame.size), screen: screen)
        super.init(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        level = .screenSaver
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        ignoresMouseEvents = true
        isReleasedWhenClosed = false
        acceptsMouseMovedEvents = true
        contentView = overlayView
        setFrame(screen.frame, display: false)
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

/// Contenu d'un écran, de bas en haut : tableau, dessins, projecteur, curseur, touches, minuteur, barre d'outils.
final class OverlayView: NSView {
    let board: BoardView
    let canvas: CanvasView
    let spotlight: SpotlightView
    let cursor: CursorView
    let hud: KeystrokeHUD
    let timer = TimerView()
    let toolbar = DrawingToolbar()
    private let topInset: CGFloat

    init(frame: NSRect, screen: NSScreen) {
        topInset = screen.frame.maxY - screen.visibleFrame.maxY
        let full = NSRect(origin: .zero, size: frame.size)
        board = BoardView(frame: full)
        canvas = CanvasView(frame: full)
        spotlight = SpotlightView(frame: full)
        cursor = CursorView(frame: full)
        hud = KeystrokeHUD(frame: full)
        hud.topInset = topInset
        hud.bottomInset = screen.visibleFrame.minY - screen.frame.minY
        super.init(frame: frame)
        wantsLayer = true
        for v in [board, canvas, spotlight, cursor, hud] as [NSView] {
            v.autoresizingMask = [.width, .height]
            addSubview(v)
        }
        addSubview(timer)
        toolbar.isHidden = true
        addSubview(toolbar)
    }

    required init?(coder: NSCoder) { fatalError() }

    func setDrawing(_ on: Bool) {
        canvas.isActive = on
        toolbar.isHidden = !on
        toolbar.refresh()
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let size = toolbar.fittingSize
        toolbar.frame = NSRect(x: ((bounds.width - size.width) / 2).rounded(),
                               y: bounds.height - topInset - size.height - 12,
                               width: size.width, height: size.height)
        let t = timer.frame.size
        timer.setFrameOrigin(NSPoint(x: bounds.width - t.width - 18, y: bounds.height - topInset - t.height - 12))
    }
}

/// Chef d'orchestre : une fenêtre par écran, le dessin, le curseur, les touches et les effets.
final class OverlayManager {
    enum Board { case none, white, black }

    static let shared = OverlayManager()

    private(set) var overlays: [OverlayWindow] = []
    private(set) var isDrawing = false
    /// Échap pendant le dessin, pris au niveau du système : il quitte le mode dessin même quand
    /// le calque n'a pas le clavier (dessin lancé depuis le dock, la barre d'outils, une autre app).
    private var escapeID: UInt32?
    private var previousApp: NSRunningApplication?
    private var history: [CanvasView] = []
    private var mousePressed = false
    private var scrollRestore: DispatchWorkItem?

    let timer = PresentationTimer()
    let magnifier = Magnifier()

    // MARK: État du dessin

    var tool: Tool = .pen {
        didSet {
            if tool.isShape { lastShape = tool }
            if tool != .text { canvases.forEach { $0.commitText() } }
            canvases.forEach { $0.window?.invalidateCursorRects(for: $0) }
            refreshToolbars()
        }
    }
    /// Dernière forme utilisée (bouton « Formes » de la barre d'outils).
    private(set) var lastShape: Tool = .arrow
    var colorIndex = 0 {
        didSet {
            canvases.forEach { $0.setEditingColor(Palette.color(colorIndex)) }
            refreshToolbars()
        }
    }
    var widthIndex = 1 { didSet { refreshToolbars() } }
    var widthScale: CGFloat { Tool.widths[widthIndex] }
    /// Remplir rectangles, cercles, triangles, étoiles et bulles.
    var fillShapes = false { didSet { refreshToolbars() } }
    var board: Board = .none {
        didSet {
            overlays.forEach { $0.overlayView.board.mode = board }
            refreshToolbars()
        }
    }
    /// Prochain numéro de pastille (repart à 1 quand on efface).
    var nextNumber: Int { (canvases.map(\.highestNumber).max() ?? 0) + 1 }

    // MARK: Effets

    var spotlightOn = false {
        didSet { mouseMoved(); notifyState() }
    }

    private var canvases: [CanvasView] { overlays.map { $0.overlayView.canvas } }
    /// Vrai pendant qu'on tape un texte dans le mode dessin.
    var isEditingText: Bool { canvases.contains { $0.isEditingText } }

    private init() {
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                               object: nil, queue: .main) { [weak self] _ in
            self?.rebuild()
        }
        timer.onUpdate = { [weak self] in self?.updateTimer() }
        magnifier.onFrame = { [weak self] image, screen in self?.showLens(image, on: screen) }
        magnifier.onStop = { [weak self] _ in
            self?.hideLens()
            self?.notifyState()
            showScreenRecordingAlert()
        }
    }

    func notifyState() {
        NotificationCenter.default.post(name: .drawingStateChanged, object: nil)
    }

    func rebuild() {
        overlays.forEach { $0.orderOut(nil) }
        history.removeAll()
        overlays = NSScreen.screens.map { OverlayWindow(screen: $0) }
        overlays.forEach {
            $0.overlayView.board.mode = isDrawing ? board : .none
            $0.orderFrontRegardless()
        }
        if isDrawing {
            overlays.forEach { $0.ignoresMouseEvents = false; $0.overlayView.setDrawing(true) }
        }
        updateTimer()
        mouseMoved()
    }

    private func overlay(at point: NSPoint) -> OverlayWindow? {
        overlays.first { NSMouseInRect(point, $0.frame, false) } ?? overlays.first
    }

    // MARK: Curseur, projecteur

    func mouseMoved() {
        let p = NSEvent.mouseLocation
        let showRing = Settings.shared.highlightCursor && !isDrawing && !magnifier.isActive
        for o in overlays {
            let inside = NSMouseInRect(p, o.frame, false)
            let local = NSPoint(x: p.x - o.frame.minX, y: p.y - o.frame.minY)
            o.overlayView.cursor.update(point: (showRing && inside) ? local : nil, pressed: mousePressed)
            o.overlayView.spotlight.update(visible: spotlightOn, hole: inside ? local : nil)
        }
        magnifier.mouseMoved()
    }

    func mouseDown(_ event: NSEvent) {
        mousePressed = true
        mouseMoved()
        showModifierClick(event)
        guard Settings.shared.showClicks, !isDrawing else { return }
        let p = NSEvent.mouseLocation
        if let o = overlay(at: p) {
            o.overlayView.cursor.ripple(at: NSPoint(x: p.x - o.frame.minX, y: p.y - o.frame.minY),
                                        rightClick: event.type == .rightMouseDown)
        }
    }

    func mouseUp() {
        mousePressed = false
        mouseMoved()
    }

    func toggleSpotlight() { spotlightOn.toggle() }

    // MARK: Loupe

    func toggleMagnifier() {
        if magnifier.isActive {
            magnifier.stop()
            hideLens()
        } else {
            guard CGPreflightScreenCaptureAccess() else {
                if !CGRequestScreenCaptureAccess() { showScreenRecordingAlert() }
                return
            }
            magnifier.start()
        }
        mouseMoved()
        notifyState()
    }

    private func showLens(_ image: CGImage, on screen: NSScreen) {
        let p = NSEvent.mouseLocation
        for o in overlays {
            if o.frame == screen.frame {
                o.overlayView.cursor.showLens(image, at: NSPoint(x: p.x - o.frame.minX, y: p.y - o.frame.minY))
            } else {
                o.overlayView.cursor.hideLens()
            }
        }
    }

    private func hideLens() {
        overlays.forEach { $0.overlayView.cursor.hideLens() }
    }

    // MARK: Minuteur

    private func updateTimer() {
        // Avec le dock, le minuteur vit dans sa goutte du haut : pas de seconde pastille à l'écran.
        let display = Settings.shared.dockEnabled ? nil : timer.display()
        for (i, o) in overlays.enumerated() {
            if i == 0, let display {
                o.overlayView.timer.show(display.text, color: display.color)
            } else {
                o.overlayView.timer.hide()
            }
        }
        notifyState()
    }

    // MARK: Défilement

    /// Appelé pour chaque événement de défilement (molette ou trackpad).
    /// - reachedContent: l'événement est arrivé à l'app en dessous (donc la page a vraiment défilé).
    func scrolled(_ event: NSEvent, reachedContent: Bool) {
        if isDrawing && board != .none { return } // tableau : rien à faire défiler
        if reachedContent, Settings.shared.followScroll, let cg = event.cgEvent,
           let canvas = overlay(at: NSEvent.mouseLocation)?.overlayView.canvas {
            // Déplacement en points, même pour une souris à molette.
            let dy = cg.getDoubleValueField(.scrollWheelEventPointDeltaAxis1)
            let dx = cg.getDoubleValueField(.scrollWheelEventPointDeltaAxis2)
            canvas.scroll(dx: CGFloat(dx), dy: CGFloat(-dy))
        }
        guard isDrawing else { return }

        // En mode dessin, on laisse passer le défilement vers la page en dessous,
        // puis on reprend la main dès qu'il s'arrête.
        if !reachedContent { canvases.forEach { $0.commitText() } }
        overlays.forEach { $0.ignoresMouseEvents = true }
        scrollRestore?.cancel()
        let restore = DispatchWorkItem { [weak self] in
            guard let self, self.isDrawing else { return }
            self.overlays.forEach {
                $0.ignoresMouseEvents = false
                $0.invalidateCursorRects(for: $0.overlayView.canvas)
            }
        }
        scrollRestore = restore
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: restore)
    }

    // MARK: Touches

    func showKey(_ stroke: KeyStroke) {
        let settings = Settings.shared
        guard settings.showKeys, !isEditingText else { return }
        // Rien n'est affiché pendant qu'on écrit dans un post-it ou la liste de tâches.
        if NSApp.windows.contains(where: { $0.isKeyWindow && $0 is FloatingPanel }) { return }
        if settings.shortcutsOnly && !stroke.hasModifiers { return }
        if let app = NSWorkspace.shared.frontmostApplication?.bundleIdentifier,
           settings.excludedApps.contains(app) { return }
        let target = overlay(at: NSEvent.mouseLocation)
        for o in overlays where o !== target && !o.overlayView.hud.isEmpty {
            o.overlayView.hud.clear()
        }
        target?.overlayView.hud.add(stroke)
    }

    /// « ⌘ + clic », « ⇧ + clic droit »… dans les bulles.
    private func showModifierClick(_ event: NSEvent) {
        guard Settings.shared.showModifierClicks, !isDrawing else { return }
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        var mods = ""
        if flags.contains(.control) { mods += "⌃" }
        if flags.contains(.option) { mods += "⌥" }
        if flags.contains(.shift) { mods += "⇧" }
        if flags.contains(.command) { mods += "⌘" }
        guard !mods.isEmpty else { return }
        let click = event.type == .rightMouseDown ? "clic droit" : (event.clickCount == 2 ? "double-clic" : "clic")
        showKey(KeyStroke(display: "\(mods) + \(click)", isText: false, hasModifiers: true))
    }

    func settingsChanged() {
        if !Settings.shared.showKeys { overlays.forEach { $0.overlayView.hud.clear() } }
        overlays.forEach { $0.overlayView.hud.needsLayout = true }
        updateTimer()
        mouseMoved()
    }

    // MARK: Mode dessin

    func toggleDrawing() { isDrawing ? stopDrawing() : startDrawing() }

    func startDrawing() {
        guard !isDrawing else { return }
        isDrawing = true
        let front = NSWorkspace.shared.frontmostApplication
        previousApp = front?.processIdentifier == ProcessInfo.processInfo.processIdentifier ? nil : front

        if #available(macOS 14.0, *) { NSApp.activate() } else { NSApp.activate(ignoringOtherApps: true) }
        for o in overlays {
            o.ignoresMouseEvents = false
            o.overlayView.setDrawing(true)
            o.orderFrontRegardless()
        }
        if let target = overlay(at: NSEvent.mouseLocation) {
            target.makeKey()
            target.makeFirstResponder(target.overlayView.canvas)
        }
        escapeID = HotKeyCenter.shared.register(keyCode: 53, modifiers: 0, onPress: { [weak self] in
            self?.stopDrawing()
        })
        mouseMoved()
        notifyState()
    }

    func stopDrawing() {
        guard isDrawing else { return }
        HotKeyCenter.shared.unregister(escapeID)
        escapeID = nil
        canvases.forEach { $0.commitText() }
        scrollRestore?.cancel()
        isDrawing = false
        board = .none
        for o in overlays {
            o.ignoresMouseEvents = true
            o.overlayView.setDrawing(false)
            o.resignKey()
            o.orderFrontRegardless()
        }
        if !Settings.shared.keepDrawings { clearDrawings() }
        NSCursor.arrow.set()
        previousApp?.activate()
        previousApp = nil
        mouseMoved()
        notifyState()
    }

    /// Aucun tableau → blanc → noir → aucun.
    func cycleBoard() {
        switch board {
        case .none: board = .white
        case .white: board = .black
        case .black: board = .none
        }
    }

    func didAddStroke(on canvas: CanvasView) { history.append(canvas) }

    func undo() {
        while let canvas = history.popLast() {
            if !canvas.annotations.isEmpty { canvas.undo(); return }
        }
    }

    func clearDrawings() {
        overlays.forEach { $0.overlayView.canvas.clear() }
        history.removeAll()
    }

    /// Raccourcis disponibles pendant le mode dessin. Retourne true si la touche a été utilisée.
    func handleDrawingKey(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let chars = (event.charactersIgnoringModifiers ?? "").lowercased()

        if event.keyCode == 53 { stopDrawing(); return true }                        // Échap
        if flags.contains(.command) && chars == "z" { undo(); return true }          // ⌘Z
        if flags.contains(.command) && chars == "s" {                                // ⌘S / ⌘⇧S
            flags.contains(.shift) ? captureSelection() : captureScreen()
            return true
        }
        if event.keyCode == 51 || event.keyCode == 117 { clearDrawings(); return true } // ⌫ ⌦
        if flags.contains(.command) { return false }
        switch chars {
        case "w": board = board == .white ? .none : .white; return true
        case "k": board = board == .black ? .none : .black; return true
        default: return handleToolKey(event)
        }
    }

    /// Touches d'outils, de couleurs et de remplissage (mode dessin et captures épinglées).
    func handleToolKey(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if flags.contains(.command) || flags.contains(.control) { return false }
        let chars = (event.charactersIgnoringModifiers ?? "").lowercased()
        // 1 à 5 : couleurs (codes physiques, marche aussi en AZERTY)
        if let i = [18, 19, 20, 21, 23].firstIndex(of: Int(event.keyCode)) { colorIndex = i; return true }
        if chars == "v" { fillShapes.toggle(); return true }
        if let t = Tool.allCases.first(where: { $0.key == chars }) { tool = t; return true }
        return false
    }

    private func refreshToolbars() {
        overlays.forEach { $0.overlayView.toolbar.refresh() }
        NotificationCenter.default.post(name: .drawingToolChanged, object: nil)
    }
}
