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
            "trackTime": true,
            "focusMinutes": 50,
            "breakReminderMinutes": 50,
            "breakMinutes": 5,
            "blockDistractions": true,
            "dailySummary": true,
            "recordTitles": true,
            "dictationModel": "parakeetUltra",
            "dictationLanguage": "fr-FR",
            "dictationShortcut": "optionSpace",
            "dictationSounds": true,
            "dictationLogo": "echo",
            "restoreClipboard": true,
            "meetingSummary": true,
            "meetingOnlineSummary": false,
            "meetingTasksPostIt": true,
            "meetingTasksList": false,
            "taskReminders": true,
            "snippetsEnabled": true,
            "keepMeetingAudio": true,
            "detectMeetings": true,
            "demoOnScreenShare": true,
            "screenMemoryEnabled": false,
            "screenMemoryDays": 7,
            "coachSlideSeconds": 120.0,
            "workHoursOnly": false,
            "workStart": 9 * 60,
            "workEnd": 18 * 60,
            "workDays": [2, 3, 4, 5, 6],
            "idleMinutes": 3,
            "passiveIdleMinutes": 30,
            "workGoalHours": 7.0,
            "focusGoalHours": 4.0,
            "minBlockMinutes": 15,
            "interruptionMinutes": 2,
            "distractionDelay": 10,
            "autoCheckUpdates": true,
            "autoInstallUpdates": true,
            "launcherShortcut": "",
            "launcherFiles": true,
            "launcherCurrency": true,
            "glassIridescence": 1.0,
            "dockEnabled": true,
            "dockAutoHide": true,
            "clipboardHistory": true,
            "clipboardDays": 30,
            "clipboardMax": 300,
            "clipboardExcluded": [
                "com.1password.1password", "com.agilebits.onepassword7", "com.bitwarden.desktop",
                "com.apple.keychainaccess", "com.apple.Passwords",
            ],
            "loginItemSet": false,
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

    // MARK: Temps et concentration (façon Rize)

    /// Suivi automatique du temps passé dans chaque app.
    var trackTime: Bool { get { bool("trackTime") } set { set(newValue, "trackTime") } }
    /// Durée d'une session de concentration.
    var focusMinutes: Int { get { defaults.integer(forKey: "focusMinutes") } set { set(newValue, "focusMinutes") } }
    /// Rappel de pause après ce temps de travail sans interruption (0 = jamais).
    var breakReminderMinutes: Int {
        get { defaults.integer(forKey: "breakReminderMinutes") } set { set(newValue, "breakReminderMinutes") }
    }
    /// Durée d'une pause.
    var breakMinutes: Int { get { defaults.integer(forKey: "breakMinutes") } set { set(newValue, "breakMinutes") } }
    /// Pendant une session, intercepter les apps et sites qui distraient.
    var blockDistractions: Bool { get { bool("blockDistractions") } set { set(newValue, "blockDistractions") } }
    /// Écrire le résumé de la journée en Markdown dans le dossier cloud.
    var dailySummary: Bool { get { bool("dailySummary") } set { set(newValue, "dailySummary") } }

    /// Historique détaillé : titre des fenêtres et sites visités (pour les projets et la synthèse).
    var recordTitles: Bool { get { bool("recordTitles") } set { set(newValue, "recordTitles") } }
    /// L'ouverture au démarrage a déjà été activée une fois (pour un historique complet).
    var loginItemSet: Bool { get { bool("loginItemSet") } set { defaults.set(newValue, forKey: "loginItemSet") } }

    // MARK: Dictée et réunions (façon Hex)

    var dictationModel: String { get { defaults.string(forKey: "dictationModel") ?? "parakeetUltra" } set { set(newValue, "dictationModel") } }
    /// « fr-FR », « en-US »… ou « auto ».
    var dictationLanguage: String {
        get { defaults.string(forKey: "dictationLanguage") ?? "fr-FR" } set { set(newValue, "dictationLanguage") }
    }
    var dictationShortcut: String {
        get { defaults.string(forKey: "dictationShortcut") ?? "optionSpace" } set { set(newValue, "dictationShortcut") }
    }
    /// Logo affiché pendant la dictée (voir `DictationLogo`).
    var dictationLogo: String { get { defaults.string(forKey: "dictationLogo") ?? "echo" } set { set(newValue, "dictationLogo") } }
    var dictationSounds: Bool { get { bool("dictationSounds") } set { set(newValue, "dictationSounds") } }
    /// Remettre le presse-papiers d'avant après avoir collé la dictée.
    var restoreClipboard: Bool { get { bool("restoreClipboard") } set { set(newValue, "restoreClipboard") } }
    /// Fichiers de modèles Whisper choisis à la main (modèle → chemin).
    var modelPaths: [String: String] {
        get { defaults.dictionary(forKey: "modelPaths") as? [String: String] ?? [:] } set { set(newValue, "modelPaths") }
    }
    /// Résumé des réunions avec le modèle d'Apple Intelligence (si disponible).
    var meetingSummary: Bool { get { bool("meetingSummary") } set { set(newValue, "meetingSummary") } }
    var meetingOnlineSummary: Bool { get { bool("meetingOnlineSummary") } set { set(newValue, "meetingOnlineSummary") } }
    var snippetsEnabled: Bool { get { bool("snippetsEnabled") } set { set(newValue, "snippetsEnabled") } }
    var meetingTasksPostIt: Bool { get { bool("meetingTasksPostIt") } set { set(newValue, "meetingTasksPostIt") } }
    var meetingTasksList: Bool { get { bool("meetingTasksList") } set { set(newValue, "meetingTasksList") } }
    /// Notification à l'heure d'une tâche.
    var taskReminders: Bool { get { bool("taskReminders") } set { set(newValue, "taskReminders") } }
    var keepMeetingAudio: Bool { get { bool("keepMeetingAudio") } set { set(newValue, "keepMeetingAudio") } }
    /// Proposer d'enregistrer quand une app de réunion est ouverte.
    var detectMeetings: Bool { get { bool("detectMeetings") } set { set(newValue, "detectMeetings") } }
    var demoOnScreenShare: Bool { get { bool("demoOnScreenShare") } set { set(newValue, "demoOnScreenShare") } }
    /// Mémoire de l'écran : désactivée par défaut, seulement dans les apps choisies.
    var screenMemoryEnabled: Bool { get { bool("screenMemoryEnabled") } set { set(newValue, "screenMemoryEnabled") } }
    var screenMemoryApps: [String] {
        get { defaults.stringArray(forKey: "screenMemoryApps") ?? [] } set { set(newValue, "screenMemoryApps") }
    }
    var screenMemoryDays: Int { get { defaults.integer(forKey: "screenMemoryDays") } set { set(newValue, "screenMemoryDays") } }

    // MARK: Temps et concentration (réglages façon Rize)

    /// Ne suivre le temps que pendant les horaires de travail.
    var workHoursOnly: Bool { get { bool("workHoursOnly") } set { set(newValue, "workHoursOnly") } }
    /// Début et fin de journée, en minutes depuis minuit.
    var workStart: Int { get { defaults.integer(forKey: "workStart") } set { set(newValue, "workStart") } }
    var workEnd: Int { get { defaults.integer(forKey: "workEnd") } set { set(newValue, "workEnd") } }
    /// Jours travaillés (1 = dimanche … 7 = samedi, comme Calendar).
    var workDays: [Int] { get { defaults.array(forKey: "workDays") as? [Int] ?? [2, 3, 4, 5, 6] } set { set(newValue, "workDays") } }
    var idleMinutes: Int { get { max(1, defaults.integer(forKey: "idleMinutes")) } set { set(newValue, "idleMinutes") } }
    /// Inactivité tolérée pendant une réunion ou une vidéo.
    var passiveIdleMinutes: Int { get { max(5, defaults.integer(forKey: "passiveIdleMinutes")) } set { set(newValue, "passiveIdleMinutes") } }
    var workGoalHours: Double { get { defaults.double(forKey: "workGoalHours") } set { set(newValue, "workGoalHours") } }
    var focusGoalHours: Double { get { defaults.double(forKey: "focusGoalHours") } set { set(newValue, "focusGoalHours") } }
    /// Durée minimale d'un bloc de concentration, et interruption tolérée à l'intérieur.
    var minBlockMinutes: Int { get { max(5, defaults.integer(forKey: "minBlockMinutes")) } set { set(newValue, "minBlockMinutes") } }
    var interruptionMinutes: Int { get { max(1, defaults.integer(forKey: "interruptionMinutes")) } set { set(newValue, "interruptionMinutes") } }
    /// Attente avant de pouvoir passer l'écran anti-distraction (secondes).
    var distractionDelay: Int { get { max(3, defaults.integer(forKey: "distractionDelay")) } set { set(newValue, "distractionDelay") } }
    /// Apps (identifiant) et sites (domaine) jamais suivis.
    var trackingExclusions: [String] {
        get { defaults.stringArray(forKey: "trackingExclusions") ?? [] } set { set(newValue, "trackingExclusions") }
    }
    /// Type choisi pour une catégorie (« work », « neutral », « distraction »).
    private lazy var kindsCache: [String: String] = defaults.dictionary(forKey: "categoryKinds") as? [String: String] ?? [:]
    var categoryKinds: [String: String] {
        get { kindsCache }
        set { kindsCache = newValue; set(newValue, "categoryKinds") }
    }

    // MARK: Lanceur

    /// Raccourci du lanceur (« code:modificateurs:affichage »).
    var launcherShortcut: String {
        get { defaults.string(forKey: "launcherShortcut") ?? "" } set { set(newValue, "launcherShortcut") }
    }
    var launcherFiles: Bool { get { defaults.bool(forKey: "launcherFiles") } set { set(newValue, "launcherFiles") } }
    /// Dock « Îlots » au bord droit de l'écran (⌃⌥B).
    var dockEnabled: Bool { get { defaults.bool(forKey: "dockEnabled") } set { set(newValue, "dockEnabled") } }
    /// Dock rentré dans le bord de l'écran : seule une barre irisée reste visible, la souris le fait revenir.
    var dockAutoHide: Bool { get { defaults.bool(forKey: "dockAutoHide") } set { set(newValue, "dockAutoHide") } }
    /// Moniteur système dans la barre des menus (CPU et mémoire, clic : détail).
    var launcherCurrency: Bool { get { defaults.bool(forKey: "launcherCurrency") } set { set(newValue, "launcherCurrency") } }
    var clipboardHistory: Bool { get { defaults.bool(forKey: "clipboardHistory") } set { set(newValue, "clipboardHistory") } }
    var clipboardDays: Int { get { defaults.integer(forKey: "clipboardDays") } set { set(newValue, "clipboardDays") } }
    var clipboardMax: Int { get { defaults.integer(forKey: "clipboardMax") } set { set(newValue, "clipboardMax") } }
    var clipboardExcluded: [String] {
        get { defaults.stringArray(forKey: "clipboardExcluded") ?? [] } set { set(newValue, "clipboardExcluded") }
    }
    /// Raccourci de chaque app : identifiant → « code:modificateurs:affichage ».
    var appHotkeys: [String: String] {
        get { defaults.dictionary(forKey: "appHotkeys") as? [String: String] ?? [:] } set { set(newValue, "appHotkeys") }
    }

    /// Le moment donné est-il dans les horaires de travail ?
    func isWorkTime(_ date: Date) -> Bool {
        guard workHoursOnly else { return true }
        let cal = Calendar.current
        guard workDays.contains(cal.component(.weekday, from: date)) else { return false }
        let minutes = cal.component(.hour, from: date) * 60 + cal.component(.minute, from: date)
        return workStart <= workEnd ? (minutes >= workStart && minutes < workEnd)
                                    : (minutes >= workStart || minutes < workEnd)
    }

    // MARK: Mises à jour

    var autoCheckUpdates: Bool { get { bool("autoCheckUpdates") } set { set(newValue, "autoCheckUpdates") } }
    /// Télécharger les mises à jour en arrière-plan et les installer à l'arrêt ou au redémarrage du Mac.
    var autoInstallUpdates: Bool { get { bool("autoInstallUpdates") } set { set(newValue, "autoInstallUpdates") } }
    var skippedVersion: String { get { defaults.string(forKey: "skippedVersion") ?? "" } set { defaults.set(newValue, forKey: "skippedVersion") } }
    var lastUpdateCheck: Date? { get { defaults.object(forKey: "lastUpdateCheck") as? Date } set { defaults.set(newValue, forKey: "lastUpdateCheck") } }
    var lastLaunchedVersion: String? { get { defaults.string(forKey: "lastLaunchedVersion") } set { defaults.set(newValue, forKey: "lastLaunchedVersion") } }

    /// Catégories choisies par l'utilisateur (identifiant d'app ou « site:Nom » → catégorie).
    private lazy var overridesCache: [String: String] =
        defaults.dictionary(forKey: "categoryOverrides") as? [String: String] ?? [:]
    var categoryOverrides: [String: String] {
        get { overridesCache }
        set { overridesCache = newValue; set(newValue, "categoryOverrides") }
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
