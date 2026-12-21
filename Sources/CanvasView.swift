import AppKit

/// Zone de dessin plein écran (une par écran).
final class CanvasView: NSView {
    private(set) var annotations: [Annotation] = []
    private var current: CAShapeLayer?
    private var currentTool: Tool = .pen
    private var points: [CGPoint] = []
    private var start: CGPoint = .zero
    private var end: CGPoint = .zero
    private var moving: Annotation?
    private var lastDrag: CGPoint = .zero
    private var textField: NSTextField?
    private var textFont = roundedFont(30, weight: .bold)

    /// Calque qui contient les dessins : on le décale quand la page défile.
    private let content = CALayer()
    private var scrollOffset = CGPoint.zero

    var isEditingText: Bool { textField != nil }
    /// Plus grand numéro de pastille présent sur cet écran (0 s'il n'y en a pas).
    var highestNumber: Int { annotations.compactMap { $0.kind == .number ? Int($0.layer?.name ?? "") : nil }.max() ?? 0 }

    var isActive = false {
        didSet { window?.invalidateCursorRects(for: self) }
    }

    // MARK: Zone de dessin autonome (capture épinglée)

    /// Vrai pour une capture épinglée : historique, numérotation et effacement automatique propres à elle.
    var standalone = false
    /// Touches clavier, à la place des raccourcis du mode dessin.
    var keyHandler: ((NSEvent) -> Bool)?
    /// Image pixelisée pour l'outil « flouter » (sinon, flou de ce qu'il y a derrière la fenêtre).
    var blurImage: ((CGRect) -> CGImage?)?
    /// Appelé quand un élément est ajouté.
    var onChange: (() -> Void)?
    /// Calque des dessins (pour exporter l'image).
    var drawingLayer: CALayer { content }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        content.anchorPoint = .zero
        content.frame = CGRect(origin: .zero, size: frame.size)
        layer?.addSublayer(content)
    }

    required init?(coder: NSCoder) { fatalError() }

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard isActive else { return nil }
        let local = convert(point, from: superview)
        guard bounds.contains(local) else { return nil }
        if let field = textField, field.frame.contains(local) { return field.hitTest(local) }
        return self // les zones floutées ne bloquent pas le dessin
    }

    override func resetCursorRects() {
        guard isActive else { return }
        let cursor: NSCursor
        switch OverlayManager.shared.tool {
        case .move: cursor = .openHand
        case .text: cursor = .iBeam
        case .eraser: cursor = Self.eraserCursor
        default: cursor = .crosshair
        }
        addCursorRect(bounds, cursor: cursor)
    }

    private static let eraserCursor: NSCursor = {
        let image = NSImage(size: NSSize(width: 22, height: 22), flipped: false) { rect in
            let circle = NSBezierPath(ovalIn: rect.insetBy(dx: 2, dy: 2))
            NSColor.white.withAlphaComponent(0.35).setFill()
            circle.fill()
            NSColor.black.withAlphaComponent(0.6).setStroke()
            circle.lineWidth = 1.5
            circle.stroke()
            return true
        }
        return NSCursor(image: image, hotSpot: NSPoint(x: 11, y: 11))
    }()

    // MARK: Souris

    override func mouseDown(with event: NSEvent) {
        guard isActive else { return }
        let manager = OverlayManager.shared
        let viewPoint = convert(event.locationInWindow, from: nil)
        start = toContent(viewPoint)
        end = start
        points = [start]
        currentTool = manager.tool

        // Un clic ailleurs valide le texte en cours.
        commitText()

        switch currentTool {
        case .text:
            beginText(at: viewPoint)
            return
        case .number:
            placeNumber(at: start)
            return
        case .eraser:
            erase(at: start)
            return
        case .move:
            moving = annotations.last { $0.contains(start) }
            lastDrag = start
            if moving != nil { NSCursor.closedHand.set() }
            return
        default:
            break
        }

        let color = Palette.color(manager.colorIndex)
        let shape = CAShapeLayer()
        shape.lineCap = .round
        shape.lineJoin = .round
        shape.lineWidth = currentTool.baseWidth * manager.widthScale
        shape.strokeColor = color.cgColor
        shape.fillColor = nil

        switch currentTool {
        case .blur:
            shape.strokeColor = NSColor.white.withAlphaComponent(0.9).cgColor
            shape.fillColor = NSColor.white.withAlphaComponent(0.12).cgColor
            shape.lineWidth = 1.5
            shape.lineDashPattern = [6, 4]
        case .marker:
            shape.opacity = 0.4
        case .laser:
            shape.shadowColor = color.cgColor
            shape.shadowOpacity = 1
            shape.shadowRadius = 10
            shape.shadowOffset = .zero
        default:
            if manager.fillShapes && currentTool.isFillable {
                shape.fillColor = color.withAlphaComponent(0.3).cgColor
            }
            shape.shadowColor = NSColor.black.cgColor
            shape.shadowOpacity = 0.3
            shape.shadowRadius = 2
            shape.shadowOffset = .zero
        }
        content.addSublayer(shape)
        current = shape
        updateShape(to: start, shift: event.modifierFlags.contains(.shift))
    }

    override func mouseDragged(with event: NSEvent) {
        let p = toContent(convert(event.locationInWindow, from: nil))
        if isActive && currentTool == .eraser {
            erase(at: p)
            return
        }
        if let moving {
            moving.move(by: CGPoint(x: p.x - lastDrag.x, y: p.y - lastDrag.y), scrollOffset: scrollOffset)
            lastDrag = p
            return
        }
        guard current != nil else { return }
        points.append(p)
        updateShape(to: p, shift: event.modifierFlags.contains(.shift))
    }

    override func mouseUp(with event: NSEvent) {
        if moving != nil {
            moving = nil
            window?.invalidateCursorRects(for: self)
            return
        }
        guard let shape = current else { return }
        current = nil
        switch currentTool {
        case .laser:
            fadeLaser(shape)
        case .blur:
            shape.removeFromSuperlayer()
            let rect = CGRect(x: min(start.x, end.x), y: min(start.y, end.y),
                              width: abs(end.x - start.x), height: abs(end.y - start.y))
            if rect.width > 8, rect.height > 8 { addBlur(rect) }
        default:
            add(Annotation(layer: shape, kind: .shape))
        }
    }

    override func keyDown(with event: NSEvent) {
        if let keyHandler {
            if !keyHandler(event) { super.keyDown(with: event) }
            return
        }
        if !OverlayManager.shared.handleDrawingKey(event) { super.keyDown(with: event) }
    }

    // MARK: Édition

    private func add(_ annotation: Annotation) {
        annotations.append(annotation)
        if standalone {
            onChange?()
            return
        }
        OverlayManager.shared.didAddStroke(on: self)
        if Settings.shared.autoFade { scheduleFade(annotation) }
    }

    private func remove(_ annotation: Annotation) {
        annotation.remove()
        annotations.removeAll { $0 === annotation }
    }

    func undo() {
        annotations.popLast()?.remove()
    }

    func clear() {
        cancelText()
        annotations.forEach { $0.remove() }
        annotations.removeAll()
        scrollOffset = .zero
        applyOffset()
    }

    private func erase(at point: CGPoint) {
        if let hit = annotations.last(where: { $0.contains(point) }) { remove(hit) }
    }

    private func scheduleFade(_ annotation: Annotation) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self, weak annotation] in
            guard let self, let annotation, self.annotations.contains(where: { $0 === annotation }) else { return }
            annotation.fadeOut { [weak self] in self?.remove(annotation) }
        }
    }

    /// Le pointeur laser s'efface tout seul.
    private func fadeLaser(_ shape: CAShapeLayer) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) {
            CATransaction.begin()
            CATransaction.setAnimationDuration(0.5)
            CATransaction.setCompletionBlock { shape.removeFromSuperlayer() }
            shape.opacity = 0
            CATransaction.commit()
        }
    }

    // MARK: Zone floutée

    private func addBlur(_ rect: CGRect) {
        if let blurImage {
            guard let image = blurImage(rect) else { return }
            let layer = CALayer()
            layer.contents = image
            layer.contentsGravity = .resize
            layer.frame = rect
            layer.cornerRadius = 4
            layer.masksToBounds = true
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            content.insertSublayer(layer, at: 0) // sous les autres dessins
            CATransaction.commit()
            add(Annotation(layer: layer, kind: .image))
            return
        }
        let blur = NSVisualEffectView()
        blur.material = .fullScreenUI
        blur.blendingMode = .behindWindow
        blur.state = .active
        blur.appearance = NSAppearance(named: .darkAqua)
        blur.wantsLayer = true
        blur.layer?.cornerRadius = 10
        blur.layer?.masksToBounds = true
        addSubview(blur, positioned: .below, relativeTo: nil)
        let annotation = Annotation(blurView: blur, frame: rect)
        annotation.apply(scrollOffset: scrollOffset)
        add(annotation)
    }

    // MARK: Défilement

    /// Décale les dessins pour qu'ils suivent le contenu qui défile dessous.
    func scroll(dx: CGFloat, dy: CGFloat) {
        guard !annotations.isEmpty else { return }
        scrollOffset.x += dx
        scrollOffset.y += dy
        applyOffset()
    }

    private func applyOffset() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        content.setAffineTransform(CGAffineTransform(translationX: scrollOffset.x, y: scrollOffset.y))
        CATransaction.commit()
        for a in annotations where a.view != nil { a.apply(scrollOffset: scrollOffset) }
    }

    private func toContent(_ p: CGPoint) -> CGPoint {
        CGPoint(x: p.x - scrollOffset.x, y: p.y - scrollOffset.y)
    }

    // MARK: Pastilles numérotées

    private func placeNumber(at point: CGPoint) {
        let manager = OverlayManager.shared
        let color = Palette.color(manager.colorIndex)
        let r: CGFloat = 20
        let number = standalone ? highestNumber + 1 : manager.nextNumber
        let badge = CAShapeLayer()
        badge.name = "\(number)"
        badge.path = CGPath(ellipseIn: CGRect(x: -r, y: -r, width: r * 2, height: r * 2), transform: nil)
        badge.position = point
        badge.fillColor = color.cgColor
        badge.strokeColor = NSColor.white.cgColor
        badge.lineWidth = 2.5
        badge.shadowColor = NSColor.black.cgColor
        badge.shadowOpacity = 0.35
        badge.shadowRadius = 3
        badge.shadowOffset = .zero

        // Chiffre foncé sur les couleurs claires (jaune, blanc), blanc sinon.
        let light = [1, 4].contains(manager.colorIndex)
        let text = NSAttributedString(string: "\(number)", attributes: [
            .font: roundedFont(22, weight: .heavy),
            .foregroundColor: light ? NSColor.black : NSColor.white,
        ])
        let size = text.size()
        let label = CATextLayer()
        label.string = text
        label.alignmentMode = .center
        label.contentsScale = window?.backingScaleFactor ?? 2
        label.frame = CGRect(x: -size.width / 2 - 2, y: -size.height / 2, width: size.width + 4, height: size.height)
        badge.addSublayer(label)

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        content.addSublayer(badge)
        CATransaction.commit()
        add(Annotation(layer: badge, kind: .number))
    }

    // MARK: Formes

    private func updateShape(to point: CGPoint, shift: Bool) {
        guard let shape = current else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        shape.path = path(to: point, shift: shift, width: shape.lineWidth)
        CATransaction.commit()
    }

    private func path(to rawEnd: CGPoint, shift: Bool, width: CGFloat) -> CGPath {
        let path = CGMutablePath()
        var end = rawEnd
        // ⇧ : forme régulière (carré, cercle…)
        if shift, currentTool.isFillable || currentTool == .blur {
            let dx = end.x - start.x, dy = end.y - start.y
            let d = max(abs(dx), abs(dy))
            end = CGPoint(x: start.x + (dx < 0 ? -d : d), y: start.y + (dy < 0 ? -d : d))
        }
        // ⇧ : trait aligné (horizontal, vertical ou 45°)
        if shift, currentTool.isStraight {
            let length = hypot(end.x - start.x, end.y - start.y)
            let step = CGFloat.pi / 4
            let angle = (atan2(end.y - start.y, end.x - start.x) / step).rounded() * step
            end = CGPoint(x: start.x + length * cos(angle), y: start.y + length * sin(angle))
        }
        self.end = end
        let rect = CGRect(x: min(start.x, end.x), y: min(start.y, end.y),
                          width: abs(end.x - start.x), height: abs(end.y - start.y))

        switch currentTool {
        case .pen, .marker, .laser:
            path.move(to: points[0])
            if points.count < 3 {
                points.forEach { path.addLine(to: $0) }
            } else {
                for i in 1..<(points.count - 1) {
                    let mid = CGPoint(x: (points[i].x + points[i + 1].x) / 2,
                                      y: (points[i].y + points[i + 1].y) / 2)
                    path.addQuadCurve(to: mid, control: points[i])
                }
                path.addLine(to: points[points.count - 1])
            }
        case .line:
            path.move(to: start)
            path.addLine(to: end)
        case .arrow, .doubleArrow:
            path.move(to: start)
            path.addLine(to: end)
            addArrowHead(to: path, from: start, to: end, width: width)
            if currentTool == .doubleArrow { addArrowHead(to: path, from: end, to: start, width: width) }
        case .rectangle, .blur:
            path.addRoundedRect(in: rect, cornerWidth: min(6, rect.width / 2), cornerHeight: min(6, rect.height / 2))
        case .ellipse:
            path.addEllipse(in: rect)
        case .triangle:
            path.move(to: CGPoint(x: rect.minX, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.midX, y: rect.maxY))
            path.closeSubpath()
        case .star:
            for i in 0..<10 {
                let angle = CGFloat.pi / 2 + CGFloat(i) * .pi / 5
                let ratio: CGFloat = i % 2 == 0 ? 1 : 0.42
                let p = CGPoint(x: rect.midX + cos(angle) * rect.width / 2 * ratio,
                                y: rect.midY + sin(angle) * rect.height / 2 * ratio)
                i == 0 ? path.move(to: p) : path.addLine(to: p)
            }
            path.closeSubpath()
        case .bubble:
            addBubble(to: path, in: rect)
        case .text, .number, .eraser, .move:
            break
        }
        return path
    }

    private func addArrowHead(to path: CGMutablePath, from a: CGPoint, to b: CGPoint, width: CGFloat) {
        let length = hypot(b.x - a.x, b.y - a.y)
        guard length > 4 else { return }
        let angle = atan2(b.y - a.y, b.x - a.x)
        let head = min(max(18, width * 4), length * 0.45)
        let spread = CGFloat.pi / 7
        for side in [-1.0, 1.0] {
            path.move(to: b)
            path.addLine(to: CGPoint(x: b.x - head * cos(angle + spread * side),
                                     y: b.y - head * sin(angle + spread * side)))
        }
    }

    /// Bulle de BD : rectangle arrondi avec une pointe en bas à gauche.
    private func addBubble(to path: CGMutablePath, in rect: CGRect) {
        guard rect.width > 4, rect.height > 4 else { return }
        let tail = min(rect.height * 0.25, 30)
        let x0 = rect.minX, x1 = rect.maxX, bottom = rect.minY + tail, top = rect.maxY
        let w = rect.width
        let r = min(14, w * 0.12, (top - bottom) / 2)
        path.move(to: CGPoint(x: x0 + w * 0.35, y: bottom))
        path.addArc(tangent1End: CGPoint(x: x1, y: bottom), tangent2End: CGPoint(x: x1, y: top), radius: r)
        path.addArc(tangent1End: CGPoint(x: x1, y: top), tangent2End: CGPoint(x: x0, y: top), radius: r)
        path.addArc(tangent1End: CGPoint(x: x0, y: top), tangent2End: CGPoint(x: x0, y: bottom), radius: r)
        path.addArc(tangent1End: CGPoint(x: x0, y: bottom), tangent2End: CGPoint(x: x1, y: bottom), radius: r)
        path.addLine(to: CGPoint(x: x0 + w * 0.15, y: bottom))
        path.addLine(to: CGPoint(x: x0 + w * 0.08, y: rect.minY))
        path.closeSubpath()
    }

    // MARK: Texte

    private func beginText(at point: CGPoint) {
        let manager = OverlayManager.shared
        let color = Palette.color(manager.colorIndex)
        textFont = roundedFont(Tool.textSizes[manager.widthIndex], weight: .bold)
        let field = NSTextField(string: "")
        field.font = textFont
        field.textColor = color
        field.isBordered = false
        field.drawsBackground = true
        field.backgroundColor = NSColor.black.withAlphaComponent(0.35)
        field.focusRingType = .none
        field.placeholderAttributedString = NSAttributedString(string: String(localized: "Tapez votre texte…"), attributes: [
            .font: textFont, .foregroundColor: NSColor.white.withAlphaComponent(0.45),
        ])
        field.cell?.wraps = false
        field.cell?.isScrollable = true
        field.delegate = self
        field.wantsLayer = true
        field.layer?.cornerRadius = 6
        addSubview(field)
        field.sizeToFit()
        field.frame = NSRect(x: point.x - 4, y: point.y - field.frame.height / 2,
                             width: max(field.frame.width + 12, 120), height: field.frame.height)
        textField = field
        window?.makeFirstResponder(field)
        (field.currentEditor() as? NSTextView)?.insertionPointColor = color
    }

    /// Change la couleur du texte en cours de frappe.
    func setEditingColor(_ color: NSColor) {
        guard let field = textField else { return }
        field.textColor = color
        (field.currentEditor() as? NSTextView)?.insertionPointColor = color
    }

    /// Transforme le texte tapé en annotation (qu'on peut annuler, effacer, déplacer).
    func commitText() {
        guard let field = textField else { return }
        textField = nil
        field.delegate = nil
        let text = field.stringValue
        let color = field.textColor ?? .systemRed
        let frame = field.frame
        window?.makeFirstResponder(self)
        field.removeFromSuperview()

        guard !text.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        let attributed = NSAttributedString(string: text, attributes: [.font: textFont, .foregroundColor: color])
        let size = attributed.size()
        let textLayer = CATextLayer()
        textLayer.string = attributed
        textLayer.contentsScale = window?.backingScaleFactor ?? 2
        textLayer.frame = CGRect(x: frame.minX + 2 - scrollOffset.x, y: frame.midY - size.height / 2 - scrollOffset.y,
                                 width: ceil(size.width) + 4, height: ceil(size.height))
        textLayer.shadowColor = NSColor.black.cgColor
        textLayer.shadowOpacity = 0.6
        textLayer.shadowRadius = 3
        textLayer.shadowOffset = .zero
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        content.addSublayer(textLayer)
        CATransaction.commit()
        add(Annotation(layer: textLayer, kind: .text))
    }

    private func cancelText() {
        guard let field = textField else { return }
        textField = nil
        field.delegate = nil
        window?.makeFirstResponder(self)
        field.removeFromSuperview()
    }
}

extension CanvasView: NSTextFieldDelegate {
    func controlTextDidChange(_ obj: Notification) {
        guard let field = textField else { return }
        let width = NSAttributedString(string: field.stringValue, attributes: [.font: textFont]).size().width
        field.frame.size.width = max(ceil(width) + 16, 120)
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        // ↩ ou Échap : valider le texte (on reste en mode dessin)
        if selector == #selector(NSResponder.insertNewline(_:)) || selector == #selector(NSResponder.cancelOperation(_:)) {
            commitText()
            return true
        }
        return false
    }

    func controlTextDidEndEditing(_ obj: Notification) {
        commitText()
    }
}
