import AppKit
import ApplicationServices
import SwiftUI

/// Gestion des fenêtres au clavier : moitiés, tiers, quarts, plein écran, centrer, écran suivant, revenir.
/// Agit sur la fenêtre active de l'app au premier plan, par l'API d'accessibilité (autorisation « Accessibilité »).
/// Raccourcis : ⌃⌥← → ↑ ↓ (moitiés), ⌃⌥↩ (plein écran), ⌃⌥⌫ (revenir), ou le lanceur (« Fenêtre : … »).
enum WindowAction: String, CaseIterable {
    case leftHalf, rightHalf, topHalf, bottomHalf
    case leftThird, centerThird, rightThird, leftTwoThirds, rightTwoThirds
    case topLeft, topRight, bottomLeft, bottomRight
    case maximize, almostMaximize, center, nextDisplay, restore

    var title: String {
        switch self {
        case .leftHalf: return String(localized: "Moitié gauche")
        case .rightHalf: return String(localized: "Moitié droite")
        case .topHalf: return String(localized: "Moitié haute")
        case .bottomHalf: return String(localized: "Moitié basse")
        case .leftThird: return String(localized: "Tiers gauche")
        case .centerThird: return String(localized: "Tiers central")
        case .rightThird: return String(localized: "Tiers droit")
        case .leftTwoThirds: return String(localized: "Deux tiers à gauche")
        case .rightTwoThirds: return String(localized: "Deux tiers à droite")
        case .topLeft: return String(localized: "Quart en haut à gauche")
        case .topRight: return String(localized: "Quart en haut à droite")
        case .bottomLeft: return String(localized: "Quart en bas à gauche")
        case .bottomRight: return String(localized: "Quart en bas à droite")
        case .maximize: return String(localized: "Plein écran")
        case .almostMaximize: return String(localized: "Presque plein écran")
        case .center: return String(localized: "Centrer")
        case .nextDisplay: return String(localized: "Écran suivant")
        case .restore: return String(localized: "Taille d'avant")
        }
    }

    var symbol: String {
        switch self {
        case .leftHalf: return "rectangle.lefthalf.filled"
        case .rightHalf: return "rectangle.righthalf.filled"
        case .topHalf: return "rectangle.tophalf.filled"
        case .bottomHalf: return "rectangle.bottomhalf.filled"
        case .leftThird, .leftTwoThirds: return "rectangle.leadingthird.inset.filled"
        case .centerThird: return "rectangle.center.inset.filled"
        case .rightThird, .rightTwoThirds: return "rectangle.trailingthird.inset.filled"
        case .topLeft: return "rectangle.inset.topleft.filled"
        case .topRight: return "rectangle.inset.topright.filled"
        case .bottomLeft: return "rectangle.inset.bottomleft.filled"
        case .bottomRight: return "rectangle.inset.bottomright.filled"
        case .maximize: return "rectangle.inset.filled"
        case .almostMaximize: return "rectangle.center.inset.filled"
        case .center: return "rectangle.center.inset.filled"
        case .nextDisplay: return "rectangle.on.rectangle"
        case .restore: return "arrow.uturn.backward.square"
        }
    }

    var shortcut: String? {
        switch self {
        case .leftHalf: return "⌃⌥←"
        case .rightHalf: return "⌃⌥→"
        case .topHalf: return "⌃⌥↑"
        case .bottomHalf: return "⌃⌥↓"
        case .maximize: return "⌃⌥↩"
        case .restore: return "⌃⌥⌫"
        default: return nil
        }
    }

    /// Cadre visé dans `visible` (coordonnées de l'écran, origine en bas à gauche).
    func frame(in visible: CGRect, current: CGRect) -> CGRect {
        let v = visible
        let w = v.width, h = v.height
        switch self {
        case .leftHalf: return CGRect(x: v.minX, y: v.minY, width: w / 2, height: h)
        case .rightHalf: return CGRect(x: v.minX + w / 2, y: v.minY, width: w / 2, height: h)
        case .topHalf: return CGRect(x: v.minX, y: v.minY + h / 2, width: w, height: h / 2)
        case .bottomHalf: return CGRect(x: v.minX, y: v.minY, width: w, height: h / 2)
        case .leftThird: return CGRect(x: v.minX, y: v.minY, width: w / 3, height: h)
        case .centerThird: return CGRect(x: v.minX + w / 3, y: v.minY, width: w / 3, height: h)
        case .rightThird: return CGRect(x: v.minX + 2 * w / 3, y: v.minY, width: w / 3, height: h)
        case .leftTwoThirds: return CGRect(x: v.minX, y: v.minY, width: 2 * w / 3, height: h)
        case .rightTwoThirds: return CGRect(x: v.minX + w / 3, y: v.minY, width: 2 * w / 3, height: h)
        case .topLeft: return CGRect(x: v.minX, y: v.minY + h / 2, width: w / 2, height: h / 2)
        case .topRight: return CGRect(x: v.minX + w / 2, y: v.minY + h / 2, width: w / 2, height: h / 2)
        case .bottomLeft: return CGRect(x: v.minX, y: v.minY, width: w / 2, height: h / 2)
        case .bottomRight: return CGRect(x: v.minX + w / 2, y: v.minY, width: w / 2, height: h / 2)
        case .maximize: return v
        case .almostMaximize: return v.insetBy(dx: w * 0.05, dy: h * 0.05)
        case .center, .nextDisplay, .restore:
            let size = CGSize(width: min(current.width, w), height: min(current.height, h))
            return CGRect(x: v.midX - size.width / 2, y: v.midY - size.height / 2, width: size.width, height: size.height)
        }
    }
}

enum WindowManager {
    /// Cadres d'avant, pour « Taille d'avant » (par fenêtre).
    private static var previous: [CFHashCode: CGRect] = [:]

    static var launcherItems: [LauncherItem] {
        WindowAction.allCases.map { action in
            LauncherItem(id: "win:" + action.rawValue, title: String(localized: "Fenêtre : \(action.title.lowercased())"),
                         subtitle: String(localized: "Fenêtre au premier plan"), kind: String(localized: "Fenêtre"), icon: .symbol(action.symbol, .teal),
                         keywords: ["fenêtre", "window", "ranger", "aligner", "écran", "snap", "rectangle"],
                         accessory: action.shortcut) {
                // Le lanceur se ferme d'abord : l'app d'avant reprend le premier plan.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { perform(action) }
            }
        }
    }

    static func registerShortcuts() {
        let hk = HotKeyCenter.shared
        let keys: [(Int, WindowAction)] = [(123, .leftHalf), (124, .rightHalf), (126, .topHalf), (125, .bottomHalf),
                                           (36, .maximize), (51, .restore)]
        for (code, action) in keys { hk.register(keyCode: code) { perform(action) } }
    }

    static func perform(_ action: WindowAction) {
        guard AXIsProcessTrusted() else {
            let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
            _ = AXIsProcessTrustedWithOptions(options)
            Toast.show(icon: "macwindow", title: String(localized: "Ranger les fenêtres"),
                       message: String(localized: "Autorisez Touch Present dans Réglages Système › Confidentialité et sécurité › Accessibilité."),
                       autoHide: 6)
            return
        }
        guard let app = NSWorkspace.shared.frontmostApplication,
              app.processIdentifier != ProcessInfo.processInfo.processIdentifier,
              let window = focusedWindow(of: app.processIdentifier), let current = frame(of: window) else {
            NSSound.beep()
            return
        }
        let key = CFHash(window)
        let screens = NSScreen.screens
        let currentScreen = screens.max { $0.frame.intersection(current).area < $1.frame.intersection(current).area } ?? NSScreen.main
        guard var screen = currentScreen else { return }
        var target: CGRect
        switch action {
        case .restore:
            guard let saved = previous[key] else { NSSound.beep(); return }
            target = saved
        case .nextDisplay:
            guard screens.count > 1, let i = screens.firstIndex(of: screen) else { NSSound.beep(); return }
            screen = screens[(i + 1) % screens.count]
            target = action.frame(in: screen.visibleFrame, current: current)
        default:
            target = action.frame(in: screen.visibleFrame, current: current)
        }
        if action != .restore { previous[key] = current }
        setFrame(target.integral, of: window)
    }

    // MARK: Accessibilité

    private static func focusedWindow(of pid: pid_t) -> AXUIElement? {
        let app = AXUIElementCreateApplication(pid)
        var value: CFTypeRef?
        if AXUIElementCopyAttributeValue(app, kAXFocusedWindowAttribute as CFString, &value) == .success, let value {
            return (value as! AXUIElement)
        }
        if AXUIElementCopyAttributeValue(app, kAXMainWindowAttribute as CFString, &value) == .success, let value {
            return (value as! AXUIElement)
        }
        return nil
    }

    /// Cadre de la fenêtre en coordonnées Cocoa (origine en bas à gauche de l'écran principal).
    private static func frame(of window: AXUIElement) -> CGRect? {
        var posValue: CFTypeRef?, sizeValue: CFTypeRef?
        guard AXUIElementCopyAttributeValue(window, kAXPositionAttribute as CFString, &posValue) == .success,
              AXUIElementCopyAttributeValue(window, kAXSizeAttribute as CFString, &sizeValue) == .success,
              let posValue, let sizeValue else { return nil }
        var point = CGPoint.zero, size = CGSize.zero
        AXValueGetValue(posValue as! AXValue, .cgPoint, &point)
        AXValueGetValue(sizeValue as! AXValue, .cgSize, &size)
        return toCocoa(CGRect(origin: point, size: size))
    }

    private static func setFrame(_ rect: CGRect, of window: AXUIElement) {
        let ax = toAX(rect)
        var point = ax.origin, size = ax.size
        guard let pos = AXValueCreate(.cgPoint, &point), let sz = AXValueCreate(.cgSize, &size) else { return }
        // Position, taille, puis position encore : certaines apps limitent la taille selon la place restante.
        AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, pos)
        AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, sz)
        AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, pos)
    }

    /// L'accessibilité compte depuis le haut de l'écran principal, Cocoa depuis le bas.
    static func toCocoa(_ rect: CGRect) -> CGRect {
        let height = NSScreen.screens.first?.frame.height ?? 0
        return CGRect(x: rect.minX, y: height - rect.maxY, width: rect.width, height: rect.height)
    }

    static func toAX(_ rect: CGRect) -> CGRect { toCocoa(rect) }
}

private extension CGRect {
    var area: CGFloat { isNull ? 0 : width * height }
}
