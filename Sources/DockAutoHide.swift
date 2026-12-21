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
        Group {
            if reduceMotion {
                bar(phase: 0.25, breath: 0.5)
            } else {
                TimelineView(.animation(minimumInterval: 1.0 / 24, paused: !hidden)) { context in
                    let t = context.date.timeIntervalSinceReferenceDate
                    let live = model.hasLiveActivity
                    bar(phase: (t / (live ? 2.2 : 6)).truncatingRemainder(dividingBy: 1),
                        breath: 0.5 + 0.5 * sin(t * (live ? 3.2 : 1.1)))
                }
            }
        }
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

    private func bar(phase: Double, breath: Double) -> some View {
        let live = model.hasLiveActivity
        let strength = max(0.35, intensity)
        // Le dégradé fait deux tours du spectre et défile d'un tour : la boucle est sans couture.
        let gradient = LinearGradient(colors: Nacre.spectrumColors + Nacre.spectrumColors.dropFirst(),
                                      startPoint: UnitPoint(x: 0.5, y: -1 + phase), endPoint: UnitPoint(x: 0.5, y: 1 + phase))
        let shape = Capsule()
        return ZStack(alignment: .trailing) {
            shape.fill(gradient)
                .frame(width: 9, height: Self.height)
                .blur(radius: 7)
                .opacity((live ? 0.55 : 0.28) + 0.25 * breath)
            shape.fill(gradient)
                .overlay(shape.fill(LinearGradient(colors: [.white.opacity(0.3), .clear], startPoint: .leading, endPoint: .trailing)))
                .frame(width: 3.5, height: Self.height * (live ? 0.94 + 0.06 * breath : 1))
                .opacity(0.72 + 0.28 * breath)
        }
        .opacity(strength)
        .padding(.trailing, 2)
    }
}
