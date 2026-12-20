import AppKit
import SwiftUI

/// Fond « verre » : Liquid Glass sur macOS 26 et plus, flou classique sur les versions plus anciennes.
/// Placez le contenu dans `contentView`.
final class GlassView: NSView {
    let contentView = NSView()
    private var background: NSView!
    private let fixedRadius: CGFloat
    /// Capsule : coins arrondis à la moitié de la hauteur, quelle que soit la taille.
    private let isCapsule: Bool
    /// Liseré irisé du style Nacre noire (`strength` 0 pour l'enlever, `Nacre.full` sur l'élément actif).
    let rim: IridescentRimView

    /// - tint: teinte du verre (nil : verre neutre).
    /// - fill: fond plein sous le contenu, pour rester lisible même quand l'app n'est pas active
    ///   (le verre devient alors plus pâle).
    /// - capsule: forme de capsule (rayon = hauteur / 2), comme les contrôles Liquid Glass d'Apple.
    init(cornerRadius: CGFloat = 0, tint: NSColor? = Nacre.smoke, fill: NSColor? = nil,
         capsule: Bool = false, clear: Bool = false, rim strength: Double = Nacre.soft) {
        fixedRadius = cornerRadius
        isCapsule = capsule
        rim = IridescentRimView(strength: strength, cornerRadius: cornerRadius, capsule: capsule)
        super.init(frame: .zero)
        appearance = NSAppearance(named: .darkAqua)
        if let fill {
            contentView.wantsLayer = true
            contentView.layer?.backgroundColor = fill.cgColor
            contentView.layer?.cornerCurve = .continuous
        }

        if #available(macOS 26.0, *) {
            let glass = NSGlassEffectView()
            glass.tintColor = tint
            glass.style = clear ? .clear : .regular
            glass.contentView = contentView
            background = glass
        } else {
            let blur = NSVisualEffectView()
            blur.material = .hudWindow
            blur.blendingMode = .behindWindow
            blur.state = .active
            blur.wantsLayer = true
            blur.layer?.cornerCurve = .continuous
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
        rim.translatesAutoresizingMaskIntoConstraints = false
        addSubview(rim)
        pin(rim, to: self)
        applyRadius()
    }

    required init?(coder: NSCoder) { fatalError() }

    /// Rayon actuel des coins (utile pour des coins concentriques à l'intérieur).
    var radius: CGFloat { isCapsule ? bounds.height / 2 : fixedRadius }

    override func layout() {
        super.layout()
        if isCapsule { applyRadius() }
    }

    private func applyRadius() {
        let r = radius
        if #available(macOS 26.0, *), let glass = background as? NSGlassEffectView {
            glass.cornerRadius = r
        } else {
            background.layer?.cornerRadius = r
        }
        contentView.layer?.cornerRadius = r
    }

    private func pin(_ v: NSView, to other: NSView) {
        NSLayoutConstraint.activate([
            v.leadingAnchor.constraint(equalTo: other.leadingAnchor),
            v.trailingAnchor.constraint(equalTo: other.trailingAnchor),
            v.topAnchor.constraint(equalTo: other.topAnchor),
            v.bottomAnchor.constraint(equalTo: other.bottomAnchor),
        ])
    }
}

/// Regroupe plusieurs `GlassView` : sur macOS 26+, le verre des éléments proches se fond
/// et se déforme comme un liquide quand ils se rapprochent (NSGlassEffectContainerView).
final class GlassContainer: NSView {
    let contentView = NSView()

    /// - merge: false pour garder les éléments séparés (verre indépendant).
    init(spacing: CGFloat, merge: Bool = true) {
        super.init(frame: .zero)
        let host: NSView
        if #available(macOS 26.0, *), merge {
            let container = NSGlassEffectContainerView()
            container.spacing = spacing
            container.contentView = contentView
            host = container
        } else {
            host = NSView()
            contentView.translatesAutoresizingMaskIntoConstraints = false
            host.addSubview(contentView)
            NSLayoutConstraint.activate([
                contentView.leadingAnchor.constraint(equalTo: host.leadingAnchor),
                contentView.trailingAnchor.constraint(equalTo: host.trailingAnchor),
                contentView.topAnchor.constraint(equalTo: host.topAnchor),
                contentView.bottomAnchor.constraint(equalTo: host.bottomAnchor),
            ])
        }
        host.translatesAutoresizingMaskIntoConstraints = false
        addSubview(host)
        NSLayoutConstraint.activate([
            host.leadingAnchor.constraint(equalTo: leadingAnchor),
            host.trailingAnchor.constraint(equalTo: trailingAnchor),
            host.topAnchor.constraint(equalTo: topAnchor),
            host.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError() }
}

/// Couleur de l'app (violet-bleu), identique que la fenêtre soit active ou non.
let brandColor = Color(red: 0.40, green: 0.37, blue: 0.98)
let brandNSColor = NSColor(red: 0.40, green: 0.37, blue: 0.98, alpha: 1)

/// Carte en verre (Liquid Glass sur macOS 26+, matière translucide avant).
struct GlassCard: ViewModifier {
    let cornerRadius: CGFloat
    let tint: Color?
    var interactive = false
    /// Élément actif : liseré irisé allumé (style Nacre noire).
    var active = false
    /// Liseré discret au repos : seulement pour les grandes surfaces (cartes, panneaux),
    /// pas pour les petits boutons, qui ne s'allument que lorsqu'ils sont actifs.
    var rim = false

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        Group {
            if #available(macOS 26.0, *) {
                content.glassEffect(Glass.regular.tint(tint ?? Nacre.smokeColor).interactive(interactive), in: shape)
            } else {
                content.background(shape.fill(tint.map { AnyShapeStyle($0.opacity(0.9)) } ?? AnyShapeStyle(.quaternary)))
            }
        }
        .overlay(IridescentRim(shape: shape, strength: active ? Nacre.full : rim ? Nacre.soft : 0))
    }
}


/// Groupe de contrôles en verre : sur macOS 26+, leurs formes se fondent comme un liquide
/// quand elles se rapprochent (GlassEffectContainer). Avant, simple regroupement.
struct GlassGroup<Content: View>: View {
    var spacing: CGFloat = 12
    @ViewBuilder var content: Content

    var body: some View {
        if #available(macOS 26.0, *) {
            GlassEffectContainer(spacing: spacing) { content }
        } else {
            content
        }
    }
}

/// Fond discret d'un groupe de contenu (pas de verre sur du verre, comme le recommande Apple).
struct GroupFill: ViewModifier {
    var cornerRadius: CGFloat
    var color: Color = Color.primary.opacity(0.06)

    func body(content: Content) -> some View {
        // Style Nacre noire : groupes plus arrondis, avec un fin reflet sur le bord haut.
        let shape = RoundedRectangle(cornerRadius: cornerRadius + 6, style: .continuous)
        content.background(shape.fill(color))
            .overlay(shape.inset(by: 0.5).stroke(LinearGradient(colors: [.white.opacity(0.10), .clear],
                                                                startPoint: .top, endPoint: .center), lineWidth: 1)
                .allowsHitTesting(false))
    }
}
