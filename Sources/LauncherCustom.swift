import AppKit
import SwiftUI

extension Notification.Name {
    /// Alias, raccourci ou lien rapide modifié : le lanceur relit ses lignes.
    static let launcherChanged = Notification.Name("TouchPresent.launcherChanged")
}

/// Ce que l'utilisateur a donné à une ligne du lanceur : un alias (quelques lettres qui la placent en tête),
/// un raccourci clavier global.
final class LauncherCustom: ObservableObject {
    static let shared = LauncherCustom()
    static let key = "launcherCustom"

    struct Entry: Codable, Equatable {
        /// Titre au moment du réglage, pour la liste des réglages.
        var title: String
        var alias: String?
        /// Combinaison (« code:modificateurs:affichage »).
        var hotkey: String?
    }

    @Published private(set) var entries: [String: Entry]

    init() {
        entries = UserDefaults.standard.data(forKey: Self.key)
            .flatMap { try? JSONDecoder().decode([String: Entry].self, from: $0) } ?? [:]
    }

    private func change(_ id: String, title: String, _ edit: (inout Entry) -> Void) {
        var entry = entries[id] ?? Entry(title: title)
        entry.title = title
        edit(&entry)
        entries[id] = entry.alias == nil && entry.hotkey == nil ? nil : entry
        if let data = try? JSONEncoder().encode(entries) { UserDefaults.standard.set(data, forKey: Self.key) }
        NotificationCenter.default.post(name: .launcherChanged, object: nil)
    }

    // MARK: Alias

    func alias(_ id: String) -> String? { entries[id]?.alias }

    /// Donne un alias (vide : le retire). S'il sert déjà à une autre ligne, ne change rien et renvoie son titre.
    @discardableResult
    func setAlias(_ alias: String, for id: String, title: String) -> String? {
        let clean = alias.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { change(id, title: title) { $0.alias = nil }; return nil }
        let folded = Fuzzy.fold(clean)
        if let other = entries.first(where: { $0.key != id && $0.value.alias.map(Fuzzy.fold) == folded }) { return other.value.title }
        change(id, title: title) { $0.alias = clean }
        return nil
    }

    // MARK: Raccourcis

    /// Les fonctions qui ont déjà un raccourci réglable (Réglages › Raccourcis) : c'est celui-là qui change.
    static func builtIn(_ id: String) -> Shortcut? {
        if id.hasPrefix("cmd:") { return Shortcut(rawValue: String(id.dropFirst(4))) }
        guard id.hasPrefix("win:") else { return nil }
        switch WindowAction(rawValue: String(id.dropFirst(4))) {
        case .leftHalf: return .winLeft
        case .rightHalf: return .winRight
        case .topHalf: return .winTop
        case .bottomHalf: return .winBottom
        case .maximize: return .winMax
        case .restore: return .winRestore
        default: return nil
        }
    }

    /// Les apps gardent leur réglage « Raccourcis par app » (ouvrir, ou masquer si elle est devant).
    static func app(_ id: String) -> String? {
        guard id.hasPrefix("app:"), !id.hasPrefix("app:/") else { return nil }
        return String(id.dropFirst(4))
    }

    func hotkey(_ id: String) -> KeyCombo? {
        if let shortcut = Self.builtIn(id) { return ShortcutStore.shared.combo(shortcut) }
        if let app = Self.app(id) { return Settings.shared.appHotkeys[app].flatMap { KeyCombo(string: $0) } }
        return entries[id]?.hotkey.flatMap { KeyCombo(string: $0) }
    }

    /// Donne un raccourci (nil : le retire). S'il sert déjà dans Touch Present, ne change rien et renvoie à quoi.
    @discardableResult
    func setHotkey(_ combo: KeyCombo?, for id: String, title: String) -> String? {
        if let shortcut = Self.builtIn(id) {
            let refused = ShortcutStore.shared.set(shortcut, to: combo)
            if refused == nil { NotificationCenter.default.post(name: .launcherChanged, object: nil) }
            return refused
        }
        if let combo, let owner = ShortcutStore.shared.owner(of: combo, except: nil, item: id) { return owner }
        if let app = Self.app(id) {
            Settings.shared.appHotkeys[app] = combo?.string
            NotificationCenter.default.post(name: .launcherChanged, object: nil)
            return nil
        }
        change(id, title: title) { $0.hotkey = combo?.string }
        CommandHotkeys.shared.reload()
        return nil
    }

    func remove(_ id: String) {
        change(id, title: entries[id]?.title ?? "") { $0.alias = nil; $0.hotkey = nil }
        CommandHotkeys.shared.reload()
    }
}

/// Raccourcis globaux donnés à des lignes du lanceur (commandes système, liens rapides, textes…).
final class CommandHotkeys {
    static let shared = CommandHotkeys()
    private var ids: [String: UInt32] = [:]
    private var started = false
    private var suspended = false
    /// Refusés par le système : la combinaison appartient à une autre app.
    private(set) var unavailable: Set<String> = []

    func start() { started = true; reload() }

    func reload() {
        guard started, !suspended else { return }
        release()
        unavailable = []
        for (item, entry) in LauncherCustom.shared.entries {
            guard let combo = entry.hotkey.flatMap({ KeyCombo(string: $0) }) else { continue }
            if let id = HotKeyCenter.shared.register(keyCode: combo.keyCode, modifiers: combo.modifiers,
                                                     onPress: { LauncherController.shared.run(item) }) {
                ids[item] = id
            } else {
                unavailable.insert(item)
            }
        }
    }

    private func release() {
        ids.values.forEach { HotKeyCenter.shared.unregister($0) }
        ids = [:]
    }

    /// Relâchés pendant qu'on tape un nouveau raccourci, comme ceux de `ShortcutStore`.
    func suspend() { suspended = true; release() }
    func resume() { suspended = false; reload() }
}

// MARK: - Vues

/// Donner un alias (saisi dans le champ du lanceur) ou un raccourci (combinaison tapée) à une ligne.
struct CustomizeView: View {
    @ObservedObject var model: LauncherModel

    var body: some View {
        if let item = model.target {
            let hotkey = model.mode == .hotkey
            VStack(spacing: 16) {
                Spacer()
                LauncherIcon(icon: item.icon, size: 56)
                Text(item.title).font(Nacre.display(20)).multilineTextAlignment(.center).lineLimit(2)
                if hotkey {
                    KeyCap(text: LauncherCustom.shared.hotkey(item.id)?.display ?? String(localized: "aucun raccourci"))
                } else {
                    let typed = model.query.trimmingCharacters(in: .whitespaces)
                    WordTag(text: typed.isEmpty ? String(localized: "aucun alias") : typed)
                }
                Text(hotkey ? String(localized: "Tapez la combinaison : avec ⌘, ⌃ ou ⌥, ou une touche de fonction seule. Elle marchera depuis toutes les apps.")
                     : String(localized: "Écrivez quelques lettres dans le champ, puis ↩. En les tapant dans le lanceur, cette ligne passe en tête."))
                    .font(.system(size: 12.5)).foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 420)
                if let refusal = model.refusal {
                    Label(refusal, systemImage: "exclamationmark.triangle.fill").font(.system(size: 12.5)).foregroundStyle(.orange)
                }
                Spacer()
            }
            .padding(24)
            .frame(maxWidth: .infinity)
        }
    }
}

/// Réglages › Lanceur : les alias et raccourcis donnés depuis le lanceur.
struct LauncherCustomSettings: View {
    @ObservedObject private var custom = LauncherCustom.shared

    var body: some View {
        let entries = custom.entries.sorted { $0.value.title.localizedCaseInsensitiveCompare($1.value.title) == .orderedAscending }
        if entries.isEmpty {
            Text("Aucun pour l'instant.").foregroundStyle(.secondary)
        }
        ForEach(entries, id: \.key) { id, entry in
            HStack(spacing: 8) {
                Text(entry.title).lineLimit(1)
                Spacer()
                if CommandHotkeys.shared.unavailable.contains(id) {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                        .help("Ce raccourci est réservé par macOS ou déjà pris.")
                }
                if let alias = entry.alias { WordTag(text: alias) }
                if let combo = entry.hotkey.flatMap({ KeyCombo(string: $0) }) { KeyCap(text: combo.display) }
                Button { custom.remove(id) } label: { Image(systemName: "minus.circle.fill").foregroundStyle(.secondary) }
                    .buttonStyle(.plain)
                    .named("Retirer l'alias et le raccourci")
            }
        }
    }
}
