import AppKit
import SwiftUI

/// Les raccourcis globaux de l'app : ⌃⌥ et une touche par défaut. Chacun se change ou se désactive dans
/// Réglages › Raccourcis ; partout où l'app en affiche un, elle lit sa valeur du moment ici.
enum Shortcut: String, CaseIterable, Identifiable {
    case draw, clear, keys, cursor, spotlight, magnifier, timer, prompter, demo
    case captureZone, captureScreen, clipboard
    case dock, postit, todo, chat, focus, day, meeting
    case winLeft, winRight, winTop, winBottom, winMax, winRestore

    var id: String { rawValue }

    enum Group: CaseIterable, Identifiable {
        case presentation, capture, organisation, windows

        var id: Self { self }

        var title: String {
            switch self {
            case .presentation: return String(localized: "Présentation")
            case .capture: return String(localized: "Capture et presse-papiers")
            case .organisation: return String(localized: "Organisation")
            case .windows: return String(localized: "Fenêtres")
            }
        }

        var shortcuts: [Shortcut] { Shortcut.allCases.filter { $0.group == self } }
    }

    var group: Group {
        switch self {
        case .draw, .clear, .keys, .cursor, .spotlight, .magnifier, .timer, .prompter, .demo: return .presentation
        case .captureZone, .captureScreen, .clipboard: return .capture
        case .dock, .postit, .todo, .chat, .focus, .day, .meeting: return .organisation
        case .winLeft, .winRight, .winTop, .winBottom, .winMax, .winRestore: return .windows
        }
    }

    var title: String {
        switch self {
        case .draw: return String(localized: "Dessiner sur l'écran")
        case .clear: return String(localized: "Effacer les dessins")
        case .keys: return String(localized: "Afficher les touches")
        case .cursor: return String(localized: "Mettre en valeur le curseur")
        case .spotlight: return String(localized: "Projecteur")
        case .magnifier: return String(localized: "Loupe")
        case .timer: return String(localized: "Minuteur")
        case .prompter: return String(localized: "Prompteur")
        case .demo: return String(localized: "Mode Démo")
        case .captureZone: return String(localized: "Capturer une zone")
        case .captureScreen: return String(localized: "Capturer l'écran")
        case .clipboard: return String(localized: "Historique du presse-papiers")
        case .dock: return String(localized: "Afficher ou masquer le dock")
        case .postit: return String(localized: "Nouveau post-it")
        case .todo: return String(localized: "Tâches")
        case .chat: return String(localized: "Discuter avec l'IA")
        case .focus: return String(localized: "Session de concentration")
        case .day: return String(localized: "Ma journée")
        case .meeting: return String(localized: "Enregistrer une réunion")
        case .winLeft: return String(localized: "Fenêtre : moitié gauche")
        case .winRight: return String(localized: "Fenêtre : moitié droite")
        case .winTop: return String(localized: "Fenêtre : moitié haute")
        case .winBottom: return String(localized: "Fenêtre : moitié basse")
        case .winMax: return String(localized: "Fenêtre : plein écran")
        case .winRestore: return String(localized: "Fenêtre : taille d'avant")
        }
    }

    /// Touche par défaut (code de touche et ce qu'on affiche), toujours avec ⌃⌥.
    private var defaultKey: (code: Int, label: String) {
        switch self {
        case .draw: return (2, "D")
        case .clear: return (7, "X")
        case .keys: return (40, "K")
        case .cursor: return (8, "C")
        case .spotlight: return (1, "S")
        case .magnifier: return (37, "L")
        case .timer: return (17, "T")
        case .prompter: return (14, "E")
        case .demo: return (5, "G")
        case .captureZone: return (15, "R")
        case .captureScreen: return (35, "P")
        case .clipboard: return (9, "V")
        case .dock: return (11, "B")
        case .postit: return (45, "N")
        case .todo: return (31, "O")
        case .chat: return (34, "I")
        case .focus: return (3, "F")
        case .day: return (38, "J")
        case .meeting: return (46, "M")
        case .winLeft: return (123, "←")
        case .winRight: return (124, "→")
        case .winTop: return (126, "↑")
        case .winBottom: return (125, "↓")
        case .winMax: return (36, "↩")
        case .winRestore: return (51, "⌫")
        }
    }

    var defaultCombo: KeyCombo {
        KeyCombo(keyCode: defaultKey.code, modifiers: HotKeyCenter.modifiers, display: "⌃⌥" + defaultKey.label)
    }

    /// Faux quand la fonction est éteinte dans les réglages : sa combinaison reste libre pour les autres apps.
    var isOn: Bool { self != .chat || ChatConfig.enabled }

    func perform() {
        switch self {
        case .draw: OverlayManager.shared.toggleDrawing()
        case .clear: OverlayManager.shared.clearDrawings()
        case .keys: Settings.shared.showKeys.toggle()
        case .cursor: Settings.shared.highlightCursor.toggle()
        case .spotlight: OverlayManager.shared.toggleSpotlight()
        case .magnifier: OverlayManager.shared.toggleMagnifier()
        case .timer: OverlayManager.shared.timer.toggle()
        case .prompter: PrompterController.shared.toggle()
        case .demo: DemoMode.shared.toggle()
        case .captureZone: OverlayManager.shared.captureSelection()
        case .captureScreen: OverlayManager.shared.captureScreen()
        case .clipboard: LauncherController.shared.toggle(mode: .clipboard)
        case .dock: DockController.shared.toggle()
        case .postit: PostItController.shared.newNote()
        case .todo: TodoPanelController.shared.toggle()
        case .chat: ChatWindowController.shared.toggle()
        case .focus: FocusController.shared.toggleSession()
        case .day: DashboardController.shared.toggle()
        case .meeting: MeetingRecorder.shared.toggle()
        case .winLeft: WindowManager.perform(.leftHalf)
        case .winRight: WindowManager.perform(.rightHalf)
        case .winTop: WindowManager.perform(.topHalf)
        case .winBottom: WindowManager.perform(.bottomHalf)
        case .winMax: WindowManager.perform(.maximize)
        case .winRestore: WindowManager.perform(.restore)
        }
    }

    /// Le raccourci du moment, tel qu'on l'affiche (« ⌃⌥D ») ; vide s'il est désactivé.
    var keys: String { ShortcutStore.shared.combo(self)?.display ?? "" }
    /// Pour un champ facultatif : nil s'il est désactivé.
    var keysOrNil: String? { keys.isEmpty ? nil : keys }
    /// À coller derrière un libellé : « (⌃⌥D) » précédé d'une espace, ou rien.
    var hint: String { keys.isEmpty ? "" : " (\(keys))" }
    /// Titre de section : « Prompteur · ⌃⌥E », ou le titre seul.
    func titled(_ title: String) -> String { keys.isEmpty ? title : "\(title) · \(keys)" }
}

/// Les raccourcis choisis par l'utilisateur, et leur enregistrement auprès du système.
final class ShortcutStore: ObservableObject {
    static let shared = ShortcutStore()

    static let defaultsKey = "customShortcuts"
    /// Identifiant → combinaison choisie (« code:modificateurs:affichage »), ou chaîne vide : désactivé.
    /// Absent : le raccourci par défaut.
    @Published private(set) var custom: [String: String]
    /// Raccourcis que le système a refusés : la combinaison appartient déjà à une autre app.
    @Published private(set) var unavailable: Set<Shortcut> = []
    private var ids: [Shortcut: UInt32] = [:]
    private var started = false
    private var suspended = false

    init() {
        custom = (UserDefaults.standard.dictionary(forKey: Self.defaultsKey) as? [String: String]) ?? [:]
    }

    func combo(_ shortcut: Shortcut) -> KeyCombo? {
        guard let value = custom[shortcut.rawValue] else { return shortcut.defaultCombo }
        if value.isEmpty { return nil }
        return KeyCombo(string: value) ?? shortcut.defaultCombo
    }

    func isCustom(_ shortcut: Shortcut) -> Bool { custom[shortcut.rawValue] != nil }
    var hasCustom: Bool { !custom.isEmpty }

    /// À qui appartient déjà cette combinaison dans Leurenn ? (nil : à personne)
    /// `item` : ligne du lanceur dont on change le raccourci (elle ne se gêne pas elle-même).
    func owner(of combo: KeyCombo, except shortcut: Shortcut?, item: String? = nil) -> String? {
        func same(_ other: KeyCombo?) -> Bool { other?.keyCode == combo.keyCode && other?.modifiers == combo.modifiers }
        if let other = Shortcut.allCases.first(where: { $0 != shortcut && same(self.combo($0)) }) { return other.title }
        if same(KeyCombo(string: Settings.shared.launcherShortcut)) { return String(localized: "Lanceur") }
        if Settings.shared.appHotkeys.contains(where: { "app:" + $0.key != item && same(KeyCombo(string: $0.value)) }) {
            return String(localized: "Raccourci d'une app")
        }
        if let other = LauncherCustom.shared.entries.first(where: { $0.key != item && same($0.value.hotkey.flatMap { KeyCombo(string: $0) }) }) {
            return other.value.title
        }
        let dictation = DictationShortcut.current
        if combo.keyCode == 49, (dictation == .optionSpace && combo.modifiers == 2048)
            || (dictation == .controlOptionSpace && combo.modifiers == 6144) {
            return String(localized: "Dictée")
        }
        return nil
    }

    /// Change le raccourci (nil : le désactive). Renvoie le nom de ce qui l'utilise déjà dans l'app,
    /// et ne change rien dans ce cas.
    @discardableResult
    func set(_ shortcut: Shortcut, to combo: KeyCombo?) -> String? {
        if let combo {
            if let owner = owner(of: combo, except: shortcut) { return owner }
            let isDefault = combo.keyCode == shortcut.defaultCombo.keyCode && combo.modifiers == shortcut.defaultCombo.modifiers
            custom[shortcut.rawValue] = isDefault ? nil : combo.string
        } else {
            custom[shortcut.rawValue] = ""
        }
        save()
        register(shortcut)
        return nil
    }

    /// Revient au raccourci par défaut ; s'il a été donné à une autre action entre-temps, celle-ci le garde
    /// et l'on renvoie son nom.
    @discardableResult
    func reset(_ shortcut: Shortcut) -> String? {
        if let owner = owner(of: shortcut.defaultCombo, except: shortcut) { return owner }
        custom[shortcut.rawValue] = nil
        save()
        register(shortcut)
        return nil
    }

    func resetAll() {
        custom = [:]
        save()
        registerAll()
    }

    private func save() {
        if custom.isEmpty {
            UserDefaults.standard.removeObject(forKey: Self.defaultsKey)
        } else {
            UserDefaults.standard.set(custom, forKey: Self.defaultsKey)
        }
        NotificationCenter.default.post(name: .settingsChanged, object: nil)
    }

    // MARK: Enregistrement

    /// Au lancement : enregistre tous les raccourcis.
    func start() {
        started = true
        registerAll()
    }

    private func registerAll() {
        guard started, !suspended else { return }
        ids.values.forEach { HotKeyCenter.shared.unregister($0) }
        ids = [:]
        var failed: Set<Shortcut> = []
        for shortcut in Shortcut.allCases {
            guard shortcut.isOn, let combo = combo(shortcut) else { continue }
            if let id = HotKeyCenter.shared.register(keyCode: combo.keyCode, modifiers: combo.modifiers,
                                                     onPress: { shortcut.perform() }) {
                ids[shortcut] = id
            } else {
                failed.insert(shortcut)
            }
        }
        if failed != unavailable { unavailable = failed }
    }

    /// À appeler quand la fonction d'un raccourci vient d'être allumée ou éteinte.
    func register(_ shortcut: Shortcut) {
        guard started else { return }
        // Pendant qu'on tape un nouveau raccourci, rien n'est enregistré : tout le sera à la reprise.
        guard !suspended else { return }
        HotKeyCenter.shared.unregister(ids.removeValue(forKey: shortcut))
        var failed = unavailable
        failed.remove(shortcut)
        if shortcut.isOn, let combo = combo(shortcut) {
            if let id = HotKeyCenter.shared.register(keyCode: combo.keyCode, modifiers: combo.modifiers,
                                                     onPress: { shortcut.perform() }) {
                ids[shortcut] = id
            } else {
                failed.insert(shortcut)
            }
        }
        if failed != unavailable { unavailable = failed }
    }

    /// Pendant qu'on tape un nouveau raccourci dans les réglages : les raccourcis de l'app sont relâchés,
    /// sinon la combinaison tapée déclencherait son action au lieu d'arriver au champ.
    func suspend() {
        CommandHotkeys.shared.suspend()
        if started { AppHotkeys.shared.suspend() }
        guard started, !suspended else { return }
        suspended = true
        ids.values.forEach { HotKeyCenter.shared.unregister($0) }
        ids = [:]
    }

    func resume() {
        CommandHotkeys.shared.resume()
        if started { AppHotkeys.shared.resume() }
        guard suspended else { return }
        suspended = false
        registerAll()
    }
}
