import SwiftUI
import UIKit

extension View {
    /// Carte sombre à contour neutre ; liseré irisé si elle est choisie ou en cours.
    func card(active: Bool = false, radius: CGFloat = 26, fill: Color = Nacre.card) -> some View {
        background(fill, in: .rect(cornerRadius: radius, style: .continuous))
            .overlay { RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(Nacre.edge, lineWidth: 0.5) }
            .overlay { if active { IridescentRim(radius: radius).allowsHitTesting(false).accessibilityHidden(true) } }
    }
}

/// Un bouton réduit à son icône : toute sa place répond au doigt, pas seulement le dessin.
struct IconButton: ButtonStyle {
    var width: CGFloat = 42
    var height: CGFloat = 40
    var fill = Color.clear

    func makeBody(configuration: Configuration) -> some View {
        // Un rond ne grandit pas avec le texte : son dessin non plus, au-delà de ce qu'il peut contenir.
        configuration.label.labelStyle(.iconOnly).dynamicTypeSize(...DynamicTypeSize.xLarge).frame(width: width, height: height)
            .background(fill, in: .capsule).contentShape(.rect)
            .opacity(configuration.isPressed ? 0.6 : 1)
    }
}

/// Le liseré irisé du Mac : un trait d'un pixel dont le reflet court le long du bord, à vitesse constante.
/// Dessiné et animé par Core Animation ; fixe si « Réduire les animations » est activé.
struct IridescentRim: UIViewRepresentable {
    var radius: CGFloat
    /// Un tour complet du reflet, en secondes.
    var period: Double = 6
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeUIView(context: Context) -> RimView { RimView() }

    func updateUIView(_ view: RimView, context: Context) {
        view.radius = radius
        view.period = reduceMotion ? 0 : period
    }
}

final class RimView: UIView {
    var radius: CGFloat = 0 { didSet { if radius != oldValue { setNeedsLayout() } } }
    /// 0 : reflet fixe.
    var period: Double = 0 { didSet { if period != oldValue { run() } } }
    private let gradient = CAGradientLayer()
    private let ring = CAShapeLayer()

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        gradient.type = .conic
        gradient.startPoint = CGPoint(x: 0.5, y: 0.5)
        gradient.colors = RimFrames.all[RimFrames.rest]
        ring.fillColor = nil
        ring.strokeColor = UIColor.black.cgColor
        layer.addSublayer(gradient)
        layer.mask = ring
        // iOS retire les animations quand l'app passe en arrière-plan.
        NotificationCenter.default.addObserver(self, selector: #selector(resume), name: UIApplication.willEnterForegroundNotification, object: nil)
    }

    required init?(coder: NSCoder) { fatalError() }

    @objc private func resume() { run() }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        setNeedsLayout()
        run()
    }

    private func run() {
        gradient.removeAllAnimations()
        guard period > 0, window != nil else { return }
        let lap = CAKeyframeAnimation(keyPath: "colors")
        lap.values = (0...RimFrames.steps).map { RimFrames.all[(RimFrames.rest + $0) % RimFrames.steps] }
        lap.duration = period
        lap.repeatCount = .infinity
        lap.preferredFrameRateRange = CAFrameRateRange(minimum: 15, maximum: 30, preferred: 30)
        gradient.add(lap, forKey: "loop")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.width > 1, bounds.height > 1 else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        // Un pixel d'écran sur le Mac ; ici l'écran est trois fois plus fin, deux pixels donnent le même trait.
        let line = 2 / max(traitCollection.displayScale, 1)
        let path = UIBezierPath(roundedRect: bounds.insetBy(dx: line / 2, dy: line / 2), cornerRadius: radius - line / 2).cgPath
        ring.frame = bounds
        ring.path = path
        ring.lineWidth = line
        // Dégradé carré, tassé aux proportions de la carte.
        let side = max(bounds.width, bounds.height)
        gradient.transform = CATransform3DIdentity
        gradient.bounds = CGRect(x: 0, y: 0, width: side, height: side)
        gradient.position = CGPoint(x: bounds.midX, y: bounds.midY)
        gradient.transform = CATransform3DMakeScale(bounds.width / side, bounds.height / side, 1)
        let angles = Self.angles(along: path, in: bounds, count: RimFrames.steps)
        guard let first = angles.first, let last = angles.last, abs(last - first) > 1 else { return }
        gradient.endPoint = CGPoint(x: 0.5 + cos(first) / 2, y: 0.5 + sin(first) / 2)
        gradient.locations = angles.map { NSNumber(value: min(1, max(0, ($0 - first) / (last - first)))) }
    }

    /// Direction de points pris à intervalles égaux le long du contour, vus du centre de la carte tassée en carré :
    /// le reflet avance à la même allure sur les longs côtés et dans les coins.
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
                while angle - last > .pi { angle -= 2 * .pi }
                while angle - last < -.pi { angle += 2 * .pi }
            }
            angles.append(angle)
        }
        return angles[count] >= angles[0] ? angles : angles.reversed()
    }
}

/// Les couleurs du contour pour chaque place du reflet, calculées une fois pour toutes.
private enum RimFrames {
    static let steps = 48
    /// Place du reflet quand il ne bouge pas : en haut à gauche.
    static let rest = 3
    static let all: [[CGColor]] = (0..<steps).map { head in
        (0...steps).map { color(Double(($0 - head + steps) % steps) / Double(steps)) }
    }

    /// Couleur à la distance `u` (0…1, un tour) du départ du reflet : le spectre passe dans la partie vive, puis se
    /// referme en sourdine sur le reste du contour.
    private static func color(_ u: Double) -> CGColor {
        let x = min(u * 7, 3 + u), i = min(3, Int(x)), f = x - Double(i)
        let a = Nacre.spectrum[i], b = Nacre.spectrum[(i + 1) % Nacre.spectrum.count]
        let glint = u < 0.42 ? pow(sin(.pi * u / 0.42), 1.5) : 0
        return CGColor(srgbRed: a.red + (b.red - a.red) * f, green: a.green + (b.green - a.green) * f,
                       blue: a.blue + (b.blue - a.blue) * f, alpha: 0.34 + 0.66 * glint)
    }
}
