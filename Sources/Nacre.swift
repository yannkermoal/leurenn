import AppKit
import SwiftUI

/// Style « Nacre noire » : verre fumé sombre (Obsidienne), pièces rondes séparées (Galet)
/// et liseré irisé (Prisme). Les contours restent neutres : l'irisé montre seulement ce qui est
/// choisi (une ligne, un outil) ou en cours (enregistrement, minuteur, dictée).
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

    /// Force du liseré sur l'élément choisi ou en cours (0 ailleurs).
    static let full: Double = 1
    /// Contour neutre d'une pièce de verre au repos.
    static let edge: Double = 0.13
    /// Un tour complet du reflet, en secondes : sur l'élément choisi, puis sur une activité en cours.
    static let spinPeriod: Double = 6
    static let livePeriod: Double = 3.5

    /// Couleur du liseré à la distance `u` (0…1, un tour) du départ du reflet : le spectre passe dans la
    /// partie vive, puis se referme en sourdine sur le reste du contour.
    static func rimColor(_ u: Double) -> (red: Double, green: Double, blue: Double, alpha: Double) {
        let x = min(u * 7, 3 + u), i = min(3, Int(x)), f = x - Double(i)
        let a = spectrum[i], b = spectrum[(i + 1) % spectrum.count]
        func mix(_ p: CGFloat, _ q: CGFloat) -> Double { Double(p) + (Double(q) - Double(p)) * f }
        let glint = u < 0.42 ? pow(sin(.pi * u / 0.42), 1.5) : 0
        return (mix(a.redComponent, b.redComponent), mix(a.greenComponent, b.greenComponent),
                mix(a.blueComponent, b.blueComponent), 0.34 + 0.66 * glint)
    }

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

/// Liseré irisé : un filet d'un pixel d'écran, sans halo, sur l'élément choisi ou en cours.
/// Un reflet court le long du bord à vitesse constante ; quand le choix change (`pulse`), il fait un tour
/// rapide puis reprend son allure.
struct IridescentRim<S: InsettableShape>: View {
    let shape: S
    var strength: Double = Nacre.full
    var period: Double = Nacre.spinPeriod
    /// Change de valeur à chaque nouveau choix : le reflet repart.
    var pulse: Int = 0

    var body: some View {
        if strength > 0 {
            RimLight(shape: shape, strength: strength, period: period, pulse: pulse)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }
}

private struct RimLight<S: InsettableShape>: NSViewRepresentable {
    let shape: S
    let strength: Double
    let period: Double
    let pulse: Int

    func makeNSView(context: Context) -> IridescentRimView {
        IridescentRimView(strength: strength, period: period) { shape.inset(by: $1).path(in: $0).cgPath }
    }

    func updateNSView(_ view: IridescentRimView, context: Context) {
        view.outline = { shape.inset(by: $1).path(in: $0).cgPath }
        view.strength = strength
        view.pulse = pulse
    }
}

/// Une pièce de verre fumé : fond sombre, verre Liquid Glass, contour neutre. `active` : activité en cours,
/// le liseré irisé s'allume et tourne plus vite.
struct NacreGlass<S: InsettableShape>: ViewModifier {
    let shape: S
    var active = false
    var tint: Color? = nil
    var interactive = false

    func body(content: Content) -> some View {
        // Le contour fait partie du contenu du verre : posé après, il passerait sous le verre dans un GlassGroup.
        let base = content
            .background(shape.fill(Nacre.smokeFillColor))
            .background(tint.map { shape.fill($0.opacity(0.22)) })
            .overlay(shape.inset(by: 0.5).stroke(LinearGradient(colors: [.white.opacity(Nacre.edge + 0.07), .white.opacity(Nacre.edge - 0.05)],
                                                                 startPoint: .top, endPoint: .bottom), lineWidth: 1)
                .allowsHitTesting(false))
            .overlay(IridescentRim(shape: shape, strength: active ? Nacre.full : 0, period: Nacre.livePeriod))
        if #available(macOS 26.0, *) {
            base.glassEffect(Glass.regular.tint(tint ?? Nacre.smokeColor).interactive(interactive), in: shape)
        } else {
            base.background(shape.fill(.ultraThinMaterial))
        }
    }
}

/// Ligne choisie d'une liste : sa place et l'arrondi de la pièce, remontés à la liste.
struct NacreChoice {
    let bounds: Anchor<CGRect>
    let radius: CGFloat
}

private struct NacreChoiceKey: PreferenceKey {
    static var defaultValue: NacreChoice? { nil }
    static func reduce(value: inout NacreChoice?, nextValue: () -> NacreChoice?) { value = value ?? nextValue() }
}

/// La pièce qui marque la ligne choisie : fond clair et liseré irisé. Une seule par liste, qui glisse
/// d'une ligne à l'autre au lieu de s'éteindre ici et de se rallumer là.
private struct NacreChoicePiece: View {
    let frame: CGRect
    let radius: CGFloat
    let choice: Int
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: min(radius, frame.height / 2), style: .continuous)
        shape.fill(Color.white.opacity(0.12))
            .overlay(IridescentRim(shape: shape, pulse: choice))
            .frame(width: frame.width, height: frame.height)
            .offset(x: frame.minX, y: frame.minY)
            .animation(reduceMotion ? nil : .spring(response: 0.26, dampingFraction: 0.86), value: choice)
            .allowsHitTesting(false)
    }
}

/// Bouton en galet de verre : capsule fumée, contour neutre, plus clair au survol.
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
            .background(tint.map { shape.fill($0.opacity(prominent ? 0.42 : 0.16)) })
            .background(shape.fill(Nacre.smokeFillColor))
            .overlay(shape.inset(by: 0.5).stroke(LinearGradient(colors: [.white.opacity(0.22), .white.opacity(0.03)],
                                                                 startPoint: .top, endPoint: .bottom), lineWidth: 1)
                .allowsHitTesting(false))
            .nacreHover(shape, fill: true)
            .shadow(color: (tint ?? .black).opacity(prominent && isEnabled ? 0.35 : 0.25), radius: prominent ? 8 : 4, y: 1)
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
            .opacity(isEnabled ? 1 : 0.4)
            .contentShape(shape)
    }
}

/// Raccourci clavier dessiné en touches de Mac : une pièce noire par touche (⌃ ⌥ D), contour clair et
/// tranche visible en bas. Les gestes et les mots (« glisser », « clic droit », « aucun ») restent du texte.
struct KeyCap: View {
    let text: String

    init(text: String) { self.text = text }

    var body: some View {
        HStack(spacing: 3) {
            ForEach(Array(Self.pieces(text).enumerated()), id: \.offset) { _, piece in
                if piece.isKey { key(piece.text) } else {
                    Text(piece.text).font(Nacre.keys()).foregroundStyle(Color.white.opacity(0.74)).padding(.horizontal, 2)
                }
            }
        }
        .fixedSize()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(text)
    }

    private func key(_ title: String) -> some View {
        let shape = RoundedRectangle(cornerRadius: 5.5, style: .continuous)
        return Text(title).font(Nacre.keys())
            .foregroundStyle(Color.white.opacity(0.95))
            .padding(.horizontal, title.count > 1 ? 6 : 0)
            .frame(minWidth: 20, minHeight: 20, maxHeight: 20)
            .background(shape.fill(LinearGradient(colors: [Color(white: 0.115), Color(white: 0.035)], startPoint: .top, endPoint: .bottom)))
            .overlay(shape.inset(by: 0.5).stroke(LinearGradient(colors: [.white.opacity(0.42), .white.opacity(0.24)],
                                                                startPoint: .top, endPoint: .bottom), lineWidth: 1))
            .background(shape.fill(Color.black).offset(y: 1.5))
    }

    /// Découpe un raccourci affiché : chaque modificateur est une touche, le reste du mot aussi si c'en est une.
    static func pieces(_ text: String) -> [(text: String, isKey: Bool)] {
        let named: Set<String> = [String(localized: "Espace"), String(localized: "Échap"), "fn"]
        var out: [(text: String, isKey: Bool)] = []
        for part in text.split(separator: " ") {
            var rest = ""
            for c in part { if "⌃⌥⇧⌘".contains(c) { out.append((String(c), true)) } else { rest.append(c) } }
            guard !rest.isEmpty else { continue }
            let isKey = named.contains(rest) || !rest.contains(where: \.isLowercase)
            if !isKey, let last = out.last, !last.isKey { out[out.count - 1].text += " " + rest } else { out.append((rest, isKey)) }
        }
        return out
    }
}

/// Mot à taper (mot-clé d'une bibliothèque) : une pastille claire, pour ne pas le confondre avec une touche.
struct WordTag: View {
    let text: String

    var body: some View {
        Text(text).font(Nacre.keys()).foregroundStyle(Color.white.opacity(0.85))
            .padding(.horizontal, 8).padding(.vertical, 3)
            .background(Capsule().fill(Color.white.opacity(0.10)))
    }
}

/// Survol d'un élément cliquable : il s'éclaire à peine. L'irisé est réservé au choix et à l'activité en cours.
private final class HoverState: ObservableObject {
    @Published var on = false
}

struct NacreHover<S: InsettableShape>: ViewModifier {
    let shape: S
    /// Faux pour une pièce qui a déjà son fond : l'éclat passe alors par-dessus.
    var fill = true
    /// Faux sur la ligne déjà choisie : elle a sa propre pièce.
    var enabled = true
    @StateObject private var state = HoverState()

    func body(content: Content) -> some View {
        content
            .background { if fill { light } }
            .overlay { if !fill { light } }
            .onHover { inside in withAnimation(.easeOut(duration: 0.15)) { state.on = inside } }
    }

    private var light: some View {
        shape.fill(Color.white.opacity(state.on && enabled ? 0.08 : 0)).allowsHitTesting(false)
    }
}

extension View {
    /// Éclat léger au survol de la souris.
    func nacreHover<S: InsettableShape>(_ shape: S, fill: Bool = true, enabled: Bool = true) -> some View {
        modifier(NacreHover(shape: shape, fill: fill, enabled: enabled))
    }

    func nacreGlass<S: InsettableShape>(_ shape: S, active: Bool = false, tint: Color? = nil,
                                        interactive: Bool = false) -> some View {
        modifier(NacreGlass(shape: shape, active: active, tint: tint, interactive: interactive))
    }

    /// À poser sur chaque ligne d'une liste : la ligne choisie donne sa place à la pièce de `nacreChoice`.
    func nacreSelection(_ selected: Bool, radius: CGFloat = .infinity) -> some View {
        anchorPreference(key: NacreChoiceKey.self, value: .bounds) { selected ? NacreChoice(bounds: $0, radius: radius) : nil }
    }

    /// À poser sur la liste : dessine la pièce irisée derrière la ligne choisie et la fait glisser quand
    /// `choice` change.
    func nacreChoice(_ choice: Int) -> some View {
        backgroundPreferenceValue(NacreChoiceKey.self, alignment: .topLeading) { value in
            GeometryReader { proxy in
                if let value { NacreChoicePiece(frame: proxy[value.bounds], radius: value.radius, choice: choice) }
            }
        }
    }
}

// MARK: - AppKit

/// Le liseré irisé, dessiné et animé par Core Animation : le reflet tourne sans occuper l'app.
/// Un dégradé conique, vu à travers un trait d'un pixel d'écran. Ses couleurs sont calées sur la longueur du
/// contour, puis décalées pas à pas : le reflet avance à vitesse constante, même sur une ligne très allongée.
/// Suit le réglage « Irisation » en direct ; fixe si « Réduire les animations » est activé.
final class IridescentRimView: NSView {
    /// Contour de la forme dans un rectangle, rentré de la marge donnée.
    typealias Outline = (_ rect: CGRect, _ inset: CGFloat) -> CGPath

    /// Allumé (`Nacre.full`) sur l'élément choisi ou en cours, éteint (0) sinon.
    var strength: Double { didSet { if strength != oldValue { refresh() } } }
    var outline: Outline { didSet { needsLayout = true } }
    /// Change de valeur à chaque nouveau choix : le reflet fait un tour rapide.
    var pulse = 0 { didSet { if pulse != oldValue { run() } } }
    /// Le bouton s'éclaire à peine au survol (barre de dessin).
    var lightsOnHover = false { didSet { updateTrackingAreas() } }
    private var hovering = false {
        didSet { hover.opacity = hovering ? 1 : 0 }
    }
    private let period: Double
    private let hover = CAShapeLayer()
    /// Contour neutre toujours visible : pour les pièces de verre, pas pour les boutons.
    private let edge = CAShapeLayer()
    /// Porte le trait qui sert de masque : les couleurs défilent dessous.
    private let ring = CALayer()
    private let mask = CAShapeLayer()
    private let gradient = CAGradientLayer()
    private var observers: [(NotificationCenter, Any)] = []
    /// Place du reflet au départ de la boucle en cours, pour repartir de là où il est.
    private var loop: (start: CFTimeInterval, step: Int)?

    init(strength: Double = 0, period: Double = Nacre.spinPeriod, edge hasEdge: Bool = false, outline: @escaping Outline) {
        self.strength = strength
        self.period = period
        self.outline = outline
        super.init(frame: .zero)
        wantsLayer = true
        hover.fillColor = NSColor.white.withAlphaComponent(0.08).cgColor
        hover.opacity = 0
        edge.fillColor = nil
        edge.strokeColor = NSColor.white.withAlphaComponent(Nacre.edge).cgColor
        edge.isHidden = !hasEdge
        gradient.type = .conic
        gradient.startPoint = CGPoint(x: 0.5, y: 0.5)
        gradient.colors = RimFrames.all[RimFrames.rest]
        mask.fillColor = nil
        mask.strokeColor = NSColor.black.cgColor
        [mask, edge].forEach { $0.lineJoin = .round }
        ring.mask = mask
        ring.addSublayer(gradient)
        for sub in [hover, edge, ring] { layer?.addSublayer(sub) }
        let workspace = NSWorkspace.shared.notificationCenter
        for (center, name) in [(NotificationCenter.default, UserDefaults.didChangeNotification),
                               (workspace, NSWorkspace.accessibilityDisplayOptionsDidChangeNotification)] {
            observers.append((center, center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in self?.refresh() }))
        }
        refresh()
    }

    required init?(coder: NSCoder) { fatalError() }

    deinit { observers.forEach { $0.0.removeObserver($0.1) } }

    override var isFlipped: Bool { true }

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

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        needsLayout = true
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        needsLayout = true
        refresh()
    }

    override func layout() {
        super.layout()
        guard bounds.width > 1, bounds.height > 1 else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        let line = 1 / max(window?.backingScaleFactor ?? 2, 1)
        let path = outline(bounds, line / 2)
        for shape in [mask, edge, hover] {
            shape.path = path
            shape.lineWidth = line
            shape.contentsScale = 1 / line
        }
        ring.frame = bounds
        // Dégradé carré, tassé aux proportions de la pièce : les couleurs se répartissent aussi bien sur les
        // petits côtés que sur les grands.
        let side = max(bounds.width, bounds.height)
        gradient.bounds = CGRect(x: 0, y: 0, width: side, height: side)
        gradient.position = CGPoint(x: bounds.midX, y: bounds.midY)
        gradient.transform = CATransform3DMakeScale(bounds.width / side, bounds.height / side, 1)
        let angles = Self.angles(along: path, in: bounds, count: RimFrames.steps)
        guard let first = angles.first, let last = angles.last, abs(last - first) > 1 else { return }
        gradient.endPoint = CGPoint(x: 0.5 + cos(first) / 2, y: 0.5 + sin(first) / 2)
        gradient.locations = angles.map { NSNumber(value: min(1, max(0, ($0 - first) / (last - first)))) }
    }

    /// Direction de points pris à intervalles égaux le long du contour, vus du centre de la pièce tassée en carré.
    private static func angles(along path: CGPath, in rect: CGRect, count: Int) -> [Double] {
        var points: [CGPoint] = []
        path.flattened(threshold: 0.1).applyWithBlock { element in
            switch element.pointee.type {
            case .moveToPoint, .addLineToPoint: points.append(element.pointee.points[0])
            case .closeSubpath: if let first = points.first { points.append(first) }
            default: break
            }
        }
        guard points.count > 2 else { return [] }
        let lengths = zip(points, points.dropFirst()).map { Double(hypot($1.x - $0.x, $1.y - $0.y)) }
        let total = lengths.reduce(0, +)
        var angles: [Double] = [], index = 0, walked = 0.0
        for i in 0...count {
            let target = total * Double(i) / Double(count)
            while index < lengths.count - 1, walked + lengths[index] < target { walked += lengths[index]; index += 1 }
            let f = lengths[index] > 0 ? min(1, (target - walked) / lengths[index]) : 0
            let a = points[index], b = points[index + 1]
            let x = Double(a.x) + Double(b.x - a.x) * f, y = Double(a.y) + Double(b.y - a.y) * f
            var angle = atan2((y - Double(rect.midY)) / Double(rect.height), (x - Double(rect.midX)) / Double(rect.width))
            if let last = angles.last {
                // Angle déroulé : il ne revient pas en arrière quand on passe derrière le centre.
                while angle - last > .pi { angle -= 2 * .pi }
                while angle - last < -.pi { angle += 2 * .pi }
            }
            angles.append(angle)
        }
        // Le dégradé tourne dans un sens précis : on parcourt le contour dans ce sens-là.
        return angles[count] >= angles[0] ? angles : angles.reversed()
    }

    private func refresh() {
        let level = strength * Nacre.intensity
        ring.opacity = Float(level)
        let live = level > 0 && window != nil && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if live && gradient.animation(forKey: "loop") == nil {
            loop = nil
            run()
        } else if !live {
            gradient.removeAllAnimations()
        }
    }

    /// Un tour rapide avec un éclair bref, puis la boucle à son allure, à partir de la place actuelle du reflet.
    private func run() {
        guard strength > 0, Nacre.intensity > 0, window != nil,
              !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        let now = gradient.convertTime(CACurrentMediaTime(), from: nil), dash = 0.9
        var step = RimFrames.rest
        if let loop {
            // Pendant le tour rapide, la place est estimée : flèche maintenue, le reflet ne revient pas en arrière.
            let since = now - loop.start
            let laps = since >= 0 ? since / period : 1 - exp(-5 * (since + dash))
            step = (loop.step + Int(laps * Double(RimFrames.steps))) % RimFrames.steps
        }
        loop = (now + dash, step)
        let lap = (0...RimFrames.steps).map { RimFrames.all[(step + $0) % RimFrames.steps] }

        let steady = CAKeyframeAnimation(keyPath: "colors")
        steady.values = lap
        steady.duration = period
        steady.beginTime = now + dash
        steady.repeatCount = .infinity
        steady.preferredFrameRateRange = CAFrameRateRange(minimum: 15, maximum: 30, preferred: 30)
        gradient.add(steady, forKey: "loop")

        let quick = CAKeyframeAnimation(keyPath: "colors")
        quick.values = lap
        quick.duration = dash
        quick.beginTime = now
        // Vite d'abord ; à l'arrivée, déjà à l'allure de la boucle.
        quick.timingFunction = CAMediaTimingFunction(controlPoints: 0.1, 0.55, 0.4, Float(1 - 0.6 * dash / period))
        gradient.add(quick, forKey: "dash")

        let flash = CABasicAnimation(keyPath: "backgroundColor")
        flash.fromValue = NSColor.white.withAlphaComponent(0.45).cgColor
        flash.toValue = NSColor.clear.cgColor
        flash.duration = 0.5
        flash.timingFunction = CAMediaTimingFunction(name: .easeOut)
        ring.add(flash, forKey: "flash")
    }
}

/// Les couleurs du contour pour chaque place du reflet, calculées une fois pour toutes.
private enum RimFrames {
    static let steps = 48
    /// Place du reflet quand il ne bouge pas : en haut à gauche.
    static let rest = 3
    static let all: [[CGColor]] = (0..<steps).map { head in
        (0...steps).map { i in
            let c = Nacre.rimColor(Double((i - head + steps) % steps) / Double(steps))
            return CGColor(srgbRed: c.red, green: c.green, blue: c.blue, alpha: c.alpha)
        }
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

// MARK: - Accessibilité

extension View {
    /// Bouton réduit à une icône : la bulle d'aide, et le même nom lu par VoiceOver.
    func named(_ name: LocalizedStringKey) -> some View { help(name).accessibilityLabel(Text(name)) }

    @_disfavoredOverload
    func named(_ name: String) -> some View { help(name).accessibilityLabel(Text(verbatim: name)) }
}
