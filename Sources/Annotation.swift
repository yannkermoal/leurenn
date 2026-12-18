import AppKit

/// Un élément dessiné : trait, forme, texte, pastille ou zone floutée.
final class Annotation {
    enum Kind { case shape, text, number, blur, image }

    let kind: Kind
    /// Calque des traits, formes, textes et pastilles (dans le calque des dessins).
    let layer: CALayer?
    /// Vue de flou (zone floutée).
    let view: NSView?
    /// Position de la zone floutée, dans le repère des dessins.
    private let contentFrame: CGRect
    /// Déplacement appliqué avec l'outil « Déplacer ».
    private(set) var offset = CGPoint.zero

    init(layer: CALayer, kind: Kind) {
        self.kind = kind
        self.layer = layer
        self.view = nil
        self.contentFrame = .zero
    }

    init(blurView: NSView, frame: CGRect) {
        self.kind = .blur
        self.layer = nil
        self.view = blurView
        self.contentFrame = frame
    }

    /// Vrai si le point (repère des dessins) touche cet élément.
    func contains(_ point: CGPoint) -> Bool {
        let p = CGPoint(x: point.x - offset.x, y: point.y - offset.y)
        switch kind {
        case .shape:
            guard let shape = layer as? CAShapeLayer, let path = shape.path else { return false }
            if shape.fillColor != nil, path.contains(p) { return true }
            let hitArea = path.copy(strokingWithWidth: max(shape.lineWidth, 10) + 12,
                                    lineCap: .round, lineJoin: .round, miterLimit: 10)
            return hitArea.contains(p)
        case .text, .image:
            // Cadre d'origine (sans le déplacement, déjà retiré de p).
            guard let layer else { return false }
            let frame = CGRect(x: layer.position.x - layer.bounds.width * layer.anchorPoint.x,
                               y: layer.position.y - layer.bounds.height * layer.anchorPoint.y,
                               width: layer.bounds.width, height: layer.bounds.height)
            return frame.insetBy(dx: -6, dy: -6).contains(p)
        case .number:
            guard let layer else { return false }
            return hypot(p.x - layer.position.x, p.y - layer.position.y) <= 26
        case .blur:
            return contentFrame.contains(p)
        }
    }

    func move(by delta: CGPoint, scrollOffset: CGPoint) {
        offset.x += delta.x
        offset.y += delta.y
        apply(scrollOffset: scrollOffset)
    }

    /// Replace l'élément (déplacement + défilement de la page).
    func apply(scrollOffset: CGPoint) {
        if let layer {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            layer.setAffineTransform(CGAffineTransform(translationX: offset.x, y: offset.y))
            CATransaction.commit()
        }
        view?.frame = contentFrame.offsetBy(dx: offset.x + scrollOffset.x, dy: offset.y + scrollOffset.y)
    }

    func remove() {
        layer?.removeFromSuperlayer()
        view?.removeFromSuperview()
    }

    func fadeOut(completion: @escaping () -> Void) {
        if let layer {
            CATransaction.begin()
            CATransaction.setAnimationDuration(0.6)
            CATransaction.setCompletionBlock(completion)
            layer.opacity = 0
            CATransaction.commit()
        } else if let view {
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = 0.6
                view.animator().alphaValue = 0
            }, completionHandler: completion)
        }
    }
}
