import AppKit
import SwiftUI

/// Un lien rapide : une adresse ouverte depuis le lanceur, avec au besoin le texte tapé dedans ({texte}).
struct Quicklink: Codable, Identifiable, Equatable {
    var id = UUID()
    var name: String
    var keyword: String
    var address: String
    /// Proposé sous toute recherche, après Google.
    var everywhere = false

    private static let placeholder = "\\{(texte|text|query|argument)\\}"

    var needsText: Bool { address.range(of: Self.placeholder, options: [.regularExpression, .caseInsensitive]) != nil }
    var isUsable: Bool { !name.trimmingCharacters(in: .whitespaces).isEmpty && url("") != nil }

    /// L'adresse à ouvrir. Le texte est encodé en entier : « a&b » ne coupe pas la recherche en deux.
    func url(_ text: String) -> URL? {
        var target = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !target.isEmpty else { return nil }
        if target.hasPrefix("/") || target.hasPrefix("~") {
            return URL(fileURLWithPath: (target as NSString).expandingTildeInPath)
        }
        // « github.com/… » ou « localhost:3000 » : sans protocole, c'est une page Web.
        if target.range(of: "^[a-z][a-z0-9+.-]*:([^0-9]|$)", options: [.regularExpression, .caseInsensitive]) == nil {
            target = (target.hasPrefix("localhost") ? "http://" : "https://") + target
        }
        let safe = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        let encoded = text.trimmingCharacters(in: .whitespacesAndNewlines).addingPercentEncoding(withAllowedCharacters: safe) ?? ""
        while let range = target.range(of: Self.placeholder, options: [.regularExpression, .caseInsensitive]) {
            target.replaceSubrange(range, with: encoded)
        }
        if let url = URL(string: target) { return url }
        return target.addingPercentEncoding(withAllowedCharacters: .urlFragmentAllowed.union(CharacterSet(charactersIn: "#%"))).flatMap { URL(string: $0) }
    }

    /// Le texte à chercher quand la saisie commence par le mot-clé ou le nom du lien (« yt lofi », « YouTube lofi »).
    func argument(in typed: String) -> String? {
        guard needsText else { return nil }
        let text = typed.trimmingCharacters(in: .whitespaces)
        for head in [keyword, name].map({ $0.trimmingCharacters(in: .whitespaces) }) where !head.isEmpty {
            guard text.count > head.count + 1 else { continue }
            let start = text.index(text.startIndex, offsetBy: head.count)
            guard text[start] == " ", Fuzzy.fold(String(text[..<start])) == Fuzzy.fold(head) else { continue }
            let rest = text[start...].trimmingCharacters(in: .whitespaces)
            if !rest.isEmpty { return rest }
        }
        return nil
    }
}

final class QuicklinkStore: ObservableObject {
    static let shared = QuicklinkStore()
    private static let key = "quicklinks"

    /// Au premier lancement ; tout se change ou se supprime dans Réglages › Lanceur.
    static var defaults: [Quicklink] {
        func link(_ n: Int, _ name: String, _ keyword: String, _ address: String, _ everywhere: Bool = false) -> Quicklink {
            Quicklink(id: UUID(uuidString: "00000000-0000-4000-8000-00000000000\(n)")!, name: name, keyword: keyword, address: address, everywhere: everywhere)
        }
        let language = AppLanguage.isEnglish ? "en" : "fr"
        let text = AppLanguage.isEnglish ? "{text}" : "{texte}"
        return [
            link(1, "YouTube", "yt", "https://www.youtube.com/results?search_query=\(text)", true),
            link(2, AppLanguage.isEnglish ? "Wikipedia" : "Wikipédia", "wiki", "https://\(language).wikipedia.org/w/index.php?search=\(text)", true),
            link(3, "GitHub", "github", "https://github.com/search?q=\(text)"),
            link(4, "Google Maps", "maps", "https://www.google.com/maps/search/?api=1&query=\(text)"),
            link(5, AppLanguage.isEnglish ? "Google Translate" : "Google Traduction", AppLanguage.isEnglish ? "translate" : "trad", "https://translate.google.com/?sl=auto&tl=\(language)&text=\(text)"),
        ]
    }

    @Published var links: [Quicklink] {
        didSet {
            if let data = try? JSONEncoder().encode(links) { UserDefaults.standard.set(data, forKey: Self.key) }
            NotificationCenter.default.post(name: .launcherChanged, object: nil)
        }
    }

    init() {
        links = UserDefaults.standard.data(forKey: Self.key)
            .flatMap { try? JSONDecoder().decode([Quicklink].self, from: $0) } ?? Self.defaults
    }

    var usable: [Quicklink] { links.filter(\.isUsable) }

    func add() { links.append(Quicklink(name: "", keyword: "", address: "https://")) }

    /// Remet les liens de départ qui ont été supprimés, sans toucher aux autres.
    func restoreDefaults() { links += Self.defaults.filter { link in !links.contains { $0.id == link.id } } }

    static func open(_ link: Quicklink, text: String = "") {
        guard let url = link.url(text) else { return }
        NSWorkspace.shared.open(url)
    }

    /// Une ligne par lien. Celui qui attend un texte garde le lanceur ouvert, son mot-clé déjà écrit.
    func launcherItems(_ model: LauncherModel) -> [LauncherItem] {
        usable.map { link in
            let keyword = link.keyword.trimmingCharacters(in: .whitespaces)
            return LauncherItem(id: "link:" + link.id.uuidString, title: link.name,
                                subtitle: link.needsText ? String(localized: "Chercher avec ce que vous tapez ensuite") : link.address,
                                kind: "Lien", icon: .symbol(link.needsText ? "text.magnifyingglass" : "link", .blue),
                                keywords: ["lien", "link", "quicklink"], keepsOpen: link.needsText, alias: keyword.isEmpty ? nil : keyword) { [weak model] in
                if link.needsText { model?.fill((keyword.isEmpty ? link.name : keyword) + " ") } else { Self.open(link) }
            }
        }
    }

    /// Ligne « Rechercher « … » avec YouTube ».
    static func searchItem(_ link: Quicklink, text: String) -> LauncherItem {
        LauncherItem(id: "linkgo:" + link.id.uuidString, title: String(localized: "Rechercher « \(text) » avec \(link.name)"),
                     kind: "Lien", icon: .symbol("text.magnifyingglass", .blue)) { open(link, text: text) }
    }
}

/// Réglages › Lanceur : la liste des liens rapides.
struct QuicklinkSettings: View {
    @ObservedObject private var store = QuicklinkStore.shared

    var body: some View {
        ForEach($store.links) { $link in
            HStack(spacing: 8) {
                TextField("Nom", text: $link.name).frame(width: 118)
                TextField("Mot-clé", text: $link.keyword).font(.system(size: 12.5, design: .monospaced)).frame(width: 74)
                TextField("Adresse, avec {texte} pour ce que vous tapez", text: $link.address).font(.system(size: 12))
                Toggle("Partout", isOn: $link.everywhere).toggleStyle(.checkbox).disabled(!link.needsText)
                    .help("Proposer ce lien sous toute recherche, après Google")
                Button { store.links.removeAll { $0.id == link.id } } label: {
                    Image(systemName: "minus.circle.fill").foregroundStyle(.secondary)
                }
                .buttonStyle(.plain).named("Supprimer")
            }
            .labelsHidden()
        }
        HStack {
            Button("Ajouter un lien rapide") { store.add() }
            if QuicklinkStore.defaults.contains(where: { link in !store.links.contains { $0.id == link.id } }) {
                Button("Remettre les liens de départ") { store.restoreDefaults() }
            }
        }
    }
}
