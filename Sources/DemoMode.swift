import AppKit

/// Mode Démo (⌃⌥G) : en un raccourci, l'écran est prêt à être montré. Bureau sans icônes,
/// post-it rangés, touches et curseur visibles, minuteur lancé ; un second appui remet tout comme avant.
/// Ne pas déranger n'a pas d'interface publique sur macOS : il reste à activer dans le Centre de contrôle.
final class DemoMode {
    static let shared = DemoMode()

    private(set) var isOn = false
    private var saved: (keys: Bool, cursor: Bool, clicks: Bool)?
    private var hiddenNotes: [URL] = []
    private var covers: [NSWindow] = []
    private var startedTimer = false

    enum Option: String, CaseIterable {
        case desktop = "demoHideDesktop", postIts = "demoHidePostIts", keys = "demoShowKeys",
             cursor = "demoCursor", timer = "demoTimer"
        var title: String {
            switch self {
            case .desktop: return String(localized: "Masquer les icônes du bureau")
            case .postIts: return String(localized: "Ranger les post-it")
            case .keys: return String(localized: "Afficher les touches tapées")
            case .cursor: return String(localized: "Mettre en valeur le curseur et les clics")
            case .timer: return String(localized: "Lancer le minuteur de présentation")
            }
        }
        var enabled: Bool { UserDefaults.standard.object(forKey: rawValue) as? Bool ?? true }
    }

    func toggle() { isOn ? stop() : start() }

    func start(reason: String? = nil) {
        guard !isOn else { return }
        isOn = true
        Awake.show("demo", true)
        let s = Settings.shared
        saved = (s.showKeys, s.highlightCursor, s.showClicks)
        if Option.keys.enabled { s.showKeys = true }
        if Option.cursor.enabled { s.highlightCursor = true; s.showClicks = true }
        if Option.postIts.enabled { hiddenNotes = PostItController.shared.suspendForDemo() }
        if Option.desktop.enabled { coverDesktop() }
        let timer = OverlayManager.shared.timer
        startedTimer = Option.timer.enabled && !timer.isRunning
        if startedTimer { timer.start() }
        Toast.show(icon: "play.rectangle.fill", title: String(localized: "Mode Démo"),
                   message: (reason.map { $0 + " " } ?? "") + (Shortcut.demo.keys.isEmpty ? String(localized: "Relancez le mode Démo pour revenir comme avant.")
                                                                           : String(localized: "\(Shortcut.demo.keys) pour revenir comme avant.")), autoHide: reason == nil ? 2.5 : 4)
    }

    func stop() {
        guard isOn else { return }
        isOn = false
        Awake.show("demo", false)
        if let saved {
            let s = Settings.shared
            s.showKeys = saved.keys
            s.highlightCursor = saved.cursor
            s.showClicks = saved.clicks
        }
        saved = nil
        PostItController.shared.resumeAfterDemo(hiddenNotes)
        hiddenNotes = []
        covers.forEach { $0.orderOut(nil) }
        covers = []
        if startedTimer { OverlayManager.shared.timer.pause() }
        startedTimer = false
        Toast.show(icon: "rectangle.on.rectangle", title: String(localized: "Mode Démo terminé"), message: String(localized: "Votre écran est revenu comme avant."), autoHide: 2)
    }

    /// Le fond d'écran, posé juste au-dessus des icônes du bureau : elles disparaissent sans
    /// toucher au Finder ni à vos réglages, et les fenêtres restent au-dessus.
    private func coverDesktop() {
        let level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) + 1)
        for screen in NSScreen.screens {
            let window = NSWindow(contentRect: screen.frame, styleMask: [.borderless], backing: .buffered, defer: false)
            window.level = level
            window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
            window.ignoresMouseEvents = true
            window.isOpaque = true
            window.backgroundColor = .black
            window.hasShadow = false
            let view = NSImageView(frame: NSRect(origin: .zero, size: screen.frame.size))
            view.imageScaling = .scaleAxesIndependently
            view.autoresizingMask = [.width, .height]
            if let url = NSWorkspace.shared.desktopImageURL(for: screen), let image = NSImage(contentsOf: url) {
                view.image = Self.aspectFill(image, to: screen.frame.size)
            }
            window.contentView = view
            window.orderFront(nil)
            covers.append(window)
        }
    }

    /// Recadre l'image pour remplir l'écran sans la déformer (comme « Remplir l'écran »).
    private static func aspectFill(_ image: NSImage, to size: NSSize) -> NSImage {
        let scale = max(size.width / image.size.width, size.height / image.size.height)
        let drawn = NSSize(width: image.size.width * scale, height: image.size.height * scale)
        let result = NSImage(size: size)
        result.lockFocus()
        image.draw(in: NSRect(x: (size.width - drawn.width) / 2, y: (size.height - drawn.height) / 2,
                              width: drawn.width, height: drawn.height))
        result.unlockFocus()
        return result
    }
}
