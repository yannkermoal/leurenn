import AppKit
import CoreImage
import UniformTypeIdentifiers
import Vision

/// Capture d'une zone, épinglée à l'écran à l'endroit capturé et copiée dans le presse-papiers.
/// On peut la déplacer, l'annoter avec les outils de dessin, la copier, l'enregistrer,
/// la glisser vers une autre app ou en copier le texte.
final class PinnedCapture: NSObject {
    private static var all: [PinnedCapture] = []

    let image: CGImage
    let pointSize: NSSize
    private let window: PinWindow
    private let container: PinView
    let canvas: CanvasView
    private let actionBar: NSWindow
    private let toolbarWindow: NSWindow
    private let toolbar = DrawingToolbar(mode: .capture)
    private let toast = ToastView()
    private var observers: [Any] = []
    private var hideWork: DispatchWorkItem?
    private(set) var isEditing = false

    // MARK: Création

    /// Épingle une image capturée à l'endroit `rect` (coordonnées écran).
    @discardableResult
    static func pin(_ image: CGImage, at rect: CGRect) -> PinnedCapture {
        let pin = PinnedCapture(image: image, frame: rect)
        all.append(pin)
        pin.show()
        return pin
    }

    private init(image: CGImage, frame: CGRect) {
        self.image = image
        pointSize = frame.size
        window = PinWindow(contentRect: frame)
        container = PinView(frame: NSRect(origin: .zero, size: frame.size))
        canvas = CanvasView(frame: NSRect(origin: .zero, size: frame.size))
        actionBar = PinnedCapture.makeChildWindow()
        toolbarWindow = PinnedCapture.makeChildWindow()
        super.init()

        let imageView = NSImageView(frame: container.bounds)
        imageView.image = NSImage(cgImage: image, size: frame.size)
        imageView.imageScaling = .scaleAxesIndependently
        imageView.autoresizingMask = [.width, .height]
        container.addSubview(imageView)

        canvas.standalone = true
        canvas.autoresizingMask = [.width, .height]
        canvas.blurImage = { [weak self] rect in self?.pixelated(rect) }
        canvas.keyHandler = { [weak self] event in self?.handleKey(event) ?? false }
        container.addSubview(canvas)

        toast.isHidden = true
        container.addSubview(toast)

        container.owner = self
        window.contentView = container

        // Barre d'actions (sous la capture, visible au survol).
        let bar = PinActionBar(owner: self)
        actionBar.contentView = bar
        actionBar.setContentSize(bar.fittingSize)

        // Barre d'outils de dessin (au-dessus, pendant l'annotation).
        toolbar.onUndo = { [weak self] in self?.canvas.undo() }
        toolbar.onClear = { [weak self] in self?.canvas.clear() }
        toolbar.onDone = { [weak self] in self?.endEditing() }
        toolbarWindow.contentView = toolbar

        observers.append(NotificationCenter.default.addObserver(forName: .drawingToolChanged, object: nil, queue: .main) {
            [weak self] _ in self?.toolChanged()
        })
    }

    private static func makeChildWindow() -> NSWindow {
        let w = HoverPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        w.backgroundColor = .clear
        w.isOpaque = false
        w.hasShadow = false // le verre a sa propre ombre
        w.level = PinWindow.pinLevel
        w.isReleasedWhenClosed = false
        w.alphaValue = 0
        w.ignoresMouseEvents = true
        return w
    }

    private func show() {
        window.alphaValue = 0
        window.orderFrontRegardless()
        window.addChildWindow(actionBar, ordered: .above)
        window.addChildWindow(toolbarWindow, ordered: .above)
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.18
            window.animator().alphaValue = 1
        }
        // La barre d'actions se montre quelques secondes pour qu'on la découvre.
        setBar(actionBar, visible: true)
        scheduleHide(after: 3)
    }

    // MARK: Survol

    func mouseEntered() {
        hideWork?.cancel()
        if !isEditing { setBar(actionBar, visible: true) }
    }

    func mouseExited() { scheduleHide(after: 0.5) }

    private func scheduleHide(after delay: TimeInterval) {
        hideWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, !self.isEditing else { return }
            let mouse = NSEvent.mouseLocation
            if NSMouseInRect(mouse, self.window.frame, false) || NSMouseInRect(mouse, self.actionBar.frame, false) { return }
            self.setBar(self.actionBar, visible: false)
        }
        hideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func setBar(_ bar: NSWindow, visible: Bool) {
        if visible { position(bar, below: bar === actionBar) }
        bar.ignoresMouseEvents = !visible
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.15
            bar.animator().alphaValue = visible ? 1 : 0
        }
    }

    /// Place une barre sous la capture (ou au-dessus s'il n'y a pas la place), sans sortir de l'écran.
    private func position(_ bar: NSWindow, below: Bool) {
        let size = bar.contentView?.fittingSize ?? bar.frame.size
        let pin = window.frame
        let screen = (window.screen ?? NSScreen.main)?.visibleFrame ?? pin
        let gap: CGFloat = 8
        var y = below ? pin.minY - gap - size.height : pin.maxY + gap
        if below && y < screen.minY { y = pin.maxY + gap }
        if !below && y + size.height > screen.maxY { y = pin.minY - gap - size.height }
        y = min(max(y, screen.minY), screen.maxY - size.height)
        var x = pin.midX - size.width / 2
        x = min(max(x, screen.minX + 4), screen.maxX - size.width - 4)
        bar.setFrame(NSRect(x: x, y: y, width: size.width, height: size.height), display: true)
    }

    // MARK: Annotation

    func beginEditing() {
        guard !isEditing else { return }
        isEditing = true
        hideWork?.cancel()
        setBar(actionBar, visible: false)
        toolbar.refresh()
        setBar(toolbarWindow, visible: true)
        canvas.isActive = true
        window.makeKey()
        window.makeFirstResponder(canvas)
        container.isEditing = true
    }

    /// Termine l'annotation et copie l'image annotée.
    func endEditing() {
        guard isEditing else { return }
        canvas.commitText()
        isEditing = false
        canvas.isActive = false
        container.isEditing = false
        setBar(toolbarWindow, visible: false)
        window.makeFirstResponder(container)
        copyToClipboard()
        setBar(actionBar, visible: true)
        scheduleHide(after: 2)
    }

    func toggleEditing() { isEditing ? endEditing() : beginEditing() }

    private func toolChanged() {
        guard isEditing else { return }
        let manager = OverlayManager.shared
        if manager.tool != .text { canvas.commitText() }
        canvas.setEditingColor(Palette.color(manager.colorIndex))
        window.invalidateCursorRects(for: canvas)
        toolbar.refresh()
        toolbar.layoutSubtreeIfNeeded()
        position(toolbarWindow, below: false)
    }

    private func handleKey(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let chars = (event.charactersIgnoringModifiers ?? "").lowercased()
        if event.keyCode == 53 || event.keyCode == 36 { endEditing(); return true }   // Échap, ↩
        if flags.contains(.command) {
            switch chars {
            case "z": canvas.undo(); return true
            case "c": copyToClipboard(); return true
            case "s": save(); return true
            default: return false
            }
        }
        if event.keyCode == 51 || event.keyCode == 117 { canvas.clear(); return true } // ⌫ ⌦
        return OverlayManager.shared.handleToolKey(event)
    }

    /// Touches quand on n'annote pas.
    func handleIdleKey(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let chars = (event.charactersIgnoringModifiers ?? "").lowercased()
        if event.keyCode == 53 { close(); return true }                                   // Échap
        if event.keyCode == 36 || (chars == "e" && flags.isEmpty) { beginEditing(); return true }
        if chars == "i" && (flags.isEmpty || flags == .command) { askAI(); return true }
        if flags.contains(.command) {
            switch chars {
            case "c": copyToClipboard(); return true
            case "s": save(); return true
            case "w": close(); return true
            default: return false
            }
        }
        return false
    }

    // MARK: Image finale

    /// L'image avec les annotations, en pleine résolution.
    func renderedImage() -> CGImage? {
        canvas.commitText()
        let w = image.width, h = image.height
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        ctx.scaleBy(x: CGFloat(w) / pointSize.width, y: CGFloat(h) / pointSize.height)
        canvas.drawingLayer.render(in: ctx)
        return ctx.makeImage()
    }

    private func pngData() -> Data? {
        guard let cg = renderedImage() else { return nil }
        let rep = NSBitmapImageRep(cgImage: cg)
        rep.size = pointSize // garde la taille Retina (72 ppp × échelle)
        return rep.representation(using: .png, properties: [:])
    }

    /// Zone pixelisée de la capture (outil « flouter »), `rect` en points depuis le bas à gauche.
    private func pixelated(_ rect: CGRect) -> CGImage? {
        let sx = CGFloat(image.width) / pointSize.width
        let sy = CGFloat(image.height) / pointSize.height
        let crop = CGRect(x: rect.minX * sx, y: (pointSize.height - rect.maxY) * sy,
                          width: rect.width * sx, height: rect.height * sy).integral
        guard let piece = image.cropping(to: crop) else { return nil }
        let input = CIImage(cgImage: piece)
        let filter = CIFilter(name: "CIPixellate")!
        filter.setValue(input.clampedToExtent(), forKey: kCIInputImageKey)
        filter.setValue(max(12, min(crop.width, crop.height) / 5), forKey: kCIInputScaleKey)
        filter.setValue(CIVector(x: input.extent.midX, y: input.extent.midY), forKey: kCIInputCenterKey)
        guard let output = filter.outputImage?.cropped(to: input.extent) else { return nil }
        return CIContext().createCGImage(output, from: input.extent)
    }

    // MARK: Actions

    func copyToClipboard() {
        guard let png = pngData() else { return }
        let board = NSPasteboard.general
        board.clearContents()
        board.declareTypes([.png, .tiff], owner: nil)
        board.setData(png, forType: .png)
        if let tiff = NSImage(data: png)?.tiffRepresentation { board.setData(tiff, forType: .tiff) }
        showToast(String(localized: "Copiée"))
    }

    func save() {
        guard let png = pngData() else { return }
        let url = OverlayManager.newCaptureURL()
        do {
            try png.write(to: url)
            NSSound(named: "Tink")?.play()
            showToast(String(localized: "Enregistrée sur le Bureau"))
        } catch {
            showToast(String(localized: "Échec de l'enregistrement"))
        }
    }

    /// Fichier PNG temporaire, pour glisser la capture vers une autre app.
    func temporaryFile() -> URL? {
        guard let png = pngData() else { return nil }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("TouchPresent", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent(OverlayManager.newCaptureURL().lastPathComponent)
        return (try? png.write(to: url)) != nil ? url : nil
    }

    /// Envoie la capture, avec ses annotations, au lanceur : on y tape la question et l'IA répond. La capture
    /// épinglée se ferme (elle passerait devant le lanceur) ; elle reste dans le presse-papiers.
    func askAI() {
        guard LauncherModel.visionReady() else { return }
        let picture = renderedImage() ?? image
        close()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { LauncherController.shared.ask(about: picture) }
    }

    /// Reconnaît le texte de la capture (français et anglais) et le copie.
    func copyText() {
        showToast(String(localized: "Lecture du texte…"), sticky: true)
        let cg = image
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let text = Self.recognizeText(in: cg)
            DispatchQueue.main.async {
                guard let self else { return }
                if text.isEmpty {
                    self.showToast(String(localized: "Aucun texte trouvé"))
                } else {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(text, forType: .string)
                    self.showToast(String(localized: "Texte copié"))
                }
            }
        }
    }

    private static func recognizeText(in image: CGImage) -> String { ImageText.recognize(in: image) }

    /// La première reconnaissance de texte prépare le modèle de macOS (jusqu'à une minute) :
    /// on la fait en arrière-plan au lancement pour que « Copier le texte » soit immédiat.
    static func warmUpTextRecognition() {
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 5) {
            let size = 64
            guard let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return }
            ctx.setFillColor(gray: 1, alpha: 1)
            ctx.fill(CGRect(x: 0, y: 0, width: size, height: size))
            if let image = ctx.makeImage() { _ = recognizeText(in: image) }
        }
    }

    func close() {
        observers.forEach(NotificationCenter.default.removeObserver)
        observers.removeAll()
        hideWork?.cancel()
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.15
            window.animator().alphaValue = 0
        }, completionHandler: { [self] in
            window.childWindows?.forEach { window.removeChildWindow($0); $0.orderOut(nil) }
            window.orderOut(nil)
            PinnedCapture.all.removeAll { $0 === self }
        })
    }

    /// Ferme toutes les captures épinglées.
    static func closeAll() { all.forEach { $0.close() } }

    /// Cache les barres (pendant une nouvelle capture).
    static func setChromeHidden(_ hidden: Bool) {
        for pin in all {
            for bar in [pin.actionBar, pin.toolbarWindow] where hidden { bar.alphaValue = 0; bar.ignoresMouseEvents = true }
            if !hidden && pin.isEditing { pin.setBar(pin.toolbarWindow, visible: true) }
        }
    }

    private func showToast(_ text: String, sticky: Bool = false) {
        toast.show(text, in: container.bounds, sticky: sticky)
    }
}

// MARK: - Fenêtres et vues

final class PinWindow: NSPanel {
    /// Au-dessus du mode dessin et des autres fenêtres, comme dans CleanShot.
    static let pinLevel = NSWindow.Level(rawValue: NSWindow.Level.screenSaver.rawValue + 1)

    init(contentRect: NSRect) {
        super.init(contentRect: contentRect, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        level = Self.pinLevel
        backgroundColor = .clear
        isOpaque = false
        hasShadow = true
        isReleasedWhenClosed = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        hidesOnDeactivate = false
        becomesKeyOnlyIfNeeded = false
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

private final class HoverPanel: NSPanel {
    override var canBecomeKey: Bool { false }
}

/// Contenu de la capture épinglée : glisser pour déplacer, double-clic pour annoter.
private final class PinView: NSView {
    weak var owner: PinnedCapture?
    var isEditing = false { didSet { updateBorder() } }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.cornerRadius = 6
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true
        layer?.borderWidth = 1
        updateBorder()
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                       owner: self, userInfo: nil))
    }

    required init?(coder: NSCoder) { fatalError() }

    private func updateBorder() {
        layer?.borderColor = (isEditing ? brandNSColor : NSColor.white.withAlphaComponent(0.35)).cgColor
        layer?.borderWidth = isEditing ? 2 : 1
    }

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var mouseDownCanMoveWindow: Bool { true }

    override func mouseEntered(with event: NSEvent) { owner?.mouseEntered() }
    override func mouseExited(with event: NSEvent) { owner?.mouseExited() }

    override func mouseDown(with event: NSEvent) {
        window?.makeKey()
        window?.makeFirstResponder(self)
        if event.clickCount == 2 { owner?.beginEditing(); return }
        window?.performDrag(with: event)
    }

    override func keyDown(with event: NSEvent) {
        if owner?.handleIdleKey(event) != true { super.keyDown(with: event) }
    }

    override func rightMouseDown(with event: NSEvent) {
        let menu = NSMenu()
        func item(_ title: String, _ key: String, _ action: @escaping () -> Void) {
            let i = ClosureMenuItem(title: title, keyEquivalent: key, action: action)
            menu.addItem(i)
        }
        item(String(localized: "Annoter"), "e") { [weak owner] in owner?.beginEditing() }
        item(String(localized: "Copier"), "c") { [weak owner] in owner?.copyToClipboard() }
        item(String(localized: "Enregistrer sur le Bureau"), "s") { [weak owner] in owner?.save() }
        item(String(localized: "Copier le texte"), "") { [weak owner] in owner?.copyText() }
        item(String(localized: "Demander à l'IA"), "i") { [weak owner] in owner?.askAI() }
        menu.addItem(.separator())
        item(String(localized: "Fermer"), "w") { [weak owner] in owner?.close() }
        NSMenu.popUpContextMenu(menu, with: event, for: self)
    }
}

private final class ClosureMenuItem: NSMenuItem {
    private let handler: () -> Void
    init(title: String, keyEquivalent: String, action: @escaping () -> Void) {
        handler = action
        super.init(title: title, action: #selector(run), keyEquivalent: keyEquivalent)
        target = self
    }
    required init(coder: NSCoder) { fatalError() }
    @objc private func run() { handler() }
}

/// Barre d'actions en verre : annoter, copier, enregistrer, glisser, texte, fermer.
private final class PinActionBar: NSView {
    private weak var owner: PinnedCapture?

    init(owner: PinnedCapture) {
        self.owner = owner
        super.init(frame: .zero)
        appearance = NSAppearance(named: .darkAqua)
        let glass = GlassView(fill: NSColor.black.withAlphaComponent(0.12), capsule: true)
        glass.translatesAutoresizingMaskIntoConstraints = false
        addSubview(glass)

        let stack = NSStackView()
        stack.orientation = .horizontal
        stack.spacing = 2
        stack.edgeInsets = NSEdgeInsets(top: 5, left: 8, bottom: 5, right: 8)
        stack.translatesAutoresizingMaskIntoConstraints = false
        glass.contentView.addSubview(stack)

        stack.addArrangedSubview(button("pencil.tip.crop.circle", String(localized: "Annoter (double-clic ou E)")) { $0.beginEditing() })
        stack.addArrangedSubview(button("doc.on.doc", String(localized: "Copier (⌘C)")) { $0.copyToClipboard() })
        stack.addArrangedSubview(button("square.and.arrow.down", String(localized: "Enregistrer sur le Bureau (⌘S)")) { $0.save() })
        stack.addArrangedSubview(DragHandle(owner: owner))
        stack.addArrangedSubview(button("text.viewfinder", String(localized: "Copier le texte de l'image")) { $0.copyText() })
        stack.addArrangedSubview(button("sparkles", String(localized: "Demander à l'IA : la capture s'ouvre dans le lanceur (I)")) { $0.askAI() })
        stack.addArrangedSubview(button("xmark", String(localized: "Fermer (Échap)")) { $0.close() })

        NSLayoutConstraint.activate([
            glass.leadingAnchor.constraint(equalTo: leadingAnchor),
            glass.trailingAnchor.constraint(equalTo: trailingAnchor),
            glass.topAnchor.constraint(equalTo: topAnchor),
            glass.bottomAnchor.constraint(equalTo: bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: glass.contentView.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: glass.contentView.trailingAnchor),
            stack.topAnchor.constraint(equalTo: glass.contentView.topAnchor),
            stack.bottomAnchor.constraint(equalTo: glass.contentView.bottomAnchor),
        ])
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                       owner: self, userInfo: nil))
    }

    required init?(coder: NSCoder) { fatalError() }

    override func mouseEntered(with event: NSEvent) { owner?.mouseEntered() }
    override func mouseExited(with event: NSEvent) { owner?.mouseExited() }

    private func button(_ symbol: String, _ tip: String, _ action: @escaping (PinnedCapture) -> Void) -> NSButton {
        let b = ActionButton(symbol: symbol, tip: tip) { [weak self] in
            if let owner = self?.owner { action(owner) }
        }
        return b
    }
}

private final class ActionButton: NSButton {
    private let handler: () -> Void

    init(symbol: String, tip: String, action: @escaping () -> Void) {
        handler = action
        super.init(frame: .zero)
        isBordered = false
        imagePosition = .imageOnly
        image = NSImage(systemSymbolName: symbol, accessibilityDescription: tip)?
            .withSymbolConfiguration(.init(pointSize: 14, weight: .medium))
        contentTintColor = NSColor.white.withAlphaComponent(0.9)
        toolTip = tip
        target = self
        self.action = #selector(run)
        widthAnchor.constraint(equalToConstant: 32).isActive = true
        heightAnchor.constraint(equalToConstant: 30).isActive = true
        // Survol : petite capsule claire, concentrique avec la barre.
        wantsLayer = true
        layer?.cornerRadius = 15
        layer?.cornerCurve = .continuous
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                       owner: self, userInfo: nil))
    }

    override func mouseEntered(with event: NSEvent) {
        layer?.backgroundColor = NSColor.white.withAlphaComponent(0.18).cgColor
    }

    override func mouseExited(with event: NSEvent) {
        layer?.backgroundColor = nil
    }

    required init?(coder: NSCoder) { fatalError() }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    @objc private func run() { handler() }
}

/// Poignée : glisser la capture (avec ses annotations) dans Mail, Slack, le Finder…
private final class DragHandle: NSView, NSDraggingSource {
    private weak var owner: PinnedCapture?
    private let icon = NSImageView()

    init(owner: PinnedCapture) {
        self.owner = owner
        super.init(frame: .zero)
        toolTip = String(localized: "Glisser vers une app ou le Finder")
        icon.image = NSImage(systemSymbolName: "hand.draw", accessibilityDescription: toolTip)?
            .withSymbolConfiguration(.init(pointSize: 14, weight: .medium))
        icon.contentTintColor = NSColor.white.withAlphaComponent(0.9)
        icon.translatesAutoresizingMaskIntoConstraints = false
        addSubview(icon)
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: 32),
            heightAnchor.constraint(equalToConstant: 30),
            icon.centerXAnchor.constraint(equalTo: centerXAnchor),
            icon.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }

    override func mouseDown(with event: NSEvent) {}

    override func mouseDragged(with event: NSEvent) {
        guard let owner, let url = owner.temporaryFile() else { return }
        let item = NSDraggingItem(pasteboardWriter: url as NSURL)
        let preview = NSImage(cgImage: owner.renderedImage() ?? owner.image, size: owner.pointSize)
        let ratio = min(1, 160 / max(owner.pointSize.width, owner.pointSize.height))
        let size = NSSize(width: owner.pointSize.width * ratio, height: owner.pointSize.height * ratio)
        let p = convert(event.locationInWindow, from: nil)
        item.setDraggingFrame(NSRect(x: p.x - size.width / 2, y: p.y - size.height / 2,
                                     width: size.width, height: size.height), contents: preview)
        beginDraggingSession(with: [item], event: event, source: self)
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        .copy
    }
}

/// Petit message (« Copiée ») au centre de la capture.
private final class ToastView: NSView {
    private let label = NSTextField(labelWithString: "")
    private var hideWork: DispatchWorkItem?

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.withAlphaComponent(0.72).cgColor
        layer?.cornerCurve = .continuous
        label.font = .systemFont(ofSize: 13, weight: .semibold)
        label.textColor = .white
        label.alignment = .center
        addSubview(label)
    }

    required init?(coder: NSCoder) { fatalError() }

    func show(_ text: String, in bounds: NSRect, sticky: Bool = false) {
        label.stringValue = text
        label.sizeToFit()
        let size = NSSize(width: label.frame.width + 26, height: label.frame.height + 12)
        frame = NSRect(x: (bounds.width - size.width) / 2, y: (bounds.height - size.height) / 2,
                       width: size.width, height: size.height).integral
        layer?.cornerRadius = size.height / 2
        label.frame = NSRect(x: 13, y: 6, width: label.frame.width, height: label.frame.height)
        alphaValue = 1
        isHidden = false
        superview?.addSubview(self) // au premier plan
        hideWork?.cancel()
        guard !sticky else { return }
        let work = DispatchWorkItem { [weak self] in
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = 0.3
                self?.animator().alphaValue = 0
            }, completionHandler: { self?.isHidden = true })
        }
        hideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2, execute: work)
    }
}
