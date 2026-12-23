import AppKit
import SwiftUI

/// Masquage automatique du dock (activé par défaut) : il glisse hors de l'écran et ne laisse qu'une fine barre
/// irisée au bord droit. La souris contre ce bord le fait revenir ; il repart peu après qu'elle l'a quitté.
/// Il reste affiché tant qu'on s'en sert (notification, minuteur ouvert, moniteur, glissement de la poignée).
final class DockAutoHide: ObservableObject {
    static let shared = DockAutoHide()

    @Published private(set) var revealed = false
    private var pending: DispatchWorkItem?
    private var timer: Timer?
    private var inside = false
    private var edgeTicks = 0
    /// Taille de la colonne du dock, mesurée par la vue : sert à savoir si la souris est dessus.
    var columnSize = CGSize(width: DockController.railWidth + DockController.edgeMargin, height: 320)
    /// Délai avant de repartir, une fois la souris sortie du dock.
    static let hideDelay: TimeInterval = 0.7
    /// Largeur de la bande, contre le bord droit, où la souris fait revenir le dock.
    static let edgeWidth: CGFloat = 6

    var enabled: Bool { Settings.shared.dockEnabled && Settings.shared.dockAutoHide }

    /// Le dock est-il rentré dans le bord en ce moment ?
    func isHidden(_ model: DockModel) -> Bool {
        enabled && !revealed && model.notice == nil && model.openTimer == nil && !model.presetsOpen
            && !model.monitorOpen && model.drag == 0
    }

    /// Suit la souris tant que le masquage est actif. SwiftUI ne signale le survol que dans une app active, et
    /// Touch Present ne l'est presque jamais : on lit donc la position de la souris nous-mêmes.
    func sync() {
        if enabled {
            guard timer == nil else { return }
            let timer = Timer(timeInterval: 0.08, repeats: true) { [weak self] _ in self?.poll() }
            RunLoop.main.add(timer, forMode: .common)
            self.timer = timer
            peek()
        } else {
            timer?.invalidate()
            timer = nil
            pending?.cancel()
            pending = nil
            inside = false
            edgeTicks = 0
            if revealed { revealed = false }
        }
    }

    /// Le dock se montre un instant (au lancement, à l'activation du réglage) pour qu'on voie où il se range.
    func peek(for duration: TimeInterval = 2.4) {
        pending?.cancel()
        if !revealed { withAnimation(Self.spring) { revealed = true } }
        let work = DispatchWorkItem { [weak self] in
            guard let self, !self.inside else { return }
            withAnimation(Self.spring) { self.revealed = false }
        }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + duration, execute: work)
    }

    private func poll() {
        guard let frame = DockController.shared.panelFrame else { return }
        let model = DockController.shared.model
        let now = Self.contains(NSEvent.mouseLocation, panel: frame, offset: model.offset + model.drag,
                                column: columnSize, shown: !isHidden(model))
        // Masqué : la souris doit rester contre le bord le temps de deux lectures (pas de retour par accident).
        if now, isHidden(model) {
            edgeTicks += 1
            if edgeTicks < 2 { return }
        } else {
            edgeTicks = 0
        }
        guard now != inside else { return }
        inside = now
        pointer(inside: now)
    }

    /// La souris est-elle sur le dock ? Affiché : sur la colonne, avec un peu de marge. Masqué : contre le bord
    /// droit de l'écran, à la hauteur du dock.
    static func contains(_ mouse: NSPoint, panel: NSRect, offset: CGFloat, column: CGSize, shown: Bool) -> Bool {
        // Le dock est centré sur la hauteur du panneau ; son décalage est compté vers le bas.
        let centerY = panel.midY - offset
        let half = max(column.height / 2, DockEdgeBar.height / 2 + 18)
        guard mouse.x <= panel.maxX + 2 else { return false }
        if shown {
            return mouse.x >= panel.maxX - column.width - 18 && abs(mouse.y - centerY) <= half + 18
        }
        return mouse.x >= panel.maxX - edgeWidth && abs(mouse.y - centerY) <= half
    }

    /// La souris entre sur la barre ou le dock, ou en sort.
    func pointer(inside: Bool) {
        pending?.cancel()
        pending = nil
        if inside {
            if !revealed { withAnimation(Self.spring) { revealed = true } }
            return
        }
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            withAnimation(Self.spring) { self.revealed = false }
        }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.hideDelay, execute: work)
    }

    static let spring = Animation.spring(response: 0.42, dampingFraction: 0.84)
}

/// À poser sur la colonne du dock : elle glisse hors de l'écran quand le dock est masqué.
struct DockAutoHiding: ViewModifier {
    @ObservedObject var model: DockModel
    @ObservedObject private var state = DockAutoHide.shared

    func body(content: Content) -> some View {
        let hidden = state.isHidden(model)
        content
            .background(GeometryReader { geo in
                Color.clear
                    .onAppear { state.columnSize = geo.size }
                    .onChange(of: geo.size) { state.columnSize = $0 }
            })
            .offset(x: hidden ? DockController.railWidth + DockController.edgeMargin + 30 : 0)
            .opacity(hidden ? 0 : 1)
            .allowsHitTesting(!hidden)
            .animation(DockAutoHide.spring, value: hidden)
            // Les jauges du dock ne se mesurent que lorsqu'on les voit.
            .onAppear { measure(!hidden) }
            .onChange(of: hidden || !Settings.shared.dockEnabled) { measure(!$0) }
            .onDisappear { measure(false) }
    }

    private func measure(_ on: Bool) {
        if on { SystemMonitor.shared.start("dock", every: 3) } else { SystemMonitor.shared.stop("dock") }
    }
}

/// La barre irisée au bord droit : seule trace du dock quand il est masqué. Le spectre y coule lentement,
/// plus vite et plus vif quand quelque chose est en cours (enregistrement, minuteur, concentration, dictée).
struct DockEdgeBar: View {
    @ObservedObject var model: DockModel
    @ObservedObject private var state = DockAutoHide.shared
    @AppStorage(Nacre.intensityKey) private var intensity: Double = 1
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static let height: CGFloat = 112

    var body: some View {
        let hidden = state.isHidden(model)
        EdgeGlow(live: model.hasLiveActivity, moving: hidden && !reduceMotion, still: reduceMotion, strength: max(0.35, intensity))
            .frame(width: EdgeGlowView.size.width, height: EdgeGlowView.size.height)
            .allowsHitTesting(false)
        // Un clic sur la barre fait aussi revenir le dock (le survol est suivi par `DockAutoHide.poll`).
        .frame(width: 16, height: Self.height + 36, alignment: .trailing)
        .background(Color.black.opacity(0.012))
        .contentShape(Rectangle())
        .onTapGesture { state.pointer(inside: true) }
        .opacity(hidden ? 1 : 0)
        .allowsHitTesting(hidden)
        .animation(.easeOut(duration: 0.25), value: hidden)
        .accessibilityLabel(Text("Afficher le dock"))
    }
}

/// Le dessin de la barre, animé par macOS (Core Animation) : l'app ne redessine rien, elle ne consomme donc
/// presque rien alors que la barre est à l'écran toute la journée.
private struct EdgeGlow: NSViewRepresentable {
    let live: Bool, moving: Bool, still: Bool
    let strength: Double

    func makeNSView(context: Context) -> EdgeGlowView { EdgeGlowView() }
    func updateNSView(_ view: EdgeGlowView, context: Context) { view.show(live: live, moving: moving, still: still, strength: strength) }
}

final class EdgeGlowView: NSView {
    /// Débord du halo autour de la barre.
    private static let margin: CGFloat = 24
    private static let blur: CGFloat = 7
    static let size = CGSize(width: 9 + 2 * margin, height: DockEdgeBar.height + 2 * margin)

    private let root = CALayer(), halo = CALayer(), stick = CALayer()
    private let haloColors = EdgeGlowView.spectrum(), stickColors = EdgeGlowView.spectrum()
    private var live: Bool?, moving = true

    override init(frame: NSRect) {
        super.init(frame: frame)
        let height = DockEdgeBar.height, margin = Self.margin, right = Self.size.width - 2
        layer = root
        wantsLayer = true
        // Le halo : les couleurs vues à travers une capsule floue.
        halo.frame = CGRect(x: right - 9 - margin, y: 0, width: 9 + 2 * margin, height: height + 2 * margin)
        let mask = CALayer()
        mask.frame = halo.bounds
        mask.contents = Self.softCapsule(CGSize(width: 9, height: height))
        halo.mask = mask
        haloColors.bounds.size.width = halo.bounds.width
        halo.addSublayer(haloColors)
        // La barre elle-même, avec son reflet à gauche.
        stick.frame = CGRect(x: right - 3.5, y: margin, width: 3.5, height: height)
        stick.cornerRadius = 1.75
        stick.masksToBounds = true
        stickColors.bounds.size.width = 3.5
        stick.addSublayer(stickColors)
        let shine = CAGradientLayer()
        shine.colors = [NSColor.white.withAlphaComponent(0.3).cgColor, NSColor.white.withAlphaComponent(0).cgColor]
        shine.startPoint = CGPoint(x: 0, y: 0.5)
        shine.endPoint = CGPoint(x: 1, y: 0.5)
        shine.frame = stick.bounds
        stick.addSublayer(shine)
        root.addSublayer(halo)
        root.addSublayer(stick)
    }

    required init?(coder: NSCoder) { nil }

    /// L'origine en haut, comme dans le dessin de la barre : les couleurs descendent.
    override var isFlipped: Bool { true }

    /// La vue ne prend pas les clics : ils vont à la barre, qui fait revenir le dock.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard window != nil, let live else { return }
        animate(live: live)
    }

    /// `moving` : la barre est visible. Dock sorti, l'animation est figée où elle en est. `still` : mouvement réduit.
    func show(live: Bool, moving: Bool, still: Bool, strength: Double) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        root.opacity = Float(strength)
        if still {
            self.live = nil
            [haloColors, stickColors, halo, stick].forEach { $0.removeAllAnimations() }
            place(live: live, phase: 0.25, breath: 0.5)
        } else if self.live != live {
            self.live = live
            animate(live: live)
        }
        CATransaction.commit()
        run(moving || still)
    }

    private func run(_ on: Bool) {
        guard on != moving else { return }
        moving = on
        if on {
            let paused = root.timeOffset
            root.speed = 1
            root.timeOffset = 0
            root.beginTime = 0
            root.beginTime = root.convertTime(CACurrentMediaTime(), from: nil) - paused
        } else {
            root.timeOffset = root.convertTime(CACurrentMediaTime(), from: nil)
            root.speed = 0
        }
    }

    private static func haloOpacity(_ live: Bool, _ breath: Double) -> Double { (live ? 0.55 : 0.28) + 0.25 * breath }
    private static func stickOpacity(_ breath: Double) -> Double { 0.72 + 0.28 * breath }
    private static func stickScale(_ live: Bool, _ breath: Double) -> Double { live ? 0.94 + 0.06 * breath : 1 }
    /// Les couleurs descendent d'un tour de spectre par cycle : la boucle est sans couture.
    private static func top(_ phase: Double) -> CGFloat { (phase - 2) * DockEdgeBar.height }

    private func place(live: Bool, phase: Double, breath: Double) {
        haloColors.position = CGPoint(x: 0, y: Self.margin + Self.top(phase))
        stickColors.position = CGPoint(x: 0, y: Self.top(phase))
        halo.opacity = Float(Self.haloOpacity(live, breath))
        stick.opacity = Float(Self.stickOpacity(breath))
        stick.transform = CATransform3DMakeScale(1, Self.stickScale(live, breath), 1)
    }

    private func animate(live: Bool) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        place(live: live, phase: 0, breath: 0)
        let turn = live ? 2.2 : 6.0, breath = Double.pi / (live ? 3.2 : 1.1)
        for (layer, offset) in [(haloColors, Self.margin), (stickColors, 0)] {
            add(to: layer, "position.y", from: offset + Self.top(0), to: offset + Self.top(1), duration: turn)
        }
        add(to: halo, "opacity", from: Self.haloOpacity(live, 0), to: Self.haloOpacity(live, 1), duration: breath, breathing: true)
        add(to: stick, "opacity", from: Self.stickOpacity(0), to: Self.stickOpacity(1), duration: breath, breathing: true)
        stick.removeAnimation(forKey: "transform.scale.y")
        if live { add(to: stick, "transform.scale.y", from: Self.stickScale(true, 0), to: Self.stickScale(true, 1), duration: breath, breathing: true) }
        CATransaction.commit()
    }

    private func add(to layer: CALayer, _ key: String, from: Double, to: Double, duration: Double, breathing: Bool = false) {
        let animation = CABasicAnimation(keyPath: key)
        animation.fromValue = from
        animation.toValue = to
        animation.duration = duration
        animation.repeatCount = .infinity
        animation.isRemovedOnCompletion = false
        animation.autoreverses = breathing
        // Va-et-vient en sinus, comme une respiration ; le défilé des couleurs est régulier.
        animation.timingFunction = breathing ? CAMediaTimingFunction(controlPoints: 0.37, 0, 0.63, 1) : CAMediaTimingFunction(name: .linear)
        animation.preferredFrameRateRange = CAFrameRateRange(minimum: 10, maximum: 30, preferred: 24)
        layer.add(animation, forKey: key)
    }

    /// Quatre tours du spectre, de haut en bas.
    private static func spectrum() -> CAGradientLayer {
        let layer = CAGradientLayer()
        let turn = Nacre.spectrum.map(\.cgColor)
        layer.colors = turn + turn + turn + turn + [turn[0]]
        layer.startPoint = CGPoint(x: 0.5, y: 0)
        layer.endPoint = CGPoint(x: 0.5, y: 1)
        layer.anchorPoint = .zero
        layer.bounds = CGRect(x: 0, y: 0, width: 1, height: 4 * DockEdgeBar.height)
        return layer
    }

    /// Une capsule blanche floutée : l'ombre d'une capsule dessinée hors du cadre.
    private static func softCapsule(_ capsule: CGSize) -> CGImage? {
        let width = Int(capsule.width + 2 * margin), height = Int(capsule.height + 2 * margin)
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        let away = CGFloat(width) * 2
        context.setShadow(offset: CGSize(width: away, height: 0), blur: 2 * blur, color: .white)
        context.setFillColor(.white)
        let rect = CGRect(x: margin - away, y: margin, width: capsule.width, height: capsule.height)
        context.addPath(CGPath(roundedRect: rect, cornerWidth: capsule.width / 2, cornerHeight: capsule.width / 2, transform: nil))
        context.fillPath()
        return context.makeImage()
    }
}
