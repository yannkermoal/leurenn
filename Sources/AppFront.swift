import AppKit

/// Touch Present vit dans la barre des menus, sans fenêtre au premier plan : ses panneaux (lanceur, dock) ne rendent
/// pas l'app active. Depuis macOS 14, `NSApp.activate()` n'est qu'une demande que l'app au premier plan peut ignorer,
/// et les réglages s'ouvraient alors derrière les autres fenêtres. On force donc l'activation et l'ordre des fenêtres.
enum AppFront {
    static func activate() {
        NSApp.unhide(nil)
        // Sur macOS 14 et plus, c'est l'appel qui passe encore devant l'app active quand l'utilisateur l'a demandé.
        NSApp.activate(ignoringOtherApps: true)
        NSRunningApplication.current.activate(options: [.activateAllWindows])
    }

    /// Met la fenêtre devant toutes les autres, même si macOS refuse de rendre l'app active, et lui donne le clavier.
    static func show(_ window: NSWindow?) {
        guard let window else { return }
        if window.isMiniaturized { window.deminiaturize(nil) }
        activate()
        window.orderFrontRegardless()
        window.makeKeyAndOrderFront(nil)
        // L'app devient active un instant après la demande : on redonne le clavier à la fenêtre à ce moment-là.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
            guard window.isVisible else { return }
            window.orderFrontRegardless()
            window.makeKey()
        }
    }
}
