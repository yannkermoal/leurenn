import AppKit

/// Détecte un partage d'écran (Zoom, Meet, Teams, Webex, FaceTime…) et lance le mode Démo tout seul ;
/// à la fin du partage, l'écran revient comme avant. Un mode Démo lancé à la main n'est jamais arrêté ici.
///
/// Deux indices : macOS sait si une app observe l'écran (fonction interne de CoreGraphics, lue sans
/// rien capturer), et les barres « Vous partagez votre écran » des apps de visio ont des titres connus.
/// Les captures de Touch Present lui-même (loupe, réunion, enregistrement) sont ignorées.
final class ScreenShareWatcher {
    static let shared = ScreenShareWatcher()

    private var timer: Timer?
    private var observer: Any?
    private var streak = 0
    private(set) var isSharing = false
    /// Le mode Démo en cours a été lancé par le partage (et sera donc arrêté avec lui).
    private var startedDemo = false
    /// Captures de Touch Present en cours : elles comptent aussi comme « observateur » pour macOS.
    var ownCaptureActive: () -> Bool = { false }

    private typealias WatcherFunction = @convention(c) () -> Bool
    private static let watcherPresent: WatcherFunction? = {
        guard let handle = dlopen("/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics", RTLD_LAZY),
              let symbol = dlsym(handle, "CGSIsScreenWatcherPresent") else { return nil }
        return unsafeBitCast(symbol, to: WatcherFunction.self)
    }()

    /// Titres des barres de partage, en minuscules (anglais et français).
    static let shareBarTitles = [
        "zoom share toolbar", "zoom share statusbar", "sharing control bar", "barre de contrôle de partage",
        "is sharing your screen", "is sharing a window", "is sharing this tab", "partage votre écran",
        "partage une fenêtre", "partage cet onglet", "you are screen sharing", "vous partagez votre écran",
        "you're sharing your screen", "screen sharing toolbar",
    ]

    func start() {
        observer = NotificationCenter.default.addObserver(forName: .settingsChanged, object: nil, queue: .main) {
            [weak self] _ in self?.apply()
        }
        apply()
    }

    private func apply() {
        if Settings.shared.demoOnScreenShare {
            guard timer == nil else { return }
            let timer = Timer(timeInterval: 2, repeats: true) { [weak self] _ in self?.check() }
            timer.tolerance = 0.5
            RunLoop.main.add(timer, forMode: .common)
            self.timer = timer
        } else {
            timer?.invalidate()
            timer = nil
            streak = 0
            if isSharing { update(sharing: false) }
        }
    }

    private func check() {
        let now = Self.detect(ownCapture: ownCaptureActive())
        // Deux lectures de suite avant de changer d'état : pas de clignotement sur un coup d'œil d'une app.
        if now != isSharing { streak += 1 } else { streak = 0 }
        if streak >= 2 { streak = 0; update(sharing: now) }
    }

    func update(sharing: Bool) {
        isSharing = sharing
        let demo = DemoMode.shared
        if sharing {
            guard !demo.isOn else { return }
            startedDemo = true
            demo.start(reason: String(localized: "Partage d'écran détecté : écran préparé."))
        } else if startedDemo {
            startedDemo = false
            if demo.isOn { demo.stop() }
        }
    }

    static func detect(ownCapture: Bool) -> Bool {
        if !ownCapture, let watcherPresent, watcherPresent() { return true }
        return shareBarVisible()
    }

    /// Une barre de partage connue est à l'écran (titres lisibles grâce à l'autorisation « Enregistrement de l'écran »).
    static func shareBarVisible() -> Bool {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
                as? [[String: Any]] else { return false }
        let own = ProcessInfo.processInfo.processIdentifier
        return list.contains { info in
            guard (info[kCGWindowOwnerPID as String] as? Int32) != own,
                  let name = (info[kCGWindowName as String] as? String)?.lowercased(), !name.isEmpty else { return false }
            return matchesShareBar(name)
        }
    }

    static func matchesShareBar(_ title: String) -> Bool {
        let title = title.lowercased()
        return shareBarTitles.contains { title.contains($0) }
    }
}
