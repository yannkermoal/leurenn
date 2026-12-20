import AppKit
import SwiftUI

/// Style « Nacre noire » : verre fumé sombre (Obsidienne), pièces rondes séparées (Galet)
/// et liseré irisé (Prisme). Les contours restent discrets ; seul l'élément actif s'allume.
enum Nacre {
    /// Teinte du verre fumé.
    static let smoke = NSColor(calibratedRed: 0.06, green: 0.06, blue: 0.10, alpha: 0.55)
    /// Fond sous le contenu : garde le verre sombre et lisible même quand l'app n'est pas active.
    static let smokeFill = NSColor(calibratedRed: 0.03, green: 0.03, blue: 0.06, alpha: 0.38)
    static let smokeColor = Color(nsColor: smoke)
    static let smokeFillColor = Color(nsColor: smokeFill)

    /// Spectre du liseré : cyan, violet, rose, ambre.
    static let spectrum: [NSColor] = [
        NSColor(calibratedRed: 0.49, green: 0.98, blue: 1.00, alpha: 1),
        NSColor(calibratedRed: 0.69, green: 0.55, blue: 1.00, alpha: 1),
        NSColor(calibratedRed: 1.00, green: 0.54, blue: 0.85, alpha: 1),
        NSColor(calibratedRed: 1.00, green: 0.82, blue: 0.48, alpha: 1),
    ]
    static var spectrumColors: [Color] { (spectrum + [spectrum[0]]).map { Color(nsColor: $0) } }
    /// Lueur de l'élément actif et curseur du champ de recherche.
    static let glow = Color(nsColor: spectrum[1])
    static let cyan = Color(nsColor: spectrum[0])

    /// Intensité choisie dans les réglages (0 : aucun liseré, 1 : effet complet).
    static let intensityKey = "glassIridescence"
    static var intensity: Double {
        UserDefaults.standard.object(forKey: intensityKey) as? Double ?? 1
    }

    /// Force du liseré sur un contour au repos, et sur l'élément actif.
    static let soft: Double = 0.3
    static let full: Double = 1
    /// Épaisseur du liseré : un filet fin, comme une arête de verre.
    static let rimWidth: CGFloat = 0.75
    /// Un tour complet du reflet irisé sur l'élément actif, en secondes.
    static let spinPeriod: Double = 5

    /// Police des titres et des grands chiffres (arrondie, comme les galets).
    static func display(_ size: CGFloat, _ weight: Font.Weight = .bold) -> Font {
        .system(size: size, weight: weight, design: .rounded)
    }
    /// Police des raccourcis clavier (chiffres à chasse fixe ; la police à chasse fixe
    /// n'a pas les symboles ⌘ ⇧ ↩ ⌫).
    static func keys(_ size: CGFloat = 11) -> Font {
        .system(size: size, weight: .semibold).monospacedDigit()
    }
}

// MARK: - SwiftUI

/// Liseré irisé dessiné sur le bord d'une forme. Suit le réglage « Irisation » en direct.
/// Au repos, un filet fixe et discret ; sur l'élément actif (strength ≥ 0.8), le reflet tourne
/// lentement autour de la forme, avec un halo très léger, et s'allume d'un éclair à la sélection.
struct IridescentRim<S: InsettableShape>: View {
    let shape: S
    var strength: Double = Nacre.soft
    var lineWidth: CGFloat = Nacre.rimWidth
    @AppStorage(Nacre.intensityKey) private var intensity: Double = 1
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var isLive: Bool { strength >= 0.8 }

    var body: some View {
        Group {
            if isLive && !reduceMotion {
                TimelineView(.animation(minimumInterval: 1.0 / 30)) { context in
                    let t = context.date.timeIntervalSinceReferenceDate
                    rim(angle: 210 + (t / Nacre.spinPeriod).truncatingRemainder(dividingBy: 1) * 360)
                }
            } else {
                rim(angle: 210)
            }
        }
        .opacity(strength * intensity)
        .modifier(SelectFlash(active: isLive))
        .allowsHitTesting(false)
    }

    private func rim(angle: Double) -> some View {
        let gradient = AngularGradient(colors: Nacre.spectrumColors, center: .center,
                                       startAngle: .degrees(angle), endAngle: .degrees(angle + 360))
        return ZStack {
            if isLive {
                // Halo : le même spectre, plus large et flouté, à peine visible.
                shape.strokeBorder(gradient, lineWidth: lineWidth * 3).blur(radius: 2.5).opacity(0.45)
            }
            shape.strokeBorder(gradient, lineWidth: lineWidth)
        }
    }
}

/// Éclair bref quand un élément devient actif : le liseré monte en lumière puis se pose.
private final class FlashState: ObservableObject {
    @Published var boost = false

    func flash() {
        boost = true
        DispatchQueue.main.async { withAnimation(.easeOut(duration: 0.55)) { self.boost = false } }
    }
}

private struct SelectFlash: ViewModifier {
    let active: Bool
    @StateObject private var state = FlashState()

    func body(content: Content) -> some View {
        content
            .brightness(state.boost ? 0.35 : 0)
            .onAppear { if active { state.flash() } }
            .onChange(of: active) { if $0 { state.flash() } }
    }
}

/// Une pièce de verre fumé : fond sombre, verre Liquid Glass, reflet en haut, liseré irisé.
struct NacreGlass<S: InsettableShape>: ViewModifier {
    let shape: S
    var active = false
    var tint: Color? = nil
    var interactive = false

    func body(content: Content) -> some View {
        let base = content
            .background(shape.fill(Nacre.smokeFillColor))
            .background(tint.map { shape.fill($0.opacity(0.22)) })
        Group {
            if #available(macOS 26.0, *) {
                base.glassEffect(Glass.regular.tint(tint ?? Nacre.smokeColor).interactive(interactive), in: shape)
            } else {
                base.background(shape.fill(.ultraThinMaterial))
            }
        }
        .overlay(shape.inset(by: 0.5).stroke(LinearGradient(colors: [.white.opacity(0.18), .clear],
                                                             startPoint: .top, endPoint: .center), lineWidth: 1)
            .allowsHitTesting(false))
        .overlay(IridescentRim(shape: shape, strength: active ? Nacre.full : Nacre.soft))
    }
}

/// Mise en avant de l'élément actif (ligne sélectionnée, outil choisi) : capsule claire,
/// liseré irisé allumé et légère lueur violette.
struct NacreSelection<S: InsettableShape>: ViewModifier {
    let shape: S
    let selected: Bool

    func body(content: Content) -> some View {
        content.background {
            if selected {
                shape.fill(Color.white.opacity(0.10))
                    .overlay(shape.inset(by: 0.5).stroke(Color.white.opacity(0.12), lineWidth: 1))
                    .overlay(IridescentRim(shape: shape, strength: Nacre.full))
                    .shadow(color: Nacre.glow.opacity(0.25), radius: 12)
            }
        }
    }
}

/// Bouton en galet de verre : capsule fumée, reflet en haut, liseré irisé discret qui s'allume au survol.
/// `prominent` (Enregistrer, action principale) : verre teinté de violet. Rôle destructif : teinte rouge.
struct NacreButtonStyle: ButtonStyle {
    var prominent = false

    func makeBody(configuration: Configuration) -> some View {
        NacreButton(configuration: configuration, prominent: prominent)
    }
}

private struct NacreButton: View {
    let configuration: ButtonStyleConfiguration
    let prominent: Bool
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        let shape = Capsule()
        let destructive = configuration.role == .destructive
        let tint: Color? = destructive ? Color.red : prominent ? Nacre.glow : nil
        configuration.label
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(destructive ? Color(red: 1, green: 0.62, blue: 0.62) : Color.white.opacity(0.92))
            .lineLimit(1)
            .padding(.horizontal, 13).padding(.vertical, 5)
            .background(shape.fill(Color.white.opacity(configuration.isPressed ? 0.14 : 0.06)))
            .background(tint.map { shape.fill($0.opacity(prominent ? 0.30 : 0.16)) })
            .background(shape.fill(Nacre.smokeFillColor))
            .overlay(shape.inset(by: 0.5).stroke(LinearGradient(colors: [.white.opacity(0.22), .white.opacity(0.03)],
                                                                 startPoint: .top, endPoint: .bottom), lineWidth: 1)
                .allowsHitTesting(false))
            .overlay(IridescentRim(shape: shape, strength: prominent && isEnabled ? 0.55 : Nacre.soft * 0.7))
            .nacreHover(shape, fill: true)
            .shadow(color: (tint ?? .black).opacity(prominent && isEnabled ? 0.35 : 0.25), radius: prominent ? 8 : 4, y: 1)
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
            .opacity(isEnabled ? 1 : 0.4)
            .contentShape(shape)
    }
}

/// Raccourci clavier en pastille (chasse fixe).
struct KeyCap: View {
    let text: String
    var strong = false

    var body: some View {
        Text(text).font(Nacre.keys())
            .foregroundStyle(strong ? Color.white : Color.white.opacity(0.75))
            .padding(.horizontal, 8).padding(.vertical, 3)
            .background(Capsule().fill(Color.white.opacity(strong ? 0.16 : 0.07)))
    }
}

/// Survol d'un élément cliquable : le liseré irisé apparaît et tourne, comme sur l'élément actif.
private final class HoverState: ObservableObject {
    @Published var on = false
}

struct NacreHover<S: InsettableShape>: ViewModifier {
    let shape: S
    var fill = true
    @StateObject private var state = HoverState()

    func body(content: Content) -> some View {
        content
            .background {
                if fill && state.on { shape.fill(Color.white.opacity(0.05)) }
            }
            .overlay {
                if state.on {
                    IridescentRim(shape: shape, strength: Nacre.full).transition(.opacity)
                }
            }
            .onHover { inside in withAnimation(.easeOut(duration: 0.18)) { state.on = inside } }
    }
}

extension View {
    /// Liseré irisé animé au survol de la souris.
    func nacreHover<S: InsettableShape>(_ shape: S, fill: Bool = true) -> some View {
        modifier(NacreHover(shape: shape, fill: fill))
    }

    func nacreGlass<S: InsettableShape>(_ shape: S, active: Bool = false, tint: Color? = nil,
                                        interactive: Bool = false) -> some View {
        modifier(NacreGlass(shape: shape, active: active, tint: tint, interactive: interactive))
    }

    func nacreSelection<S: InsettableShape>(_ selected: Bool, in shape: S) -> some View {
        modifier(NacreSelection(shape: shape, selected: selected))
    }
}

// MARK: - AppKit

/// Liseré irisé pour les vues AppKit : dégradé conique masqué par le contour arrondi.
final class IridescentRimView: NSView {
    var strength: Double { didSet { updateOpacity() } }
    /// Le liseré s'allume et tourne au survol (boutons de la barre de dessin).
    var lightsOnHover = false { didSet { updateTrackingAreas() } }
    private var hovering = false { didSet { updateOpacity() } }
    private var effectiveStrength: Double { hovering ? max(strength, Nacre.full) : strength }
    var cornerRadius: CGFloat { didSet { needsLayout = true } }
    var capsule: Bool { didSet { needsLayout = true } }
    private let gradient = CAGradientLayer()
    /// Porte le masque du contour : le dégradé tourne dessous sans que le contour bouge.
    private let ring = CALayer()
    private let mask = CAShapeLayer()
    private var observer: Any?

    init(strength: Double = Nacre.soft, cornerRadius: CGFloat = 0, capsule: Bool = false) {
        self.strength = strength
        self.cornerRadius = cornerRadius
        self.capsule = capsule
        super.init(frame: .zero)
        wantsLayer = true
        gradient.type = .conic
        gradient.startPoint = CGPoint(x: 0.5, y: 0.5)
        gradient.endPoint = CGPoint(x: 0.1, y: 0.0)
        gradient.colors = (Nacre.spectrum + [Nacre.spectrum[0]]).map(\.cgColor)
        mask.fillColor = nil
        mask.strokeColor = NSColor.black.cgColor
        mask.lineWidth = Nacre.rimWidth
        ring.mask = mask
        ring.addSublayer(gradient)
        layer?.addSublayer(ring)
        updateOpacity()
        observer = NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil,
                                                          queue: .main) { [weak self] _ in self?.updateOpacity() }
    }

    required init?(coder: NSCoder) { fatalError() }

    deinit { if let observer { NotificationCenter.default.removeObserver(observer) } }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        guard lightsOnHover else { return }
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                       owner: self, userInfo: nil))
    }

    override func mouseEntered(with event: NSEvent) { hovering = true }
    override func mouseExited(with event: NSEvent) { hovering = false }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        ring.frame = bounds
        // Dégradé carré qui couvre toute la vue même tourné : il peut pivoter sous le contour.
        let side = hypot(bounds.width, bounds.height)
        gradient.bounds = CGRect(x: 0, y: 0, width: side, height: side)
        gradient.position = CGPoint(x: bounds.midX, y: bounds.midY)
        let r = capsule ? bounds.height / 2 : cornerRadius
        let inset = Nacre.rimWidth / 2
        let rect = bounds.insetBy(dx: inset, dy: inset)
        mask.path = CGPath(roundedRect: rect, cornerWidth: max(0, min(r - inset, rect.height / 2)),
                           cornerHeight: max(0, min(r - inset, rect.height / 2)), transform: nil)
        CATransaction.commit()
    }

    /// Sur l'élément actif, le reflet tourne lentement ; au repos, il reste fixe.
    private func updateSpin() {
        let live = effectiveStrength >= 0.8 && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let spinning = gradient.animation(forKey: "spin") != nil
        if live && !spinning {
            let spin = CABasicAnimation(keyPath: "transform.rotation.z")
            spin.fromValue = 0
            spin.toValue = -2 * Double.pi
            spin.duration = Nacre.spinPeriod
            spin.repeatCount = .infinity
            gradient.add(spin, forKey: "spin")
            // Éclair de sélection.
            let flash = CABasicAnimation(keyPath: "opacity")
            flash.fromValue = 1
            flash.toValue = layer?.opacity ?? 1
            flash.duration = 0.5
            flash.timingFunction = CAMediaTimingFunction(name: .easeOut)
            layer?.add(flash, forKey: "flash")
        } else if !live && spinning {
            gradient.removeAnimation(forKey: "spin")
        }
    }

    private func updateOpacity() {
        layer?.opacity = Float(effectiveStrength * Nacre.intensity)
        updateSpin()
    }
}


// MARK: - Icône de verre sombre

/// L'icône de toute l'app (réglages, menu, dock, lanceur) : galet de verre fumé, sombre et translucide.
/// La couleur de la fonction ne teinte que le symbole, une lueur intérieure très légère et le filet du bord.
struct GlassIcon: View {
    let symbol: String
    let color: Color
    var size: CGFloat = 30
    /// Allumée (outil en cours) : la lueur et le filet de couleur montent.
    var active = false

    var body: some View {
        let shape = Circle()
        shape
            .fill(Color.black.opacity(0.38))
            .background(shape.fill(.ultraThinMaterial).opacity(0.5))
            .overlay(shape.fill(RadialGradient(colors: [color.opacity(active ? 0.55 : 0.30), color.opacity(active ? 0.12 : 0.04)],
                                               center: .init(x: 0.5, y: 0.85), startRadius: 0, endRadius: size * 0.7)))
            .overlay(shape.inset(by: 0.5).stroke(LinearGradient(colors: [.white.opacity(0.28), .white.opacity(0.02)],
                                                                startPoint: .top, endPoint: .bottom), lineWidth: 1))
            .overlay(shape.inset(by: 0.5).stroke(color.opacity(active ? 0.7 : 0.35), lineWidth: active ? 1 : 0.6))
            .frame(width: size, height: size)
            .overlay(Image(systemName: symbol).font(.system(size: size * 0.44, weight: .semibold))
                .foregroundStyle(color)
                .overlay(Image(systemName: symbol).font(.system(size: size * 0.44, weight: .semibold))
                    .foregroundStyle(LinearGradient(colors: [.white.opacity(0.45), .clear], startPoint: .top, endPoint: .bottom)))
                .shadow(color: color.opacity(0.6), radius: size * 0.12))
            .shadow(color: active ? color.opacity(0.45) : .black.opacity(0.35), radius: active ? 8 : 2, y: active ? 0 : 1)
    }
}
