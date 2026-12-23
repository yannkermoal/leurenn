import Foundation

/// Leurenn s'appelait « Touch Present » jusqu'à la version 1.28. L'identifiant de l'app, les clés du Trousseau et la
/// liaison avec l'iPhone gardent l'ancien nom : les changer ferait perdre autorisations, clés et appareils reliés.
enum AppName {
    static let current = "Leurenn"
    static let former = "Touch Present"
    private static let keptKey = "formerNameFolders"

    /// Le dossier de l'app dans `base`. Celui de l'ancien nom reste utilisé là où il existe : rien n'est déplacé, l'iPhone
    /// et les autres Mac le retrouvent. L'emplacement est retenu : un disque synchronisé encore vide au démarrage ne fait
    /// pas naître un second dossier. Renommé à la main dans le Finder, il est suivi.
    static func folder(in base: URL) -> URL {
        let fm = FileManager.default, defaults = UserDefaults.standard
        let old = base.appendingPathComponent(former, isDirectory: true)
        let new = base.appendingPathComponent(current, isDirectory: true)
        let kept = defaults.stringArray(forKey: keptKey) ?? []
        if fm.fileExists(atPath: old.path) {
            if !kept.contains(base.path) { defaults.set(kept + [base.path], forKey: keptKey) }
            return old
        }
        return kept.contains(base.path) && !fm.fileExists(atPath: new.path) ? old : new
    }

    /// Les données de l'app sur ce Mac.
    static var support: URL { folder(in: FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]) }
}
