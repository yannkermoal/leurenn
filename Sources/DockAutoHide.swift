import AppKit
import SwiftUI

/// Masquage automatique du dock : il glisse hors de l'écran et ne laisse qu'une fine barre irisée au bord droit.
/// La souris sur la barre le fait revenir ; il repart peu après que la souris l'a quitté.
/// Il reste affiché tant qu'on s'en sert (notification, minuteur ouvert, moniteur, glissement de la poignée).
final class DockAutoHide: ObservableObject {
    static let shared = DockAutoHide()

    @Published private(set) var revealed = false
    private var pending: DispatchWorkItem?
    /// Délai avant de repartir, une fois la souris sortie du dock.
    static let hideDelay: TimeInterval = 0.7

    var enabled: Bool { Settings.shared.dockEnabled && Settings.shared.dockAutoHide }

    /// Le dock est-il rentré dans le bord en ce moment ?
    func isHidden(_ model: DockModel) -> Bool {
        enabled && !revealed && model.notice == nil && model.openTimer == nil && !model.presetsOpen
            && !model.monitorOpen && model.drag == 0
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
            .onHover { inside in if state.enabled { state.pointer(inside: inside) } }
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
    @State private var hovered = false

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
        // Zone de survol plus large que la barre : on l'atteint en poussant la souris contre le bord.
        .frame(width: 16, height: Self.height + 36, alignment: .trailing)
        .background(Color.black.opacity(0.012))
        .contentShape(Rectangle())
        .onHover { inside in
            hovered = inside
            if inside { state.pointer(inside: true) }
        }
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
                .frame(width: hovered ? 5 : 3.5, height: Self.height * (live ? 0.94 + 0.06 * breath : 1))
                .opacity(0.72 + 0.28 * breath)
        }
        .opacity(strength)
        .padding(.trailing, 2)
    }
}
