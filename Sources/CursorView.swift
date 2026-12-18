import AppKit

/// Cercle de couleur autour du curseur + onde à chaque clic.
final class CursorView: NSView {
    private let ring = CAShapeLayer()
    private let radius: CGFloat = 26
    private let lens = CALayer()
    private let lensImage = CALayer()

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        ring.isHidden = true
        ring.lineWidth = 2
        layer?.addSublayer(ring)

        lens.isHidden = true
        lens.shadowColor = NSColor.black.cgColor
        lens.shadowOpacity = 0.45
        lens.shadowRadius = 14
        lens.shadowOffset = CGSize(width: 0, height: -4)
        lensImage.masksToBounds = true
        lensImage.borderWidth = 3
        lensImage.borderColor = NSColor.white.withAlphaComponent(0.9).cgColor
        lensImage.contentsGravity = .resizeAspectFill
        lens.addSublayer(lensImage)
        layer?.addSublayer(lens)
    }

    // MARK: Loupe

    func showLens(_ image: CGImage, at point: NSPoint) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let size = Magnifier.lensSize
        lens.isHidden = false
        lens.bounds = CGRect(x: 0, y: 0, width: size, height: size)
        lens.position = point
        lens.shadowPath = CGPath(ellipseIn: lens.bounds, transform: nil)
        lensImage.frame = lens.bounds
        lensImage.cornerRadius = size / 2
        lensImage.contents = image
        CATransaction.commit()
    }

    func hideLens() {
        lens.isHidden = true
        lensImage.contents = nil
    }

    required init?(coder: NSCoder) { fatalError() }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func update(point: NSPoint?, pressed: Bool) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }

        guard let point else { ring.isHidden = true; return }
        let color = Settings.shared.cursorColor
        let r = pressed ? radius * 0.7 : radius
        ring.isHidden = false
        ring.path = CGPath(ellipseIn: CGRect(x: -r, y: -r, width: r * 2, height: r * 2), transform: nil)
        ring.position = point
        ring.fillColor = color.withAlphaComponent(0.32).cgColor
        ring.strokeColor = color.withAlphaComponent(0.85).cgColor
    }

    func ripple(at point: NSPoint, rightClick: Bool) {
        guard let layer else { return }
        let wave = CAShapeLayer()
        let r: CGFloat = 12
        wave.path = CGPath(ellipseIn: CGRect(x: -r, y: -r, width: r * 2, height: r * 2), transform: nil)
        wave.position = point
        wave.fillColor = nil
        wave.lineWidth = 3
        wave.strokeColor = (rightClick ? NSColor.systemBlue : Settings.shared.cursorColor).cgColor
        layer.addSublayer(wave)

        let scale = CABasicAnimation(keyPath: "transform.scale")
        scale.fromValue = 1
        scale.toValue = 3.6
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 1
        fade.toValue = 0
        let group = CAAnimationGroup()
        group.animations = [scale, fade]
        group.duration = 0.45
        group.timingFunction = CAMediaTimingFunction(name: .easeOut)
        group.fillMode = .forwards
        group.isRemovedOnCompletion = false

        CATransaction.begin()
        CATransaction.setCompletionBlock { wave.removeFromSuperlayer() }
        wave.add(group, forKey: "ripple")
        CATransaction.commit()
    }
}
