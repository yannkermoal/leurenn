import AppKit

/// Sélection d'une zone de l'écran à la souris, façon CleanShot :
/// réticule, écran assombri autour de la zone, dimensions affichées. Échap ou clic droit : annuler.
final class AreaSelector {
    private static var current: AreaSelector?

    private var windows: [SelectorWindow] = []
    private let completion: (CGRect?) -> Void

    /// `completion` reçoit la zone en coordonnées écran (origine en bas à gauche), ou nil si annulé.
    static func select(completion: @escaping (CGRect?) -> Void) {
        guard current == nil else { return }
        let selector = AreaSelector(completion: completion)
        current = selector
        selector.show()
    }

    private init(completion: @escaping (CGRect?) -> Void) {
        self.completion = completion
    }

    private func show() {
        if #available(macOS 14.0, *) { NSApp.activate() } else { NSApp.activate(ignoringOtherApps: true) }
        let mouse = NSEvent.mouseLocation
        for screen in NSScreen.screens {
            let window = SelectorWindow(screen: screen) { [weak self] rect in self?.finish(rect) }
            windows.append(window)
            window.orderFrontRegardless()
            if NSMouseInRect(mouse, screen.frame, false) { window.makeKey() }
        }
        NSCursor.crosshair.push()
    }

    private func finish(_ rect: CGRect?) {
        NSCursor.pop()
        windows.forEach { $0.orderOut(nil) }
        windows.removeAll()
        AreaSelector.current = nil
        completion(rect)
    }
}

private final class SelectorWindow: NSWindow {
    init(screen: NSScreen, onFinish: @escaping (CGRect?) -> Void) {
        super.init(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
        level = NSWindow.Level(rawValue: NSWindow.Level.screenSaver.rawValue + 2)
        backgroundColor = .clear
        isOpaque = false
        hasShadow = false
        ignoresMouseEvents = false
        acceptsMouseMovedEvents = true
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        isReleasedWhenClosed = false
        setFrame(screen.frame, display: false)
        let view = SelectorView(frame: NSRect(origin: .zero, size: screen.frame.size))
        view.onFinish = { [weak self] local in
            guard let self else { return }
            onFinish(local.map { self.convertToScreen($0) })
        }
        contentView = view
        makeFirstResponder(view)
    }

    override var canBecomeKey: Bool { true }
}

private final class SelectorView: NSView {
    var onFinish: ((CGRect?) -> Void)?
    private var start: CGPoint?
    private var current: CGPoint?
    private var mouse: CGPoint?

    override init(frame: NSRect) {
        super.init(frame: frame)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .activeAlways, .inVisibleRect, .cursorUpdate],
                                       owner: self, userInfo: nil))
    }

    required init?(coder: NSCoder) { fatalError() }

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func cursorUpdate(with event: NSEvent) { NSCursor.crosshair.set() }

    private var selection: CGRect? {
        guard let start, let current else { return nil }
        return CGRect(x: min(start.x, current.x), y: min(start.y, current.y),
                      width: abs(current.x - start.x), height: abs(current.y - start.y)).integral
    }

    override func mouseMoved(with event: NSEvent) {
        mouse = convert(event.locationInWindow, from: nil)
        window?.makeKey()
        needsDisplay = true
    }

    override func mouseExited(with event: NSEvent) {
        mouse = nil
        needsDisplay = true
    }

    override func mouseDown(with event: NSEvent) {
        start = convert(event.locationInWindow, from: nil)
        current = start
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        var p = convert(event.locationInWindow, from: nil)
        p.x = min(max(p.x, 0), bounds.width)
        p.y = min(max(p.y, 0), bounds.height)
        if event.modifierFlags.contains(.shift), let start { // ⇧ : carré
            let side = max(abs(p.x - start.x), abs(p.y - start.y))
            p = CGPoint(x: start.x + (p.x >= start.x ? side : -side), y: start.y + (p.y >= start.y ? side : -side))
        }
        current = p
        mouse = p
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        guard let rect = selection, rect.width >= 4, rect.height >= 4 else {
            start = nil
            current = nil
            needsDisplay = true
            return
        }
        onFinish?(rect)
    }

    override func rightMouseDown(with event: NSEvent) { onFinish?(nil) }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { onFinish?(nil) } else { super.keyDown(with: event) }
    }

    override func draw(_ dirtyRect: NSRect) {
        // Écran légèrement assombri, sauf la zone choisie.
        let shade = NSBezierPath(rect: bounds)
        if let rect = selection { shade.append(NSBezierPath(rect: rect)); shade.windingRule = .evenOdd }
        NSColor.black.withAlphaComponent(0.28).setFill()
        shade.fill()

        if let rect = selection {
            NSColor.white.setStroke()
            let border = NSBezierPath(rect: rect.insetBy(dx: -0.5, dy: -0.5))
            border.lineWidth = 1
            border.stroke()
            drawLabel("\(Int(rect.width)) × \(Int(rect.height))", near: rect)
        } else if let mouse {
            // Réticule plein écran.
            NSColor.white.withAlphaComponent(0.55).setStroke()
            let cross = NSBezierPath()
            cross.move(to: CGPoint(x: 0, y: mouse.y + 0.5)); cross.line(to: CGPoint(x: bounds.width, y: mouse.y + 0.5))
            cross.move(to: CGPoint(x: mouse.x + 0.5, y: 0)); cross.line(to: CGPoint(x: mouse.x + 0.5, y: bounds.height))
            cross.lineWidth = 1
            cross.setLineDash([4, 4], count: 2, phase: 0)
            cross.stroke()
            drawHint(at: mouse)
        }
    }

    private func drawHint(at point: CGPoint) {
        let text = "Glissez pour capturer · Échap pour annuler"
        drawPill(text, origin: CGPoint(x: point.x + 16, y: point.y - 34))
    }

    private func drawLabel(_ text: String, near rect: CGRect) {
        var origin = CGPoint(x: rect.maxX + 8, y: rect.minY - 30)
        if origin.y < 4 { origin.y = rect.minY + 6 }
        drawPill(text, origin: origin)
    }

    private func drawPill(_ text: String, origin: CGPoint) {
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .semibold),
            .foregroundColor: NSColor.white,
        ]
        let size = (text as NSString).size(withAttributes: attrs)
        var box = CGRect(x: origin.x, y: origin.y, width: size.width + 16, height: size.height + 8)
        box.origin.x = min(max(box.minX, 4), bounds.width - box.width - 4)
        box.origin.y = min(max(box.minY, 4), bounds.height - box.height - 4)
        NSColor.black.withAlphaComponent(0.72).setFill()
        NSBezierPath(roundedRect: box, xRadius: box.height / 2, yRadius: box.height / 2).fill()
        (text as NSString).draw(at: CGPoint(x: box.minX + 8, y: box.minY + 4), withAttributes: attrs)
    }
}
