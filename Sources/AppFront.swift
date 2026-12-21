import AppKit

/// Touch Present vit dans la barre des menus, sans fenêtre au premier plan : ses panneaux (lanceur, dock) ne rendent
/// pas l'app active. Depuis macOS 14, activer l'app n'est qu'une demande que le système peut refuser : une fenêtre
/// ordinaire restait alors derrière les autres, ou devant mais sans le clavier. On ne compte donc plus dessus :
/// les fenêtres passent devant par leur ordre, et prennent le clavier sans que l'app ait besoin d'être active.
enum AppFront {
    private static var lastShown = Date.distantPast
    private static let windows = NSHashTable<NSWindow>.weakObjects()

    /// Une fenêtre de l'app vient d'être montrée ou a le clavier : ne pas rendre la main à une autre app.
    static var holdsFront: Bool {
        if Date().timeIntervalSince(lastShown) < 1.5 { return true }
        return windows.allObjects.contains { $0.isVisible && $0.isKeyWindow }
    }

    static func activate() {
        NSApp.unhide(nil)
        NSApp.activate(ignoringOtherApps: true)
        NSRunningApplication.current.activate(options: [.activateAllWindows])
    }

    /// Met la fenêtre devant toutes les autres et lui donne le clavier, que macOS rende l'app active ou non.
    static func show(_ window: NSWindow?) {
        guard let window else { return }
        windows.add(window)
        lastShown = Date()
        if window.isMiniaturized { window.deminiaturize(nil) }
        activate()
        front(window)
        // Le panneau du menu ou le lanceur se ferment juste après : on repasse devant une fois que c'est fait.
        for delay in [0.15, 0.45] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                guard window.isVisible, !window.isMiniaturized else { return }
                front(window)
            }
        }
    }

    /// `makeKeyAndOrderFront` range la fenêtre derrière celle de l'app active quand Touch Present ne l'est pas :
    /// on passe par `orderFrontRegardless`, puis on demande le clavier à part.
    private static func front(_ window: NSWindow) {
        window.orderFrontRegardless()
        window.makeKey()
    }
}

/// Fenêtre ordinaire de l'app (réglages, raccourcis, document) : elle prend le clavier même si macOS n'a pas
/// rendu Touch Present active, ce qu'une `NSWindow` ne peut pas faire.
final class FrontPanel: NSPanel {
    init(contentRect: NSRect, styleMask: NSWindow.StyleMask) {
        super.init(contentRect: contentRect, styleMask: styleMask.union(.nonactivatingPanel), backing: .buffered, defer: false)
        isFloatingPanel = false
        level = .normal
        hidesOnDeactivate = false
        becomesKeyOnlyIfNeeded = false
        isReleasedWhenClosed = false
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}
