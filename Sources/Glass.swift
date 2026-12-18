import AppKit
import SwiftUI

/// Fond « verre » : Liquid Glass sur macOS 26 et plus, flou classique sur les versions plus anciennes.
/// Placez le contenu dans `contentView`.
final class GlassView: NSView {
    let contentView = NSView()

    /// - fill: fond plein sous le contenu, pour rester lisible même quand l'app n'est pas active
    ///   (le verre devient alors plus pâle).
    init(cornerRadius: CGFloat, tint: NSColor? = NSColor.black.withAlphaComponent(0.25), fill: NSColor? = nil) {
        super.init(frame: .zero)
        appearance = NSAppearance(named: .darkAqua)
        if let fill {
            contentView.wantsLayer = true
            contentView.layer?.backgroundColor = fill.cgColor
            contentView.layer?.cornerRadius = cornerRadius
            contentView.layer?.cornerCurve = .continuous
        }

        let background: NSView
        if #available(macOS 26.0, *) {
            let glass = NSGlassEffectView()
            glass.cornerRadius = cornerRadius
            glass.tintColor = tint
            glass.contentView = contentView
            background = glass
        } else {
            let blur = NSVisualEffectView()
            blur.material = .hudWindow
            blur.blendingMode = .behindWindow
            blur.state = .active
            blur.wantsLayer = true
            blur.layer?.cornerRadius = cornerRadius
            blur.layer?.masksToBounds = true
            background = blur
        }
        background.translatesAutoresizingMaskIntoConstraints = false
        addSubview(background)
        if contentView.superview == nil {
            contentView.translatesAutoresizingMaskIntoConstraints = false
            addSubview(contentView)
            pin(contentView, to: self)
        }
        pin(background, to: self)
    }

    required init?(coder: NSCoder) { fatalError() }

    private func pin(_ v: NSView, to other: NSView) {
        NSLayoutConstraint.activate([
            v.leadingAnchor.constraint(equalTo: other.leadingAnchor),
            v.trailingAnchor.constraint(equalTo: other.trailingAnchor),
            v.topAnchor.constraint(equalTo: other.topAnchor),
            v.bottomAnchor.constraint(equalTo: other.bottomAnchor),
        ])
    }
}

/// Couleur de l'app (violet-bleu), identique que la fenêtre soit active ou non.
let brandColor = Color(red: 0.40, green: 0.37, blue: 0.98)
let brandNSColor = NSColor(red: 0.40, green: 0.37, blue: 0.98, alpha: 1)

/// Carte en verre (Liquid Glass sur macOS 26+, matière translucide avant).
struct GlassCard: ViewModifier {
    let cornerRadius: CGFloat
    let tint: Color?
    var interactive = false

    func body(content: Content) -> some View {
        if #available(macOS 26.0, *) {
            content.glassEffect(Glass.regular.tint(tint).interactive(interactive),
                                in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        } else {
            content.background(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(tint.map { AnyShapeStyle($0.opacity(0.9)) } ?? AnyShapeStyle(.quaternary)))
        }
    }
}

