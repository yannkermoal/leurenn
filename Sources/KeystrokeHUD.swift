import AppKit

/// Des touches de clavier noires, écriture blanche : un raccourci s'affiche touche par touche
/// (⌘ ⇧ 4), le texte tapé dans une touche large, comme la barre d'espace.
final class KeyBubble: NSView {
    let isText: Bool
    var text = ""
    var shortcut = ""
    var count = 1
    var closed = false
    var fading = false
    var updated = Date()
    var fadeItem: DispatchWorkItem?

    private let scale: CGFloat
    private var labels: [String] = []
    private var maxWidth: CGFloat = .greatestFiniteMagnitude

    private var capHeight: CGFloat { 56 * scale }
    private var capPad: CGFloat { 17 * scale }
    private var gap: CGFloat { 8 * scale }
    /// Épaisseur de la touche sous son plateau (relief).
    private var depth: CGFloat { 4 * scale }
    /// Marge pour l'ombre portée.
    private var margin: CGFloat { 12 * scale }
    private var font: NSFont { roundedFont(26 * scale, weight: .semibold) }
    private var countFont: NSFont { roundedFont(22 * scale, weight: .bold) }

    init(isText: Bool, scale: CGFloat) {
        self.isText = isText
        self.scale = scale
        super.init(frame: .zero)
        wantsLayer = true
    }

    required init?(coder: NSCoder) { fatalError() }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func refresh() {
        if isText {
            labels = [text.trimmingCharacters(in: .whitespaces).isEmpty ? "espace" : text]
        } else {
            labels = Self.keys(of: shortcut)
        }
        needsDisplay = true
    }

    /// « ⌃⌥⇧⌘K » → [« ⌃ », « ⌥ », « ⇧ », « ⌘ », « K »] ; « ␣ » se lit « espace ».
    static func keys(of shortcut: String) -> [String] {
        var keys: [String] = []
        var rest = Substring(shortcut)
        while let c = rest.first, "⌃⌥⇧⌘".contains(c) { keys.append(String(c)); rest = rest.dropFirst() }
        if !rest.isEmpty { keys.append(rest == "␣" ? "espace" : String(rest)) }
        return keys
    }

    private var countText: String? { !isText && count > 1 ? "×\(count)" : nil }

    private func width(of label: String) -> CGFloat {
        let w = ceil((label as NSString).size(withAttributes: [.font: font]).width)
        return max(capHeight, w + capPad * 2)
    }

    /// Le texte tapé, raccourci par le début s'il dépasse la place disponible.
    private func fitted(_ label: String, in available: CGFloat) -> String {
        guard isText, width(of: label) > available else { return label }
        var s = label
        while s.count > 1, width(of: "…" + s) > available { s.removeFirst() }
        return "…" + s
    }

    func preferredSize(maxWidth: CGFloat) -> NSSize {
        self.maxWidth = maxWidth
        let available = maxWidth - margin * 2
        var w = labels.map { width(of: fitted($0, in: available)) }.reduce(0, +) + gap * CGFloat(max(0, labels.count - 1))
        if let countText {
            w += gap + ceil((countText as NSString).size(withAttributes: [.font: countFont]).width) + 18 * scale
        }
        return NSSize(width: min(w + margin * 2, maxWidth), height: capHeight + depth + margin * 2)
    }

    override func draw(_ dirtyRect: NSRect) {
        let available = bounds.width - margin * 2
        var x = margin
        let baseY = margin
        for raw in labels {
            let label = fitted(raw, in: available)
            let w = min(width(of: label), available)
            drawKey(label, in: NSRect(x: x, y: baseY, width: w, height: capHeight + depth))
            x += w + gap
        }
        if let countText {
            // Compteur dans une petite pastille noire : lisible sur fond clair comme sur fond sombre.
            let attrs: [NSAttributedString.Key: Any] = [.font: countFont, .foregroundColor: NSColor.white]
            let size = (countText as NSString).size(withAttributes: attrs)
            let pill = NSRect(x: x, y: baseY + depth + (capHeight - size.height - 10 * scale) / 2,
                              width: size.width + 18 * scale, height: size.height + 10 * scale)
            let path = NSBezierPath(roundedRect: pill, xRadius: pill.height / 2, yRadius: pill.height / 2)
            NSGraphicsContext.saveGraphicsState()
            let shadow = NSShadow()
            shadow.shadowColor = NSColor.black.withAlphaComponent(0.4)
            shadow.shadowBlurRadius = 6 * scale
            shadow.set()
            NSColor(white: 0.08, alpha: 1).setFill()
            path.fill()
            NSGraphicsContext.restoreGraphicsState()
            (countText as NSString).draw(at: NSPoint(x: pill.minX + 9 * scale, y: pill.minY + 5 * scale), withAttributes: attrs)
        }
    }

    /// Une touche : socle noir (le relief), plateau dégradé, liseré clair en haut, écriture blanche.
    private func drawKey(_ label: String, in rect: NSRect) {
        let radius = 12 * scale
        let base = NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)
        let top = NSRect(x: rect.minX, y: rect.minY + depth, width: rect.width, height: rect.height - depth)
        let face = NSBezierPath(roundedRect: top, xRadius: radius, yRadius: radius)

        // Ombre portée sous la touche entière.
        NSGraphicsContext.saveGraphicsState()
        let shadow = NSShadow()
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.5)
        shadow.shadowBlurRadius = 10 * scale
        shadow.shadowOffset = NSSize(width: 0, height: -3 * scale)
        shadow.set()
        NSColor(white: 0.02, alpha: 1).setFill()
        base.fill()
        NSGraphicsContext.restoreGraphicsState()

        // Plateau : noir mat, un peu plus clair en haut.
        NSGradient(starting: NSColor(white: 0.17, alpha: 1), ending: NSColor(white: 0.07, alpha: 1))?.draw(in: face, angle: -90)
        // Liseré du plateau : clair en haut, éteint en bas.
        let inset = NSBezierPath(roundedRect: top.insetBy(dx: 0.75, dy: 0.75), xRadius: radius - 0.75, yRadius: radius - 0.75)
        inset.lineWidth = 1.5
        NSGraphicsContext.saveGraphicsState()
        inset.addClip()
        NSGradient(starting: NSColor.white.withAlphaComponent(0.22), ending: NSColor.white.withAlphaComponent(0.0))?
            .draw(in: NSRect(x: top.minX, y: top.maxY - 6 * scale, width: top.width, height: 6 * scale), angle: -90)
        NSGraphicsContext.restoreGraphicsState()
        NSColor.black.withAlphaComponent(0.9).setStroke()
        base.lineWidth = 1
        base.stroke()

        // Écriture blanche, centrée sur le plateau.
        let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor.white]
        let size = (label as NSString).size(withAttributes: attrs)
        (label as NSString).draw(at: NSPoint(x: top.midX - size.width / 2, y: top.midY - size.height / 2 + 1 * scale),
                                 withAttributes: attrs)
    }
}

/// Affiche les touches en bas (ou en haut) de l'écran.
final class KeystrokeHUD: NSView {
    var topInset: CGFloat = 0
    var bottomInset: CGFloat = 0
    private var bubbles: [KeyBubble] = []
    private let maxBubbles = 3

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    var isEmpty: Bool { bubbles.isEmpty }

    func add(_ stroke: KeyStroke) {
        let now = Date()
        let last = bubbles.last.flatMap { $0.fading ? nil : $0 }

        if stroke.isText, let last, last.isText, !last.closed, now.timeIntervalSince(last.updated) < 2.5 {
            last.text += stroke.display
            if last.text.count > 80 { last.text = String(last.text.suffix(80)) }
            touch(last, stroke: stroke)
        } else if !stroke.isText, let last, !last.isText, last.shortcut == stroke.display,
                  now.timeIntervalSince(last.updated) < 1.5 {
            last.count += 1
            touch(last, stroke: stroke)
        } else {
            let bubble = KeyBubble(isText: stroke.isText, scale: Settings.shared.hudScale)
            if stroke.isText { bubble.text = stroke.display } else { bubble.shortcut = stroke.display }
            bubble.alphaValue = 0
            addSubview(bubble)
            bubbles.append(bubble)
            while bubbles.count > maxBubbles { remove(bubbles[0]) }
            touch(bubble, stroke: stroke)
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.15
                bubble.animator().alphaValue = 1
            }
        }
    }

    func clear() {
        bubbles.forEach { $0.fadeItem?.cancel(); $0.removeFromSuperview() }
        bubbles.removeAll()
    }

    override func layout() {
        super.layout()
        layoutBubbles()
    }

    // MARK: Interne

    private func touch(_ bubble: KeyBubble, stroke: KeyStroke) {
        bubble.updated = Date()
        if stroke.display == "↩" { bubble.closed = true }
        bubble.refresh()
        layoutBubbles()
        scheduleFade(bubble)
    }

    private func scheduleFade(_ bubble: KeyBubble) {
        bubble.fadeItem?.cancel()
        let item = DispatchWorkItem { [weak self, weak bubble] in
            guard let self, let bubble else { return }
            bubble.fading = true
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = 0.35
                bubble.animator().alphaValue = 0
            }, completionHandler: { [weak self, weak bubble] in
                guard let self, let bubble else { return }
                self.remove(bubble)
                self.layoutBubbles()
            })
        }
        bubble.fadeItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + (bubble.isText ? 2.5 : 1.8), execute: item)
    }

    private func remove(_ bubble: KeyBubble) {
        bubble.fadeItem?.cancel()
        bubble.removeFromSuperview()
        bubbles.removeAll { $0 === bubble }
    }

    private func layoutBubbles() {
        let atTop = Settings.shared.hudAtTop
        let gap: CGFloat = 8
        let maxWidth = bounds.width * 0.8
        var y = atTop ? bounds.height - topInset - 70 : bottomInset + 70

        // La bulle la plus récente est la plus proche du bord de l'écran.
        for bubble in bubbles.reversed() {
            let size = bubble.preferredSize(maxWidth: maxWidth)
            let x = ((bounds.width - size.width) / 2).rounded()
            if atTop {
                bubble.frame = NSRect(x: x, y: y - size.height, width: size.width, height: size.height)
                y -= size.height + gap
            } else {
                bubble.frame = NSRect(x: x, y: y, width: size.width, height: size.height)
                y += size.height + gap
            }
        }
    }
}
