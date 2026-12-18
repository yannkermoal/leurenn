import AppKit

/// Fond uni (tableau blanc ou noir) sous les dessins.
final class BoardView: NSView {
    var mode: OverlayManager.Board = .none {
        didSet {
            isHidden = mode == .none
            layer?.backgroundColor = mode == .black
                ? NSColor(calibratedRed: 0.09, green: 0.10, blue: 0.12, alpha: 1).cgColor
                : NSColor(calibratedWhite: 0.98, alpha: 1).cgColor
        }
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        isHidden = true
    }

    required init?(coder: NSCoder) { fatalError() }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// Projecteur : l'écran s'assombrit sauf un cercle autour du curseur.
final class SpotlightView: NSView {
    private let shade = CAShapeLayer()
    private let ring = CAShapeLayer()

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        isHidden = true
        shade.fillRule = .evenOdd
        shade.fillColor = NSColor.black.withAlphaComponent(0.68).cgColor
        ring.fillColor = nil
        ring.strokeColor = NSColor.white.withAlphaComponent(0.25).cgColor
        ring.lineWidth = 1.5
        layer?.addSublayer(shade)
        layer?.addSublayer(ring)
    }

    required init?(coder: NSCoder) { fatalError() }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    /// - hole: centre du cercle lumineux (nil si le curseur est sur un autre écran).
    func update(visible: Bool, hole: NSPoint?) {
        isHidden = !visible
        guard visible else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let path = CGMutablePath()
        path.addRect(bounds)
        if let hole {
            let r = Settings.shared.spotlightRadius
            let circle = CGRect(x: hole.x - r, y: hole.y - r, width: r * 2, height: r * 2)
            path.addEllipse(in: circle)
            ring.path = CGPath(ellipseIn: circle, transform: nil)
        } else {
            ring.path = nil
        }
        shade.frame = bounds
        ring.frame = bounds
        shade.path = path
        CATransaction.commit()
    }
}

/// Pastille du minuteur, en haut à droite de l'écran principal.
final class TimerView: NSView {
    private let glass = GlassView(tint: NSColor.black.withAlphaComponent(0.4),
                                  fill: NSColor.black.withAlphaComponent(0.2), capsule: true)
    private let label = NSTextField(labelWithString: "")

    init() {
        super.init(frame: .zero)
        isHidden = true
        glass.frame = bounds
        glass.autoresizingMask = [.width, .height]
        addSubview(glass)
        label.font = .monospacedDigitSystemFont(ofSize: 20, weight: .semibold)
        label.alignment = .center
        glass.contentView.addSubview(label)
    }

    required init?(coder: NSCoder) { fatalError() }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func show(_ text: String, color: NSColor) {
        isHidden = false
        label.stringValue = text
        label.textColor = color
        let size = label.cell?.cellSize ?? .zero
        setFrameSize(NSSize(width: ceil(size.width) + 36, height: ceil(size.height) + 16))
        superview?.needsLayout = true
    }

    func hide() { isHidden = true }

    override func layout() {
        super.layout()
        let h = label.cell?.cellSize.height ?? 24
        label.frame = NSRect(x: 0, y: (bounds.height - h) / 2, width: bounds.width, height: h)
    }
}
