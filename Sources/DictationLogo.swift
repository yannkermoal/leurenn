import SwiftUI

/// Logo affiché en bas de l'écran pendant la dictée, au choix dans Réglages › Dictée.
enum DictationLogo: String, CaseIterable, Identifiable {
    case echo, pearl, thread, drop, core, crown, ring

    var id: String { rawValue }
    static var current: DictationLogo { DictationLogo(rawValue: Settings.shared.dictationLogo) ?? .echo }

    var title: String {
        switch self {
        case .echo: return String(localized: "Écho")
        case .pearl: return String(localized: "Perle noire")
        case .thread: return String(localized: "Fil vivant")
        case .drop: return String(localized: "Goutte")
        case .core: return String(localized: "Cœur d'anneau")
        case .crown: return String(localized: "Couronne")
        case .ring: return String(localized: "Anneau")
        }
    }

    var detail: String {
        switch self {
        case .echo: return String(localized: "Une perle ; des fils s'en détachent quand vous parlez.")
        case .pearl: return String(localized: "Verre noir, filet fin et traits de voix.")
        case .thread: return String(localized: "Un seul fil irisé ondule autour de la perle.")
        case .drop: return String(localized: "Le verre lui-même se déforme avec la voix.")
        case .core: return String(localized: "Trois fils vivent à l'intérieur de la perle.")
        case .crown: return String(localized: "Les traits de voix, rangés en cercle.")
        case .ring: return String(localized: "Trois fils nus, que la voix fait onduler.")
        }
    }
}

/// Le logo à un instant donné. `level` : volume de la voix (0 à 1) ; `busy` : transcription en cours.
struct DictationLogoView: View {
    let logo: DictationLogo
    let time: Double
    let level: Double
    var busy = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Group {
            switch logo {
            case .echo: echo
            case .pearl: pearl
            case .thread: thread
            case .drop: drop
            case .core: core
            case .crown: crown
            case .ring: ring
            }
        }
        .frame(width: 72, height: 72)
        .scaleEffect(scale)
    }

    // MARK: Mouvement

    /// Les ornements ne tournent pas si « Réduire les animations » est activé ; le volume de la voix se voit toujours.
    private var spin: Double { reduceMotion ? 0 : time }
    private var phase: Double { spin * (busy ? 6 : 1.8) }

    private var scale: Double {
        let growth: Double
        switch logo {
        case .echo, .ring: growth = 0
        case .thread: growth = 0.06
        case .drop: growth = 0.08
        case .pearl, .core, .crown: growth = 0.12
        }
        return busy ? 0.97 + 0.02 * sin(time * 5) : 1 + level * growth + 0.012 * sin(time * 2.4)
    }

    // MARK: Pièces

    private static let smoke = Color(red: 0.055, green: 0.055, blue: 0.075)

    /// Verre noir : fond fumé, reflet doux en haut, ombre portée.
    private func glass<S: Shape>(_ shape: S) -> some View {
        shape.fill(Self.smoke.opacity(0.9))
            .overlay(shape.fill(LinearGradient(colors: [.white.opacity(0.13), .clear], startPoint: .top, endPoint: .center)))
            .shadow(color: .black.opacity(0.4), radius: 7, y: 3)
    }

    /// Les couleurs de la nacre, selon le réglage « Irisation » (à zéro : blanc).
    private func iris(_ offset: Double = 0) -> AngularGradient {
        let strength = Nacre.intensity
        return AngularGradient(colors: strength > 0 ? Nacre.spectrumColors.map { $0.opacity(0.45 + 0.55 * strength) } : [.white.opacity(0.7)],
                               center: .center, angle: .radians(spin * (busy ? 4 : 0.8) + offset))
    }

    /// Filet d'un point : presque blanc, avec un reflet coloré qui court le long du bord.
    private func rim(_ strength: Double = 1) -> some View {
        let colors = Nacre.spectrumColors
        return ZStack {
            Circle().strokeBorder(.white.opacity(0.18), lineWidth: 0.75)
            Circle().strokeBorder(AngularGradient(stops: [
                .init(color: .clear, location: 0), .init(color: colors[0], location: 0.16), .init(color: colors[1], location: 0.3),
                .init(color: colors[2], location: 0.44), .init(color: colors[3].opacity(0.8), location: 0.56), .init(color: .clear, location: 0.72),
                .init(color: .clear, location: 1)], center: .center, angle: .radians(spin * (busy ? 5 : 1.1))), lineWidth: 1)
                .opacity((0.6 + 0.4 * level) * strength * Nacre.intensity)
        }
    }

    /// Cinq traits blancs qui suivent la voix ; une vague pendant la transcription.
    private var bars: some View {
        HStack(spacing: 2.6) {
            ForEach(0..<5, id: \.self) { i in
                let height = busy ? 4 + 5 * (0.5 + 0.5 * sin(time * 7 - Double(i) * 0.9))
                    : 3 + (3 + 17 * level) * [0.45, 0.8, 1, 0.7, 0.4][i] * (0.62 + 0.38 * sin(time * 9 + Double(i) * 1.7))
                Capsule().fill(.white.opacity(0.92)).frame(width: 2, height: height)
            }
        }
    }

    /// Un des trois fils : chacun a son nombre de vagues, et celui du milieu tourne dans l'autre sens.
    private func strand(_ k: Int, radius: Double, amplitude: Double, width: Double) -> some View {
        WavyCircle(radius: radius, amplitude: amplitude, lobes: Double(3 + k), phase: phase * (k == 1 ? -1 : 1) + Double(k) * 2)
            .stroke(iris(Double(k)), lineWidth: width)
    }

    // MARK: Logos

    private var pearl: some View {
        ZStack { glass(Circle()); bars; rim() }.frame(width: 44, height: 44)
    }

    private var thread: some View {
        ZStack {
            glass(Circle()).frame(width: 42, height: 42)
            Circle().strokeBorder(.white.opacity(0.14), lineWidth: 0.75).frame(width: 42, height: 42)
            bars
            WavyCircle(radius: 22.5 + 2 * level, amplitude: busy ? 0.7 : 0.25 + 1.9 * level, lobes: 4, phase: phase).stroke(iris(), lineWidth: 1.1)
        }
    }

    private var echo: some View {
        let out = busy ? 0.5 : level
        return ZStack {
            glass(Circle()).frame(width: 42, height: 42)
            bars
            ForEach(0..<3, id: \.self) { k in
                strand(k, radius: 21 + Double(k) * 3.4 * out, amplitude: (busy ? 0.5 : 1.5 * level) * (0.5 + Double(k) * 0.4), width: [1.1, 0.8, 0.6][k])
                    .opacity(k == 0 ? 0.95 : min(1, out * 1.7) * [1, 0.75, 0.5][k])
            }
        }
    }

    private var drop: some View {
        let shape = WavyCircle(radius: 22, amplitude: busy ? 0.7 : 0.25 + 2.2 * level, lobes: 3, phase: phase)
        return ZStack {
            glass(shape)
            bars
            shape.stroke(.white.opacity(0.16), lineWidth: 0.75)
            shape.stroke(iris(), lineWidth: 1).opacity(0.85)
        }
    }

    private var core: some View {
        ZStack {
            glass(Circle())
            ForEach(0..<3, id: \.self) { k in
                strand(k, radius: 10.5 + 1.5 * level, amplitude: (busy ? 0.9 : 0.3 + 2.6 * level) * [1, 0.8, 0.6][k], width: [1.3, 0.8, 0.6][k])
            }
            rim(0.45)
        }
        .frame(width: 44, height: 44)
    }

    private var crown: some View {
        ZStack {
            glass(Circle())
            rim(0.7)
            iris().mask(ZStack {
                ForEach(0..<28, id: \.self) { i in
                    let angle = Double(i) / 28 * 2 * .pi
                    let height = busy ? 2 + 3.5 * pow(0.5 + 0.5 * cos(angle - time * 5), 4)
                        : 1.8 + 8 * level * (0.45 + 0.55 * abs(sin(angle * 2.5 + time * 4) * cos(angle * 1.5 - time * 2.6)))
                    Capsule().frame(width: 1.4, height: height).offset(y: height / 2 - 17.5).rotationEffect(.radians(angle))
                }
            }.frame(width: 44, height: 44))
        }
        .frame(width: 44, height: 44)
    }

    private var ring: some View {
        ZStack {
            Circle().fill(Self.smoke.opacity(0.88)).frame(width: 41, height: 41).blur(radius: 1.5).shadow(color: .black.opacity(0.3), radius: 5, y: 2)
            ForEach(0..<3, id: \.self) { k in
                strand(k, radius: 19, amplitude: (busy ? 1.3 : 0.5 + 4.6 * level) * [1, 0.8, 0.6][k] * 0.8, width: [1.4, 0.9, 0.7][k])
            }
        }
    }
}

/// Un cercle dont le bord ondule.
private struct WavyCircle: Shape {
    let radius: Double
    let amplitude: Double
    let lobes: Double
    let phase: Double

    func path(in rect: CGRect) -> Path {
        var path = Path()
        for degree in stride(from: 0.0, to: 360, by: 3) {
            let angle = degree * .pi / 180
            let r = radius + amplitude * (sin(angle * lobes + phase) + 0.45 * sin(angle * (lobes - 1) - phase * 0.7))
            let point = CGPoint(x: rect.midX + r * cos(angle), y: rect.midY + r * sin(angle))
            degree == 0 ? path.move(to: point) : path.addLine(to: point)
        }
        path.closeSubpath()
        return path
    }
}

/// Volume adouci d'une image à l'autre : il monte vite et redescend plus lentement, comme une aiguille.
final class VoiceLevel {
    private var value = 0.0
    private var last: Double?

    func next(_ target: Double, at time: Double) -> Double {
        let elapsed = min(0.1, max(0, time - (last ?? time)))
        last = time
        value += (target - value) * (1 - exp(-elapsed / (target > value ? 0.05 : 0.14)))
        return value
    }
}

/// Choix du logo : les vignettes montrent la voix en direct sur celle qui est choisie ou survolée.
struct DictationLogoPicker: View {
    @Binding var selection: String
    @ViewState private var hovered: DictationLogo?
    /// Fenêtre des réglages fermée ou couverte : l'aperçu s'arrête, il use sinon du processeur sans être vu.
    @ViewState private var visible = true

    var body: some View {
        let chosen = DictationLogo(rawValue: selection) ?? .echo
        VStack(alignment: .leading, spacing: 10) {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 104), spacing: 10)], spacing: 10) {
                ForEach(DictationLogo.allCases) { logo in
                    Button { selection = logo.rawValue } label: { tile(logo, chosen: logo == chosen) }
                        .buttonStyle(.plain)
                        .onHover { inside in
                            if inside { hovered = logo } else if hovered == logo { hovered = nil }
                        }
                        .help(logo.detail)
                        .accessibilityLabel(logo.title)
                        .accessibilityAddTraits(logo == chosen ? .isSelected : [])
                }
            }
            Text((hovered ?? chosen).detail).font(.system(size: 11)).foregroundStyle(.secondary)
        }
        .padding(.vertical, 4)
        .background(WindowVisibility(visible: $visible))
    }

    private func tile(_ logo: DictationLogo, chosen: Bool) -> some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        return VStack(spacing: 2) {
            TimelineView(.animation(minimumInterval: 1 / 30, paused: !visible || (!chosen && hovered != logo))) { timeline in
                let time = timeline.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 3600)
                let live = chosen || hovered == logo
                DictationLogoView(logo: logo, time: live ? time : 2.1, level: live ? Self.voice(time) : 0.4)
            }
            Text(logo.title).font(.system(size: 11, weight: chosen ? .semibold : .regular)).lineLimit(1)
        }
        .frame(maxWidth: .infinity)
        .padding(.bottom, 9).padding(.top, 3)
        .background(shape.fill(.white.opacity(chosen ? 0.12 : 0.05)))
        .overlay { if chosen { IridescentRim(shape: shape) } }
        .contentShape(shape)
    }

    /// Une voix imaginaire, pour l'aperçu : des mots, puis des silences.
    static func voice(_ time: Double) -> Double { max(0, sin(time * 2.3)) * (0.55 + 0.45 * abs(sin(time * 8.5))) * 0.85 }
}

/// Suit la fenêtre qui contient la vue : `visible` devient faux quand elle est fermée ou entièrement couverte.
struct WindowVisibility: NSViewRepresentable {
    @Binding var visible: Bool

    func makeNSView(context: Context) -> Watcher { Watcher() }
    func updateNSView(_ view: Watcher, context: Context) {
        view.changed = { now in if visible != now { visible = now } }
    }

    final class Watcher: NSView {
        var changed: ((Bool) -> Void)?
        private var observer: Any?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let observer { NotificationCenter.default.removeObserver(observer) }
            observer = nil
            guard let window else { return }
            observer = NotificationCenter.default.addObserver(forName: NSWindow.didChangeOcclusionStateNotification,
                                                              object: window, queue: .main) { [weak self] _ in self?.report() }
            DispatchQueue.main.async { [weak self] in self?.report() }
        }

        private func report() {
            guard let window else { return }
            changed?(window.occlusionState.contains(.visible))
        }

        deinit { if let observer { NotificationCenter.default.removeObserver(observer) } }
    }
}
