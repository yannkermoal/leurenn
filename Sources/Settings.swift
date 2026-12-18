import AppKit

extension Notification.Name {
    /// Outil, couleur ou épaisseur de dessin changés.
    static let drawingToolChanged = Notification.Name("drawingToolChanged")
    static let settingsChanged = Notification.Name("TouchPresent.settingsChanged")
    static let drawingStateChanged = Notification.Name("TouchPresent.drawingStateChanged")
}

enum Palette {
    static let colors: [(name: String, color: NSColor)] = [
        ("Rouge", NSColor.systemRed),
        ("Jaune", NSColor.systemYellow),
        ("Vert", NSColor.systemGreen),
        ("Bleu", NSColor.systemBlue),
        ("Blanc", NSColor.white),
    ]

    static func color(_ index: Int) -> NSColor {
        colors[max(0, min(index, colors.count - 1))].color
    }
}

/// Préférences de l'app, enregistrées automatiquement (UserDefaults).
final class Settings {
    static let shared = Settings()
    private let defaults = UserDefaults.standard

    /// Identifiant de l'ancienne version (PrésenTouche), pour reprendre ses réglages.
    private static let legacyBundleID = "local.presentouche.app"

    private init() {
        if !defaults.bool(forKey: "migratedLegacySettings") {
            for (key, value) in defaults.persistentDomain(forName: Self.legacyBundleID) ?? [:]
            where defaults.object(forKey: key) == nil {
                defaults.set(value, forKey: key)
            }
            defaults.set(true, forKey: "migratedLegacySettings")
        }
        defaults.register(defaults: [
            "showKeys": true,
            "shortcutsOnly": false,
            "hudAtTop": false,
            "hudScale": 1.0,
            "highlightCursor": true,
            "showClicks": true,
            "cursorColor": 1,
            "autoFade": false,
            "keepDrawings": false,
            "followScroll": true,
            "spotlightRadius": 150.0,
            "magnifierZoom": 2.0,
            "showModifierClicks": true,
            "timerMinutes": 0,
            "notesFolder": "",
            "postItsVisible": true,
            "excludedApps": [
                "com.1password.1password", "com.agilebits.onepassword7", "com.bitwarden.desktop",
                "com.apple.keychainaccess", "com.apple.Passwords",
            ],
            "didOnboard": false,
        ])
    }

    private func bool(_ key: String) -> Bool { defaults.bool(forKey: key) }
    private func set(_ value: Any, _ key: String) {
        defaults.set(value, forKey: key)
        NotificationCenter.default.post(name: .settingsChanged, object: nil)
    }

    /// Afficher les touches pressées.
    var showKeys: Bool { get { bool("showKeys") } set { set(newValue, "showKeys") } }
    /// N'afficher que les raccourcis (⌘, ⌃, ⌥ …) et pas le texte tapé.
    var shortcutsOnly: Bool { get { bool("shortcutsOnly") } set { set(newValue, "shortcutsOnly") } }
    var hudAtTop: Bool { get { bool("hudAtTop") } set { set(newValue, "hudAtTop") } }
    var hudScale: CGFloat { get { CGFloat(defaults.double(forKey: "hudScale")) } set { set(Double(newValue), "hudScale") } }

    var highlightCursor: Bool { get { bool("highlightCursor") } set { set(newValue, "highlightCursor") } }
    var showClicks: Bool { get { bool("showClicks") } set { set(newValue, "showClicks") } }
    var cursorColorIndex: Int { get { defaults.integer(forKey: "cursorColor") } set { set(newValue, "cursorColor") } }
    var cursorColor: NSColor { Palette.color(cursorColorIndex) }

    /// Les dessins disparaissent seuls après quelques secondes.
    var autoFade: Bool { get { bool("autoFade") } set { set(newValue, "autoFade") } }
    /// Garder les dessins à l'écran en quittant le mode dessin.
    var keepDrawings: Bool { get { bool("keepDrawings") } set { set(newValue, "keepDrawings") } }

    /// Les dessins se déplacent avec la page quand on fait défiler.
    var followScroll: Bool { get { bool("followScroll") } set { set(newValue, "followScroll") } }

    /// Rayon du cercle lumineux du projecteur.
    var spotlightRadius: CGFloat {
        get { CGFloat(defaults.double(forKey: "spotlightRadius")) } set { set(Double(newValue), "spotlightRadius") }
    }
    /// Grossissement de la loupe.
    var magnifierZoom: CGFloat {
        get { CGFloat(defaults.double(forKey: "magnifierZoom")) } set { set(Double(newValue), "magnifierZoom") }
    }
    /// Afficher « ⌘ + clic », « ⇧ + clic »… dans les bulles.
    var showModifierClicks: Bool { get { bool("showModifierClicks") } set { set(newValue, "showModifierClicks") } }
    /// Durée du compte à rebours en minutes (0 = chronomètre).
    var timerMinutes: Int { get { defaults.integer(forKey: "timerMinutes") } set { set(newValue, "timerMinutes") } }
    /// Apps où les touches ne sont jamais affichées (identifiants d'app).
    var excludedApps: [String] {
        get { defaults.stringArray(forKey: "excludedApps") ?? [] } set { set(newValue, "excludedApps") }
    }

    /// Dossier des post-it et tâches (vide = dossier cloud trouvé automatiquement).
    var notesFolder: String {
        get { defaults.string(forKey: "notesFolder") ?? "" } set { set(newValue, "notesFolder") }
    }
    /// Les post-it étaient affichés à la dernière utilisation.
    var postItsVisible: Bool {
        get { bool("postItsVisible") } set { defaults.set(newValue, forKey: "postItsVisible") }
    }

    var didOnboard: Bool { get { bool("didOnboard") } set { defaults.set(newValue, forKey: "didOnboard") } }
}

func roundedFont(_ size: CGFloat, weight: NSFont.Weight) -> NSFont {
    let font = NSFont.systemFont(ofSize: size, weight: weight)
    if let descriptor = font.fontDescriptor.withDesign(.rounded),
       let rounded = NSFont(descriptor: descriptor, size: size) {
        return rounded
    }
    return font
}
