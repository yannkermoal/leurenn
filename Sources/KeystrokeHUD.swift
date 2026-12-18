import AppKit

/// Une bulle noire arrondie qui affiche du texte tapé ou un raccourci.
final class KeyBubble: NSView {
    let isText: Bool
    var text = ""
    var shortcut = ""
    var count = 1
    var closed = false
    var fading = false
    var updated = Date()
    var fadeItem: DispatchWorkItem?

    private let label = NSTextField(labelWithString: "")
    private let glass: GlassView
    private let scale: CGFloat
    private var padH: CGFloat { 26 * scale }
    private var padV: CGFloat { 10 * scale }

    init(isText: Bool, scale: CGFloat) {
        self.isText = isText
        self.scale = scale
        // Capsule de verre fumé : lisible sur n'importe quel fond, même en vidéo.
        glass = GlassView(tint: NSColor.black.withAlphaComponent(0.45),
                          fill: NSColor.black.withAlphaComponent(0.22), capsule: true)
        super.init(frame: .zero)
        glass.frame = bounds
        glass.autoresizingMask = [.width, .height]
        addSubview(glass)
        label.font = roundedFont(30 * scale, weight: .semibold)
        label.textColor = .white
        label.lineBreakMode = .byTruncatingHead
        label.maximumNumberOfLines = 1
        glass.contentView.addSubview(label)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func refresh() {
        if isText {
            label.stringValue = text.trimmingCharacters(in: .whitespaces).isEmpty ? "␣" : text
        } else {
            label.stringValue = count > 1 ? "\(shortcut)  ×\(count)" : shortcut
        }
    }

    func preferredSize(maxWidth: CGFloat) -> NSSize {
        let s = label.cell?.cellSize ?? label.fittingSize
        return NSSize(width: min(ceil(s.width) + padH * 2, maxWidth), height: ceil(s.height) + padV * 2)
    }

    override func layout() {
        super.layout()
        let h = label.cell?.cellSize.height ?? 30
        label.frame = NSRect(x: padH, y: (bounds.height - h) / 2, width: bounds.width - padH * 2, height: h)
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
