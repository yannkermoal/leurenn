import SwiftUI

/// Recherche dans les réglages : chaque option mène à sa rubrique, et à sa section.
/// La liste des options est écrite par `Tools/settings-index.py` (SettingsIndex.swift).
enum SettingsSearch {
    struct Result: Identifiable {
        let pane: SettingsPane
        /// Ancre de la section (`settingsAnchor`) ; nil : le haut de la rubrique.
        let section: String?
        let label: String
        var id: String { "\(pane.rawValue)|\(section ?? "")|\(label)" }
    }

    /// Libellés trop vagues hors de leur page : ils se trouvent par leur section.
    private static let vague: Set<String> = ["Modèle", "Fournisseur", "Adresse", "Mode", "Service", "Nom", "Dossier", "Afficher", "Position", "Taille", "Couleur",
                                             "Début", "Fin", "Jours", "Utilisé", "Garder pendant", "Historique", "Ouvrir", "Tester", "Changer…", "Rechercher…", "Langue"]

    private static let all: [(result: Result, text: String)] = {
        var list: [(Result, String)] = options.map { option in
            let label = localized(option.label), section = localized(option.section)
            let shown = vague.contains(option.label) && option.section != option.label ? "\(section) · \(label)" : label
            return (Result(pane: option.pane, section: option.section, label: shown), Fuzzy.fold([label, section, option.pane.title].joined(separator: " ")))
        }
        list += DemoMode.Option.allCases.map { (Result(pane: .effects, section: "Mode Démo", label: $0.title), Fuzzy.fold($0.title + " " + localized("Mode Démo"))) }
        list += Shortcut.allCases.map { (Result(pane: .shortcuts, section: nil, label: String(localized: "Raccourci : \($0.title)")), Fuzzy.fold(String(localized: "Raccourci : \($0.title)"))) }
        return list
    }()

    private static func localized(_ key: String) -> String { Bundle.main.localizedString(forKey: key, value: key, table: nil) }

    /// Tous les mots tapés doivent être le début d'un mot du texte.
    static func matches(_ query: String, _ text: String) -> Bool { hits(Fuzzy.fold(query), Fuzzy.fold(text)) }

    private static func hits(_ query: String, _ text: String) -> Bool {
        let separators = CharacterSet.alphanumerics.inverted
        let words = query.components(separatedBy: separators).filter { !$0.isEmpty }, known = text.components(separatedBy: separators)
        return !words.isEmpty && words.allSatisfy { word in known.contains { $0.hasPrefix(word) } }
    }

    static func results(_ typed: String, limit: Int = 12) -> [Result] {
        let query = Fuzzy.fold(typed.trimmingCharacters(in: .whitespaces))
        guard query.count >= 2 else { return [] }
        let found = all.filter { hits(query, $0.text) }
        // D'abord les options qui portent elles-mêmes les mots, puis celles dont seule la section ou la rubrique les porte.
        let direct = found.filter { hits(query, Fuzzy.fold($0.result.label)) }.map(\.result)
        let near = found.map(\.result).filter { one in !direct.contains { $0.id == one.id } }
        return Array((direct + near).prefix(limit))
    }
}

private struct SettingsFlashKey: EnvironmentKey { static let defaultValue: String? = nil }
extension EnvironmentValues {
    /// Section à entourer un instant, après une recherche.
    var settingsFlash: String? {
        get { self[SettingsFlashKey.self] }
        set { self[SettingsFlashKey.self] = newValue }
    }
}

private struct SettingsAnchor: ViewModifier {
    let name: String
    @Environment(\.settingsFlash) private var flash

    func body(content: Content) -> some View {
        content
            .overlay(IridescentRim(shape: RoundedRectangle(cornerRadius: 22, style: .continuous), strength: flash == name ? Nacre.full : 0).padding(-6).allowsHitTesting(false))
            .id(name)
    }
}

extension View {
    /// Nom de la section dans l'index des réglages : la recherche y mène.
    func settingsAnchor(_ name: String) -> some View { modifier(SettingsAnchor(name: name)) }
}
